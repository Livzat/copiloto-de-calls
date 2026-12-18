import Foundation

/// Trava de segurança (modo "Estou aprendendo inglês"): todo número na fala em inglês sai por extenso,
/// mesmo quando o modelo esquece. Ex.: "$3M" → "three million dollars ($3M)".
enum NumberSpeller {
    private static let speller: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .spellOut
        return f
    }()

    // $ opcional · número (com vírgula de milhar e decimal) · faixa opcional (5–7, 5 to 7) · unidade opcional
    private static let regex = try! NSRegularExpression(
        pattern: #"(\$)?(\d[\d,]*(?:\.\d+)?)(?:\s?(?:–|-)\s?\$?(\d[\d,]*(?:\.\d+)?))?(\s?(?:k|K|M|MM|B|million|billion|thousand|%|x|X|am|pm|AM|PM)(?![A-Za-z]))?(\+)?"#)

    /// Por extenso primeiro, algarismo entre parênteses.
    /// "40%" → "forty percent (40%)" · formato antigo "40% (forty percent)" → "forty percent (40%)".
    static func spell(_ text: String, final: Bool) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard m.range.location >= last else { continue }
            let end = m.range.location + m.range.length
            let rest = ns.substring(from: end)
            // Ainda chegando no streaming: espera ver o que vem depois para não piscar.
            if !final && rest.count < 25 && !rest.contains("(") { break }
            if insideParens(ns.substring(to: m.range.location)) || isPartOfWord(ns, m.range) { continue }
            let digits = ns.substring(with: m.range)
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if alreadySpelled(rest), let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
                // Formato antigo: troca a ordem.
                let between = rest[..<open].trimmingCharacters(in: .whitespaces)
                let words = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                out += "\(words) (\(digits)\(between.isEmpty ? "" : " " + between))"
                last = end + (rest.distance(from: rest.startIndex, to: close) + 1)
            } else if let spoken = speak(ns, m) {
                out += "\(spoken) (\(digits))"
                last = end
            } else {
                out += digits
                last = end
            }
        }
        out += ns.substring(from: last)
        return stress(out)
    }

    /// Sílaba forte nos números que se confundem ("fourteen" e "forty" se confundem na fala).
    /// 13–19 têm a força no fim (four-TEEN); 30, 40… no começo (FOR-ty).
    private static let stressMap: [String: String] = [
        "thirteen": "thir-TEEN", "fourteen": "four-TEEN", "fifteen": "fif-TEEN", "sixteen": "six-TEEN",
        "seventeen": "seven-TEEN", "eighteen": "eigh-TEEN", "nineteen": "nine-TEEN",
        "thirty": "THIR-ty", "forty": "FOR-ty", "fifty": "FIF-ty", "sixty": "SIX-ty",
        "seventy": "SEVEN-ty", "eighty": "EIGH-ty", "ninety": "NINE-ty",
    ]
    private static let stressRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z-])(thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?![A-Za-z])"#,
        options: [.caseInsensitive])

    static func stress(_ text: String) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in stressRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Não mexe dentro de parênteses (ali fica o algarismo ou o texto original).
            if insideParens(ns.substring(to: m.range.location)) { continue }
            let w = ns.substring(with: m.range)
            guard let marked = stressMap[w.lowercased()] else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + marked
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// O modelo escreveu no formato antigo, a pronúncia logo depois ("2,000 dollars (two thousand dollars)").
    private static func alreadySpelled(_ rest: String) -> Bool {
        guard let p = rest.firstIndex(of: "(") else { return false }
        let between = rest[..<p]
        return between.count <= 22 && !between.contains(where: { $0.isNumber || ".!?;".contains($0) })
    }

    private static func insideParens(_ before: String) -> Bool {
        before.filter { $0 == "(" }.count > before.filter { $0 == ")" }.count
    }

    /// Ignora número colado em palavra (ex.: "Q4", "H1").
    private static func isPartOfWord(_ ns: NSString, _ r: NSRange) -> Bool {
        guard r.location > 0 else { return false }
        let prev = ns.substring(with: NSRange(location: r.location - 1, length: 1))
        return prev.rangeOfCharacter(from: .letters) != nil
    }

    private static func group(_ ns: NSString, _ m: NSTextCheckingResult, _ i: Int) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }

    private static func word(_ raw: String) -> String? {
        let clean = raw.replacingOccurrences(of: ",", with: "")
        guard let n = Double(clean) else { return nil }
        // Anos falados como as pessoas falam: 2018 → twenty eighteen.
        if !clean.contains("."), let i = Int(clean), (1990...2039).contains(i) {
            let hi = i / 100, lo = i % 100
            let loWord = lo == 0 ? "hundred" : lo < 10 ? "oh \(speller.string(from: NSNumber(value: lo)) ?? "")" : speller.string(from: NSNumber(value: lo)) ?? ""
            return i >= 2000 && i < 2010 ? speller.string(from: NSNumber(value: i)) : "\(speller.string(from: NSNumber(value: hi)) ?? "") \(loWord)"
        }
        return speller.string(from: NSNumber(value: n))?.replacingOccurrences(of: "-", with: " ")
    }

    private static func speak(_ ns: NSString, _ m: NSTextCheckingResult) -> String? {
        guard let a = group(ns, m, 2), var spoken = word(a) else { return nil }
        if let b = group(ns, m, 3), let w = word(b) { spoken += " to \(w)" }
        let unit = group(ns, m, 4)?.trimmingCharacters(in: .whitespaces) ?? ""
        switch unit {
        case "k", "K", "thousand": spoken += " thousand"
        case "M", "MM", "million": spoken += " million"
        case "B", "billion": spoken += " billion"
        case "%": spoken += " percent"
        case "x", "X": spoken += " x"
        case "am", "AM": spoken += " A M"
        case "pm", "PM": spoken += " P M"
        default: break
        }
        if group(ns, m, 1) != nil { spoken += " dollars" }
        if group(ns, m, 5) != nil { spoken += " plus" }
        return spoken
    }
}

