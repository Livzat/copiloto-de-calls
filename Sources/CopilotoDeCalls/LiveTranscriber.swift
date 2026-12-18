import AVFoundation
import Speech
import os

/// Transcrição ao vivo no próprio Mac (SpeechAnalyzer do macOS 26+). Uma instância por voz.
final class LiveTranscriber: @unchecked Sendable {
    private let locale: Locale
    private let onResult: @Sendable (String, Bool) -> Void
    /// false = mais preciso (seu microfone). true = mais rápido (som da call).
    private let fast: Bool
    /// Palavras que o Mac deve esperar ouvir (termos de trabalho e nomes da call).
    private let vocabulary: [String]
    /// Mudo: entra silêncio no lugar do som (no treino, enquanto a voz do lead toca).
    private let mutedFlag = OSAllocatedUnfairLock(initialState: false)
    var muted: Bool {
        get { mutedFlag.withLock { $0 } }
        set { mutedFlag.withLock { $0 = newValue } }
    }

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?

    init(locale: Locale, fast: Bool = true, vocabulary: [String] = [], onResult: @escaping @Sendable (String, Bool) -> Void) {
        self.locale = locale
        self.fast = fast
        self.vocabulary = vocabulary
        self.onResult = onResult
    }

    func prepare() async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw NSError(domain: "Copiloto", code: 2, userInfo: [NSLocalizedDescriptionKey: "Idioma \(locale.identifier) não suportado pela transcrição do Mac."])
        }
        let t = SpeechTranscriber(
            locale: supported,
            transcriptionOptions: [],
            reportingOptions: fast ? [.volatileResults, .fastResults] : [.volatileResults],
            attributeOptions: [])

        // Baixa o modelo de voz do idioma na primeira vez.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            try await request.downloadAndInstall()
        }

        analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t])
        let a = SpeechAnalyzer(modules: [t])
        if !vocabulary.isEmpty {
            let ctx = AnalysisContext()
            ctx.contextualStrings = [.general: vocabulary]
            try? await a.setContext(ctx)
        }
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation = cont
        transcriber = t
        analyzer = a

        let onResult = self.onResult
        resultsTask = Task {
            do {
                for try await r in t.results {
                    onResult(String(r.text.characters), r.isFinal)
                }
            } catch {
                // fim da análise
            }
        }
        try await a.start(inputSequence: stream)
    }

    /// Chamado na thread de áudio de cada fonte.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let continuation, let out = convert(buffer) else { return }
        if muted {
            for b in UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList) {
                if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) }
            }
        }
        continuation.yield(AnalyzerInput(buffer: out))
    }

    func finish() async {
        continuation?.finish()
        continuation = nil
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        resultsTask?.cancel()
        analyzer = nil
        transcriber = nil
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let target = analyzerFormat else { return buffer }
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || out.frameLength == 0 { return nil }
        return out
    }
}
