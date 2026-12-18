import Foundation

/// Chamada direta à API do Claude (Messages API) com streaming SSE.
/// Swift não tem SDK oficial da Anthropic, então é HTTP puro.
struct ClaudeClient {
    let apiKey: String

    struct APIError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Devolve o texto aos pedaços, conforme o modelo escreve.
    /// `blocks`: conteúdo em blocos (imagens + texto). Sem blocos, usa o texto `user`.
    /// Cada resposta soma o gasto no CostMeter (também quando é cortada no meio).
    func stream(model: String, system: String, user: String, effort: String, maxTokens: Int, schema: [String: Any]? = nil, blocks: [[String: Any]]? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 120
                    req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                    // Se o modelo recusar por engano, a API refaz no modelo reserva recomendado.
                    req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                    req.setValue("application/json", forHTTPHeaderField: "content-type")

                    var outputConfig: [String: Any] = ["effort": effort]
                    if let schema {
                        outputConfig["format"] = ["type": "json_schema", "schema": schema]
                    }
                    var body: [String: Any] = [
                        "model": model,
                        "max_tokens": maxTokens,
                        "stream": true,
                        "fallbacks": "default",
                        "output_config": outputConfig,
                        // O system prompt (instruções + oferta) é estável: fica em cache entre sugestões.
                        "system": [[
                            "type": "text",
                            "text": system,
                            // 1 hora: a 1ª sugestão depois de uma pausa longa não sai fria.
                            "cache_control": ["type": "ephemeral", "ttl": "1h"],
                        ]],
                        "messages": [["role": "user", "content": blocks.map { $0 as Any } ?? user]],
                    ]
                    // Sugestão, correção e treino sem a pausa para pensar (somava 2 a 3 s
                    // antes da 1ª palavra em resposta maior). O resumo (effort high) continua pensando.
                    if effort == "low" { body["thinking"] = ["type": "disabled"] }
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let bytes: URLSession.AsyncBytes
                    let response: URLResponse
                    do {
                        (bytes, response) = try await URLSession.shared.bytes(for: req)
                    } catch let e as URLError {
                        throw APIError(message: Self.networkMessage(e))
                    }
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        var raw = ""
                        for try await line in bytes.lines { raw += line }
                        throw APIError(message: Self.friendly(status: http.statusCode, raw: raw))
                    }

                    var uso = Uso(model: model)
                    defer {
                        let u = uso
                        Task { @MainActor in CostMeter.shared.add(u) }
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = payload.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = obj["type"] as? String else { continue }
                        switch type {
                        case "message_start":
                            if let u = (obj["message"] as? [String: Any])?["usage"] as? [String: Any] {
                                uso.input = u["input_tokens"] as? Int ?? 0
                                uso.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
                                if let c = u["cache_creation"] as? [String: Any] {
                                    uso.cacheWrite5m = c["ephemeral_5m_input_tokens"] as? Int ?? 0
                                    uso.cacheWrite1h = c["ephemeral_1h_input_tokens"] as? Int ?? 0
                                } else {
                                    // Sem o detalhe: o app só usa cache de 1 hora.
                                    uso.cacheWrite1h = u["cache_creation_input_tokens"] as? Int ?? 0
                                }
                                uso.output = u["output_tokens"] as? Int ?? 0
                            }
                        case "content_block_delta":
                            if let delta = obj["delta"] as? [String: Any],
                               delta["type"] as? String == "text_delta",
                               let text = delta["text"] as? String {
                                continuation.yield(text)
                            }
                        case "message_delta":
                            if let out = (obj["usage"] as? [String: Any])?["output_tokens"] as? Int { uso.output = out }
                            if let delta = obj["delta"] as? [String: Any],
                               delta["stop_reason"] as? String == "refusal" {
                                throw APIError(message: "O modelo recusou esta resposta.")
                            }
                        case "error":
                            let err = obj["error"] as? [String: Any]
                            let kind = err?["type"] as? String ?? ""
                            let msg = err?["message"] as? String ?? "erro desconhecido"
                            throw APIError(message: kind == "overloaded_error"
                                ? "A Anthropic está sobrecarregada agora. Tente de novo em alguns segundos."
                                : msg)
                        default:
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Erro da API em português, dizendo o que fazer.
    static func friendly(status: Int, raw: String) -> String {
        let msg = errorMessage(raw)
        let low = msg.lowercased()
        if low.contains("credit balance") || low.contains("billing") {
            return "Sua conta da Anthropic está sem crédito. Coloque crédito em platform.claude.com/spending/billing."
        }
        switch status {
        case 401: return "A chave da Anthropic não vale (apagada ou digitada errado). Troque em Ajustes (⌘,)."
        case 403: return "A chave não tem permissão para este modelo. Confira a conta em platform.claude.com."
        case 404: return "Modelo não encontrado na sua conta: \(msg)"
        case 413: return "Os documentos deste agente são grandes demais. Tire algum documento e tente de novo."
        case 429: return "Muitos pedidos seguidos (limite da sua conta). Espere alguns segundos."
        case 500, 502, 503: return "A Anthropic está com instabilidade. Tente de novo em alguns segundos."
        case 529: return "A Anthropic está sobrecarregada agora. Tente de novo em alguns segundos."
        default: return "Erro \(status) da Anthropic: \(msg)"
        }
    }

    static func networkMessage(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "Sem internet. A transcrição continua, mas a sugestão precisa de conexão."
        case .timedOut:
            return "A Anthropic demorou demais para responder. Confira a internet e tente de novo."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "Não consegui falar com a Anthropic. Confira a internet ou o firewall."
        default:
            return "Falha de conexão: \(e.localizedDescription)"
        }
    }

    /// Testa a chave com um pedido mínimo (custa menos de um centésimo de centavo).
    static func testKey(_ key: String) async -> String? {
        do {
            for try await _ in ClaudeClient(apiKey: key).stream(model: Config().modelSuggest, system: "Responda só: ok",
                                                               user: "ok", effort: "low", maxTokens: 8) {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private static func errorMessage(_ raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return msg
        }
        return String(raw.prefix(300))
    }
}

/// Lê o valor de um campo de texto num JSON que ainda está chegando (streaming).
enum PartialJSON {
    static func string(_ key: String, in text: String) -> String? {
        guard let keyRange = text.range(of: "\"\(key)\"") else { return nil }
        var i = keyRange.upperBound
        // pula espaços e os dois pontos até a aspa de abertura
        while i < text.endIndex, text[i] != "\"" {
            if !" \n\t:".contains(text[i]) { return nil }
            i = text.index(after: i)
        }
        guard i < text.endIndex else { return "" }
        i = text.index(after: i)
        var out = ""
        while i < text.endIndex {
            let c = text[i]
            if c == "\"" { return out }
            if c == "\\" {
                let n = text.index(after: i)
                guard n < text.endIndex else { return out }
                switch text[n] {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "u":
                    let hexStart = text.index(after: n)
                    guard let hexEnd = text.index(hexStart, offsetBy: 4, limitedBy: text.endIndex) else { return out }
                    if let v = UInt32(text[hexStart..<hexEnd], radix: 16), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
                    i = hexEnd
                    continue
                default: out.append(text[n])
                }
                i = text.index(after: n)
                continue
            }
            out.append(c)
            i = text.index(after: i)
        }
        return out
    }

    static func bool(_ key: String, in text: String) -> Bool? {
        guard let r = text.range(of: "\"\(key)\"") else { return nil }
        let rest = text[r.upperBound...].drop { " :\n\t".contains($0) }
        if rest.hasPrefix("true") { return true }
        if rest.hasPrefix("false") { return false }
        return nil
    }
}
