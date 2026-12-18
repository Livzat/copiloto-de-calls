import AppKit
import Foundation
import PDFKit

struct AgentDoc: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var nome: String
    /// Texto extraído, salvo em agentes/docs/<id>.txt
    var caracteres: Int
}

/// Pergunta comum do lead com a resposta pronta.
struct QA: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var pergunta: String
    var resposta: String
}

struct Agent: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var nome: String
    var tipo: Mode
    var idioma: CallLanguage
    var instrucoes: String
    /// O que a pessoa vende: oferta, preço, garantia, para quem é. Entra no contexto da sugestão.
    var oferta: String? = nil
    var documentos: [AgentDoc] = []
    /// Opcional para os agentes salvos antes do Q&A continuarem abrindo.
    var qa: [QA]? = nil
    /// Cartão fixo na tela com os números e lembretes que não pode errar.
    var cola: String? = nil
    /// Treino técnico: a IA mostra telas de conta de anúncios com problema escondido.
    var tecnico: Bool? = nil
}

/// Agentes salvos em Application Support/Copiloto de Calls/agentes/agentes.json; documentos em agentes/docs/.
@MainActor
final class AgentStore: ObservableObject {
    @Published var agents: [Agent] = []
    @Published var selectedID: String = "" {
        didSet { UserDefaults.standard.set(selectedID, forKey: "agenteSelecionado") }
    }

    private var folder: URL { Config.dataFolder.appendingPathComponent("agentes") }
    private var docsFolder: URL { folder.appendingPathComponent("docs") }
    private var file: URL { folder.appendingPathComponent("agentes.json") }

    init() {
        load()
    }

    var selected: Agent {
        agents.first { $0.id == selectedID } ?? agents.first ?? Self.defaults[0]
    }

    func load() {
        if let data = try? Data(contentsOf: file),
           let list = try? JSONDecoder().decode([Agent].self, from: data), !list.isEmpty {
            agents = list
        } else {
            agents = Self.defaults
            save()
        }
        let saved = UserDefaults.standard.string(forKey: "agenteSelecionado") ?? ""
        selectedID = agents.contains { $0.id == saved } ? saved : agents[0].id
    }

