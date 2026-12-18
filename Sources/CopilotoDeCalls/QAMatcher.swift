import Foundation
import NaturalLanguage

/// Resposta pronta na hora, sem esperar a IA.
/// Compara a pergunta do outro lado com as perguntas do Q&A do agente usando o modelo de linguagem
/// do próprio Mac (sem internet, ~7 ms). Só devolve quando tem bastante certeza; senão a IA responde.
///
/// Calibrado com uma lista real de ~110 perguntas de entrevista: 10 de 15 perguntas ditas de outro jeito achadas,
/// nenhum falso positivo em pergunta fora da lista. Regra: nota ≥ 0,93 e folga ≥ 0,015 para a 2ª.
actor QAMatcher {
    static let shared = QAMatcher()

    private var model: NLContextualEmbedding?
    private var agentID = ""
    private var items: [(qa: QA, vec: [Double], words: Set<String>)] = []

    private static let minScore = 0.93
    private static let minMargin = 0.015

    /// Carrega o modelo e calcula as perguntas do agente (≈1 s para 100 perguntas). Chamado no Iniciar.
    func prepare(agent: Agent) async {
        guard agent.idioma == .ingles else { items = []; agentID = agent.id; return }
        let qas = (agent.qa ?? []).filter { !$0.pergunta.isEmpty && !$0.resposta.isEmpty }
        if agentID == agent.id && items.count == qas.count && !items.isEmpty { return }
        guard await loadModel() else { return }
        items = qas.compactMap { q in vector(q.pergunta).map { (q, $0, Self.words(q.pergunta)) } }
        agentID = agent.id
    }

    /// A resposta pronta para esta fala, se a pergunta bater com uma do Q&A.
    func best(for text: String, agentID id: String) -> QA? {
        guard id == agentID, !items.isEmpty else { return nil }
        let q = Self.question(in: text)
        guard q.split(separator: " ").count >= 3, let v = vector(q) else { return nil }
        let w = Self.words(q)
        var scored = items.map { item -> (QA, Double) in
            let j = w.isEmpty ? 0 : Double(w.intersection(item.words).count) / Double(w.union(item.words).count)
            return (item.qa, Self.cosine(v, item.vec) + 0.15 * j)
        }
        scored.sort { $0.1 > $1.1 }
        guard let top = scored.first, top.1 >= Self.minScore else { return nil }
        if scored.count > 1, top.1 - scored[1].1 < Self.minMargin { return nil }
        return top.0
    }

    // MARK: -

    private func loadModel() async -> Bool {
        if model != nil { return true }
        guard let m = NLContextualEmbedding(language: .english) else { return false }
        if !m.hasAvailableAssets {
            let ok: Bool = await withCheckedContinuation { cont in
                m.requestAssets { result, _ in cont.resume(returning: result == .available) }
            }
            guard ok else { return false }
        }
        do { try m.load() } catch { return false }
        model = m
        return true
    }

    private func vector(_ s: String) -> [Double]? {
        guard let model, let r = try? model.embeddingResult(for: s, language: .english) else { return nil }
        var sum = [Double](repeating: 0, count: model.dimension)
        var n = 0.0
        r.enumerateTokenVectors(in: s.startIndex..<s.endIndex) { v, _ in
            for i in 0..<min(v.count, sum.count) { sum[i] += v[i] }
            n += 1
            return true
        }
        guard n > 0 else { return nil }
        return sum.map { $0 / n }
    }

    private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var d = 0.0, x = 0.0, y = 0.0
        for i in 0..<min(a.count, b.count) { d += a[i] * b[i]; x += a[i] * a[i]; y += b[i] * b[i] }
        return (x == 0 || y == 0) ? 0 : d / (x.squareRoot() * y.squareRoot())
    }

    private static let stop: Set<String> = [
        "the", "a", "an", "you", "your", "do", "did", "does", "is", "are", "was", "what", "how", "why", "to", "of", "in", "on",
        "for", "with", "and", "or", "me", "i", "it", "so", "um", "uh", "okay", "ok", "yeah", "can", "could", "would", "tell",
        "about", "have", "has", "that", "this", "we", "our", "my", "be", "at", "any", "some", "little", "bit", "like", "just",
        "really", "when", "which", "who", "there", "they", "them", "their", "from", "as", "by", "if", "then", "now", "right",
        "well", "kind", "sort",
    ]

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count > 2 && !stop.contains($0) }
            .map { String($0.prefix(5)) })
    }

    /// A pergunta costuma ser o fim da fala: pega a última frase com "?" ou as 2 últimas frases.
    private static func question(in text: String) -> String {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { sentences.append(s) }
        }
        if let q = sentences.last(where: { $0.contains("?") }) { return q }
        return sentences.suffix(2).joined(separator: " ")
    }
}
