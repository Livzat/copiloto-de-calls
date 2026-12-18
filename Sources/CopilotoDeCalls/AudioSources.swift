import AVFoundation
import CoreMedia
import CoreAudio

/// Microfone (você). Padrão do Mac pelo AVAudioEngine; microfone escolhido pelo AVCaptureSession
/// (trocar o aparelho dentro do AVAudioEngine deixava o som mudo: 0 buffers).
final class MicCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let engine = AVAudioEngine()
    private let onBuffer: (AVAudioPCMBuffer) -> Void
    private var session: AVCaptureSession?
    private let queue = DispatchQueue(label: "copiloto.mic")

    init(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Microfones que o macOS oferece para captura.
    static func captureDevice(uid: String, name: String?) -> AVCaptureDevice? {
        if let d = AVCaptureDevice(uniqueID: uid) { return d }
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        return all.first { $0.uniqueID == uid } ?? all.first { $0.localizedName == name }
    }

    /// uid nil = microfone padrão do Mac.
    func start(uid: String? = nil, name: String? = nil) throws {
        if let uid {
            guard let device = Self.captureDevice(uid: uid, name: name) else {
                throw NSError(domain: "Copiloto", code: 3, userInfo: [NSLocalizedDescriptionKey: "Não achei o microfone \(name ?? uid). Ele está conectado?"])
            }
            let s = AVCaptureSession()
            let input = try AVCaptureDeviceInput(device: device)
            guard s.canAddInput(input) else {
                throw NSError(domain: "Copiloto", code: 4, userInfo: [NSLocalizedDescriptionKey: "O microfone \(device.localizedName) está ocupado por outro app."])
            }
            s.addInput(input)
            let out = AVCaptureAudioDataOutput()
            out.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: true,
            ]
            out.setSampleBufferDelegate(self, queue: queue)
            guard s.canAddOutput(out) else {
                throw NSError(domain: "Copiloto", code: 5, userInfo: [NSLocalizedDescriptionKey: "Não consegui ler o microfone \(device.localizedName)."])
            }
            s.addOutput(out)
            s.startRunning()
            session = s
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [onBuffer] buffer, _ in
            onBuffer(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let desc = CMSampleBufferGetFormatDescription(sb) else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        pcm.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: pcm.mutableAudioBufferList) == noErr else { return }
        onBuffer(pcm)
    }

    func stop() {
        if let session {
            session.stopRunning()
            self.session = nil
        } else {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }
}

/// Som do computador (a outra pessoa da call), via "tap" de áudio do Core Audio.
/// Pede só a permissão "Gravação de áudio do sistema" (sem gravação de tela).
final class SystemAudioCapture {
    private let onBuffer: (AVAudioPCMBuffer) -> Void
    var onError: ((Error) -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "copiloto.system-audio")

    init(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        self.onBuffer = onBuffer
    }

    private static func fail(_ msg: String, _ status: OSStatus) -> NSError {
        NSError(domain: "Copiloto", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(msg) (código \(status))"])
    }

    /// appBundleID nil = tudo que toca no Mac (menos o Copiloto). Com um app, ouve só ele.
    func start(appBundleID: String? = nil) async throws {
        let desc: CATapDescription
        if let appBundleID {
            let procs = AudioDevices.processObjects(bundleID: appBundleID)
            guard !procs.isEmpty else {
                throw Self.fail("O app escolhido para a voz da outra pessoa não está tocando som agora. Entre na call primeiro ou escolha \"Todo o som do Mac\"", -1)
            }
            desc = CATapDescription(stereoMixdownOfProcesses: procs)
        } else {
            var exclude: [AudioObjectID] = []
            if let me = Self.processObjectID(pid: getpid()) { exclude.append(me) }
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
        }
        desc.uuid = UUID()
        desc.name = "Copiloto"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(desc, &tap)
        guard status == noErr else { throw Self.fail("Não consegui ouvir o som do computador. Libere em Ajustes > Privacidade > Gravação de áudio do sistema", status) }
        tapID = tap

        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &asbd) else {
            await stop()
            throw Self.fail("Formato do som do computador inválido", status)
        }

        guard let outputUID = Self.defaultOutputUID() else {
            await stop()
            throw Self.fail("Não achei a saída de som do Mac", -1)
        }
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Copiloto",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &agg)
        guard status == noErr else {
            await stop()
            throw Self.fail("Não consegui montar a captura do som", status)
        }
        aggregateID = agg

        let bytesPerFrame = max(asbd.mBytesPerFrame, 1)
        let onBuffer = self.onBuffer
        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, queue) { _, inData, _, _, _ in
            let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            guard let first = src.first, first.mDataByteSize > 0 else { return }
            let perBufferFrames = first.mDataByteSize / bytesPerFrame
            let frames = AVAudioFrameCount(perBufferFrames)
            guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            copy.frameLength = frames
            let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for i in 0..<min(src.count, dst.count) {
                guard let s = src[i].mData, let d = dst[i].mData else { continue }
                let n = min(src[i].mDataByteSize, dst[i].mDataByteSize)
                memcpy(d, s, Int(n))
            }
            onBuffer(copy)
        }
        guard status == noErr, let proc else {
            await stop()
            throw Self.fail("Não consegui ligar a captura do som", status)
        }
        procID = proc
        status = AudioDeviceStart(agg, proc)
        guard status == noErr else {
            await stop()
            throw Self.fail("Não consegui iniciar a captura do som", status)
        }
    }

    func stop() async {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private static func processObjectID(pid: pid_t) -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return st == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    private static func defaultOutputUID() -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return nil }
        var uidAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &uidAddr, 0, nil, &uidSize, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}
