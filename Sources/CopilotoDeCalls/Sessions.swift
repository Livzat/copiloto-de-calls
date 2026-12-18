import Foundation

/// Uma conversa salva. Arquivo: Application Support/Copiloto de Calls/sessoes/<id>.json
struct Session: Codable, Identifiable {
    var id: UUID
    var agenteID: String
    var agenteNome: String
    var nome: String
    var assunto: String
    var notas: String
    var inicio: Date
    var atualizado: Date
    var falas: [Line]
    var resumo: String?
    /// Pessoas do outro lado quando é mais de uma.
    var participantes: String? = nil
    /// Quanto a IA gastou nesta conversa, em dólar (estimativa).
    var custo: Double? = nil

    var titulo: String {
        switch (nome.isEmpty, assunto.isEmpty) {
        case (false, false): return "\(nome) · \(assunto)"
        case (false, true): return nome
        case (true, false): return assunto
        default: return agenteNome
        }
    }
}

enum SessionFiles {
    static var folder: URL { Config.dataFolder.appendingPathComponent("sessoes") }

    static func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    static func list() -> [Session] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(Session.self, from: Data(contentsOf: $0)) }
            .sorted { $0.atualizado > $1.atualizado }
    }

    static func save(_ s: Session) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(s) {
            try? data.write(to: url(s.id), options: .atomic)
        }
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
    }
}
