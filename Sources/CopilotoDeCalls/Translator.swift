import Foundation
import Translation

/// Tradução inglês → português no próprio Mac (instantânea, sem custo).
actor Translator {
    static let source = Locale.Language(identifier: "en")
    static let target = Locale.Language(identifier: "pt-BR")

    private let session: TranslationSession

    init() {
        session = TranslationSession(installedSource: Self.source, target: Self.target)
    }

    /// true quando o pacote de idioma já está baixado no Mac.
    static func isInstalled() async -> Bool {
        let status = await LanguageAvailability().status(from: source, to: target)
        return status == .installed
    }

    func translate(_ text: String) async -> String? {
        do {
            return try await session.translate(text).targetText
        } catch {
            return nil
        }
    }
}
