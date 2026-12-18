import AppKit
import AVFoundation
import CoreAudio

/// Lista os microfones do Mac e os apps que estão tocando som, para escolher de onde vem cada voz.
enum AudioDevices {
    struct Input: Identifiable, Hashable {
        let id: AudioDeviceID
        let uid: String
        let name: String
    }

    struct App: Identifiable, Hashable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
    }

    private static func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr
    }

    private static func stringProp(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var s: Unmanaged<CFString>?
        guard prop(obj, sel, &s), let s else { return nil }
        return s.takeRetainedValue() as String
    }

    private static func objectList(_ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func inputChannels(_ dev: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// Microfones (tudo que tem entrada de som), fora os dispositivos internos do próprio Copiloto.
    static func inputs() -> [Input] {
        objectList(kAudioHardwarePropertyDevices).compactMap { dev in
            guard inputChannels(dev) > 0,
                  let uid = stringProp(dev, kAudioDevicePropertyDeviceUID),
                  let name = stringProp(dev, kAudioObjectPropertyName),
                  !name.hasPrefix("Copiloto"), !uid.hasPrefix("CADefaultDeviceAggregate") else { return nil }
            return Input(id: dev, uid: uid, name: name)
        }
    }

    static func defaultInputName() -> String? {
        var dev = AudioDeviceID(kAudioObjectUnknown)
        guard prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, &dev) else { return nil }
        return stringProp(dev, kAudioObjectPropertyName)
    }

    static func device(uid: String) -> AudioDeviceID? {
        inputs().first { $0.uid == uid }?.id
    }

    /// Apps abertos que usam som (Chrome, Zoom, Teams...). Os "helpers" (ex.: o processo de áudio do Chrome) contam como o app.
    static func apps() -> [App] {
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
        var found: [String: App] = [:]
        for obj in objectList(kAudioHardwarePropertyProcessObjectList) {
            guard let bid = stringProp(obj, kAudioProcessPropertyBundleID), !bid.isEmpty,
                  let app = regular.first(where: { r in r.bundleIdentifier.map { bid == $0 || bid.hasPrefix($0 + ".") } ?? false }),
                  let appBID = app.bundleIdentifier else { continue }
            found[appBID] = App(bundleID: appBID, name: app.localizedName ?? appBID)
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Objetos de áudio do app escolhido (ele e os helpers), para ouvir só ele.
    static func processObjects(bundleID: String) -> [AudioObjectID] {
        objectList(kAudioHardwarePropertyProcessObjectList).filter { obj in
            guard let bid = stringProp(obj, kAudioProcessPropertyBundleID) else { return false }
            return bid == bundleID || bid.hasPrefix(bundleID + ".")
        }
    }
}

/// Nível do som (0 a 1) para a barrinha, no máximo 10 vezes por segundo.
final class LevelMeter: @unchecked Sendable {
    private var last = Date.distantPast
    private let onLevel: (Float) -> Void

    init(onLevel: @escaping (Float) -> Void) { self.onLevel = onLevel }

    func feed(_ buffer: AVAudioPCMBuffer) {
        let now = Date()
        guard now.timeIntervalSince(last) > 0.1, let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        last = now
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[0][i] * data[0][i] }
        let rms = (sum / Float(n)).squareRoot()
        // Escala de voz: ~-50 dB vazio, ~-10 dB falando alto.
        let db = 20 * log10(max(rms, 0.000_01))
        onLevel(min(max((db + 50) / 40, 0), 1))
    }
}
