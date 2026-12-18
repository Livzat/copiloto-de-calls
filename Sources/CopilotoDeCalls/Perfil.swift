import Foundation
import Security

/// Quem usa o app e como ele quer as sugestões. Fica salvo nas preferências do Mac.
/// Lido direto do UserDefaults (seguro em qualquer thread), para os prompts poderem usar.
enum Perfil {
    private static var d: UserDefaults { .standard }

    static var nome: String {
        let n = (d.string(forKey: "perfilNome") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "o usuário" : n
    }
    static var temNome: Bool { !(d.string(forKey: "perfilNome") ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    static var sobre: String { (d.string(forKey: "perfilSobre") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Ligado: inglês sem contrações, números por extenso, palavras fáceis de pronunciar.
    static var aprendendoIngles: Bool { d.object(forKey: "aprendendoIngles") as? Bool ?? true }
    /// Ligado: não escreve a sugestão adiantada (gasta menos, demora um pouco mais).
    static var economico: Bool { d.object(forKey: "modoEconomico") as? Bool ?? false }
    static var onboardingFeito: Bool { d.bool(forKey: "onboardingFeito") }

    /// Bloco que entra nos prompts.
    static var bloco: String {
        var s = "## Quem você ajuda\nNome: \(nome)"
        if !sobre.isEmpty { s += "\nO que faz: \(sobre)" }
        if aprendendoIngles { s += "\nÉ brasileiro e ainda está ganhando fluência no inglês." }
        return s
    }
}

/// Ajustes na tela (onboarding e Ajustes). Grava no mesmo lugar que o Perfil lê.
@MainActor
final class AjustesModel: ObservableObject {
    @Published var nome = UserDefaults.standard.string(forKey: "perfilNome") ?? "" {
        didSet { UserDefaults.standard.set(nome, forKey: "perfilNome") }
    }
    @Published var sobre = UserDefaults.standard.string(forKey: "perfilSobre") ?? "" {
        didSet { UserDefaults.standard.set(sobre, forKey: "perfilSobre") }
    }
    @Published var aprendendoIngles = Perfil.aprendendoIngles {
        didSet { UserDefaults.standard.set(aprendendoIngles, forKey: "aprendendoIngles") }
    }
    @Published var economico = Perfil.economico {
        didSet { UserDefaults.standard.set(economico, forKey: "modoEconomico") }
    }
    @Published var onboardingFeito = Perfil.onboardingFeito {
        didSet { UserDefaults.standard.set(onboardingFeito, forKey: "onboardingFeito") }
    }
    @Published var temChave = KeyStore.read() != nil
}

// MARK: - Chave da Anthropic no Chaveiro do Mac

enum KeyStore {
    private static let service = "Copiloto de Calls"
    private static let account = "anthropic-api-key"

    /// Chave salva no Chaveiro. Para quem desenvolve: a variável ANTHROPIC_API_KEY também vale.
    static func read() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data, let k = String(data: data, encoding: .utf8), !k.isEmpty {
            return k
        }
        let env = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? ""
        return env.isEmpty ? nil : env
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        delete()
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Copiloto de Calls: chave da Anthropic",
            kSecValueData as String: Data(key.utf8),
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Quanto a IA gastou

/// Tokens de uma resposta da API.
struct Uso: Sendable {
    var model: String
    var input = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0
    var cacheRead = 0
    var output = 0

    /// Custo em dólar pelo preço público da Anthropic (platform.claude.com/docs/en/about-claude/pricing, dez/2026).
    var dolares: Double {
        // (entrada, saída) por milhão de tokens. Cache: escrita 5 min 1,25x, 1 h 2x; leitura conforme o modelo.
        let prompt = input + cacheWrite5m + cacheWrite1h + cacheRead
        let base: Double, out: Double, leitura: Double
        if model.contains("haiku") {
            let longo = prompt > 100_000
            base = longo ? 0.50 : 0.10; out = longo ? 2.50 : 0.50; leitura = base * 0.1
        } else if model.contains("sonnet") {
            base = 2; out = 10; leitura = base * 0.05
        } else if model.contains("opus") {
            base = 4; out = 20; leitura = base * 0.05
        } else {
            base = 4; out = 20; leitura = base * 0.1   // modelo desconhecido: estima por cima
        }
        let tokens = Double(input) * base + Double(cacheWrite5m) * base * 1.25 + Double(cacheWrite1h) * base * 2
            + Double(cacheRead) * leitura + Double(output) * out
        return tokens / 1_000_000
    }
}

@MainActor
final class CostMeter: ObservableObject {
    static let shared = CostMeter()

    /// Gasto da conversa aberta.
    @Published var conversa: Double = 0
    /// Gasto de hoje neste app.
    @Published var hoje: Double = 0

    private var chaveHoje: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "gasto-\(f.string(from: Date()))"
    }

    init() {
        hoje = UserDefaults.standard.double(forKey: chaveHoje)
    }

    func add(_ u: Uso) {
        let v = u.dolares
        guard v > 0 else { return }
        conversa += v
        hoje = UserDefaults.standard.double(forKey: chaveHoje) + v
        UserDefaults.standard.set(hoje, forKey: chaveHoje)
    }

    static func texto(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.numberStyle = .decimal
        f.minimumFractionDigits = v < 0.1 ? 3 : 2
        f.maximumFractionDigits = v < 0.1 ? 3 : 2
        return "US$ " + (f.string(from: NSNumber(value: v)) ?? String(format: "%.3f", v))
    }
}