/// Trava de segurança (modo "Estou aprendendo inglês"): fala em inglês sem contração, sempre a forma inteira.
enum Contractions {
    private static let regex = try! NSRegularExpression(
        pattern: #"\b([A-Za-z]+)['’](t|s|m|re|ve|ll|d)\b(?=(\s+[A-Za-z]+)?)"#)
    private static let isWords: Set<String> = ["it", "that", "there", "here", "what", "where", "who", "how", "he", "she",
                                              "this", "everything", "nothing", "something", "everyone", "why", "when"]

    static func expand(_ text: String) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let base = ns.substring(with: m.range(at: 1))
            let suf = ns.substring(with: m.range(at: 2)).lowercased()
            let nextR = m.range(at: 3)
            let next = nextR.location == NSNotFound ? "" : ns.substring(with: nextR)
            let nextWord = next.trimmingCharacters(in: .whitespaces).lowercased()
            let lower = base.lowercased()
            var full: String?
            switch suf {
            case "t":
                if lower == "won" { full = keepCase(base, "will") + " not" }
                else if lower == "can" { full = keepCase(base, "cannot") }
                else if lower == "shan" { full = keepCase(base, "shall") + " not" }
                else if lower.hasSuffix("n"), lower.count > 2 { full = String(base.dropLast()) + " not" }
            case "s":
                if lower == "let" { full = base + " us" }
                else if isWords.contains(lower) { full = base + (["been", "got"].contains(nextWord) ? " has" : " is") }
            case "m": full = base + " am"
            case "re": full = base + " are"
            case "ve": full = base + " have"
            case "ll": full = base + " will"
            case "d": full = base + (["been", "better", "already"].contains(nextWord) ? " had" : " would")
            default: break
            }
            guard let f = full else { continue }
            let contr = NSRange(location: m.range.location, length: m.range(at: 2).location + m.range(at: 2).length - m.range.location)
            out += ns.substring(with: NSRange(location: last, length: contr.location - last)) + f
            last = contr.location + contr.length
        }
        out += ns.substring(from: last)
        return out
    }

    private static func keepCase(_ original: String, _ word: String) -> String {
        original.first?.isUppercase == true ? word.prefix(1).uppercased() + word.dropFirst() : word
    }
}