    func save() {
        try? FileManager.default.createDirectory(at: docsFolder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(agents) {
            try? data.write(to: file, options: .atomic)
        }
    }

    func upsert(_ agent: Agent) {
        if let i = agents.firstIndex(where: { $0.id == agent.id }) {
            agents[i] = agent
        } else {
            agents.append(agent)
        }
        selectedID = agent.id
        save()
    }

    func delete(_ id: String) {
        guard agents.count > 1, let agent = agents.first(where: { $0.id == id }) else { return }
        agents.removeAll { $0.id == id }
        // Só apaga o arquivo se nenhum outro agente usa o documento.
        let emUso = Set(agents.flatMap { $0.documentos.map(\.id) })
        for d in agent.documentos where !emUso.contains(d.id) {
            try? FileManager.default.removeItem(at: docURL(d))
        }
        selectedID = agents[0].id
        save()
    }

    // MARK: Documentos

    func docURL(_ doc: AgentDoc) -> URL { docsFolder.appendingPathComponent("\(doc.id).txt") }

    /// Lê o arquivo, extrai o texto e guarda uma cópia em texto. Aceita PDF, Word, RTF, TXT, MD, CSV.
    func importDocument(from url: URL) throws -> AgentDoc {
        let text = try Self.extractText(url)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "Copiloto", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent): não achei texto no arquivo."])
        }
        try FileManager.default.createDirectory(at: docsFolder, withIntermediateDirectories: true)
        let doc = AgentDoc(nome: url.lastPathComponent, caracteres: text.count)
        try text.write(to: docURL(doc), atomically: true, encoding: .utf8)
        return doc
    }

    func docsText(for agent: Agent) -> String {
        agent.documentos.compactMap { d in
            guard let t = try? String(contentsOf: docURL(d), encoding: .utf8) else { return nil }
            return "### \(d.nome)\n\(t)"
        }.joined(separator: "\n\n")
    }

    static func extractText(_ url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            guard let pdf = PDFDocument(url: url) else {
                throw NSError(domain: "Copiloto", code: 4, userInfo: [NSLocalizedDescriptionKey: "Não consegui abrir o PDF."])
            }
            return pdf.string ?? ""
        case "docx", "doc", "rtf", "rtfd", "odt", "html", "htm":
            var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
            switch ext {
            case "docx": opts[.documentType] = NSAttributedString.DocumentType.officeOpenXML
            case "doc": opts[.documentType] = NSAttributedString.DocumentType.docFormat
            case "odt": opts[.documentType] = NSAttributedString.DocumentType.openDocument
            case "html", "htm": opts[.documentType] = NSAttributedString.DocumentType.html
            default: break
            }
            return try NSAttributedString(url: url, options: opts, documentAttributes: nil).string
        default:
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    // MARK: Agentes iniciais

    static let defaults: [Agent] = [
        Agent(
            nome: "Venda",
            tipo: .venda, idioma: .portugues,
            instrucoes: "Call de diagnóstico e venda. Objetivo: entender o momento do lead, mostrar o encaixe da oferta e combinar o próximo passo (fechar ou marcar a próxima conversa).",
            oferta: ""),
        Agent(
            nome: "Venda em inglês",
            tipo: .venda, idioma: .ingles,
            instrucoes: "Sales call with a lead from abroad. Goal: understand where they are, show how the offer fits and agree on the next step.",
            oferta: ""),
        Agent(
            nome: "Reunião com cliente",
            tipo: .reuniao, idioma: .portugues,
            instrucoes: "Reunião com cliente (kickoff, aprovação ou acompanhamento). Objetivo: alinhar entregas, prazos e o que falta, e sair com próximos passos claros."),
        Agent(
            nome: "Treino: lead cético",
            tipo: .treino, idioma: .ingles,
            instrucoes: """
            Você é Jessica, coach de fitness em Austin (EUA), com 12 mil seguidores no Instagram e um curso de US$ 297 que vendeu pouco.
            Já pagou uma agência que não entregou. Está interessada, mas desconfiada de preço e de prazo.
            Pergunta sobre a garantia, sobre o que ela mesma vai ter que fazer e sobre resultados. Fala rápido e de forma casual.
            """,
            qa: [
                QA(pergunta: "How much does it cost?", resposta: ""),
                QA(pergunta: "What if it doesn't work for me?", resposta: ""),
                QA(pergunta: "How much of my time will this take?", resposta: ""),
                QA(pergunta: "Why should I trust you after my last agency?", resposta: ""),
            ]),
        Agent(
            nome: "Treino: entrevista de emprego",
            tipo: .treino, idioma: .ingles,
            instrucoes: """
            Você é Sarah, recrutadora de uma empresa dos EUA, fazendo a primeira conversa com o candidato (\u{201C}screening call\u{201D}) para uma vaga remota.
            Simpática e objetiva. Faz uma pergunta por vez, aprofunda quando a resposta fica vaga e, no fim, pergunta se o candidato tem alguma dúvida.
            Para treinar uma vaga específica, cole aqui a descrição da vaga e adicione o seu currículo em Documentos.
            """,
            qa: [
                QA(pergunta: "Tell me about yourself.", resposta: ""),
                QA(pergunta: "Why are you interested in this role?", resposta: ""),
                QA(pergunta: "Tell me about a time you solved a hard problem at work.", resposta: ""),
                QA(pergunta: "What are your salary expectations?", resposta: ""),
                QA(pergunta: "Do you have any questions for me?", resposta: ""),
            ]),
        Agent(
            nome: "Treino: técnica (Google e Meta)",
            tipo: .treino, idioma: .ingles,
            instrucoes: "Você é Mike Carter, head of paid media de uma agência dos EUA, fazendo a fase técnica da entrevista de um media buyer.",
            tecnico: true),
        Agent(
            nome: "Bate-papo em inglês",
            tipo: .batepapo, idioma: .ingles,
            instrucoes: "Encontro de conversa em inglês com várias pessoas, assunto livre."),
        Agent(
            nome: "Gravar conteúdo",
            tipo: .conteudo, idioma: .portugues,
            instrucoes: "Teleprompter para gravar vídeos."),
    ]
}
