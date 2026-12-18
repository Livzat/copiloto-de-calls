import Foundation

/// Onde o app guarda as coisas e quais modelos usa.
///
/// - Agentes, documentos e conversas: ~/Library/Application Support/Copiloto de Calls
/// - Resumos das calls: ~/Documents/Copiloto de Calls
/// - Chave da Anthropic: Chaveiro do Mac (ver KeyStore)
struct Config {
    static func load() -> Config { Config() }

    var apiKey: String? { KeyStore.read() }

    /// Sugestão, treino e correção: rápido e barato.
    var modelSuggest: String { "claude-haiku-5-5" }
    /// Treino técnico: lê tabela e monta caso com número coerente (o Haiku erra conta em tabela).
    var modelTecnica: String { "claude-sonnet-5-5" }
    /// Resumo pós-call: o melhor, roda uma vez por call.
    var modelSummary: String { "claude-opus-5-5" }

    static var dataFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Copiloto de Calls", isDirectory: true)
    }

    var dataFolder: URL { Self.dataFolder }

    var callsFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Copiloto de Calls", isDirectory: true)
    }
}
