import AVFoundation

/// Voz do lead no modo Treino (fala em inglês pelo fone).
@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private(set) var speaking = false
    private var quietUntil = Date.distantPast
    /// Avisa quando a voz começa (true) e quando acabou o eco (false): o microfone fica mudo nesse meio.
    var onBusyChange: ((Bool) -> Void)?
    /// Treino com várias pessoas: cada uma com uma voz (alterna masculina e feminina, melhores primeiro).
    var person = 0
    private lazy var voices: [AVSpeechSynthesisVoice] = {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
            .sorted { $0.quality.rawValue > $1.quality.rawValue }
        guard let first = all.first else { return AVSpeechSynthesisVoice(language: "en-US").map { [$0] } ?? [] }
        var out = [first]
        var rest = Array(all.dropFirst())
        while !rest.isEmpty && out.count < 6 {
            let wanted: AVSpeechSynthesisVoiceGender = out.last!.gender == .female ? .male : .female
            let i = rest.firstIndex { $0.gender == wanted } ?? 0
            out.append(rest.remove(at: i))
        }
        return out
    }()
    private var voice: AVSpeechSynthesisVoice? { voices.isEmpty ? nil : voices[person % voices.count] }

    override init() {
        super.init()
        synth.delegate = self
    }

    /// true enquanto a voz fala (e um respiro depois), para o microfone não transcrever a própria voz.
    var busy: Bool { speaking || synth.isSpeaking || Date() < quietUntil }

    func say(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let u = AVSpeechUtterance(string: t)
        u.voice = voice
        u.rate = 0.48
        speaking = true
        onBusyChange?(true)
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        speaking = false
        releaseLater()
    }

    /// Solta o microfone só depois do eco da voz (0,6 s).
    private func releaseLater() {
        quietUntil = Date().addingTimeInterval(0.6)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            if !self.busy { self.onBusyChange?(false) }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if !self.synth.isSpeaking {
                self.speaking = false
                self.releaseLater()
            }
        }
    }
}
