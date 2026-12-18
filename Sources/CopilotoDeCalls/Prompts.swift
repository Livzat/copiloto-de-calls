import Foundation

enum Mode: String, Codable, CaseIterable, Identifiable {
    case venda, reuniao, treino, conteudo, batepapo
    var id: String { rawValue }

    var label: String {
        switch self {
        case .venda: "Venda"
        case .reuniao: "Reunião"
        case .treino: "Treino"
        case .conteudo: "Conteúdo"
        case .batepapo: "Bate-papo"
        }
    }

    /// Entra no nome do arquivo do resumo.
    var category: String {
        switch self {
        case .venda: "VENDA"
        case .reuniao: "REUNIAO"
        case .treino: "TREINO"
        case .conteudo: "CONTEUDO"
        case .batepapo: "BATEPAPO"
        }
    }
}

enum CallLanguage: String, Codable, CaseIterable, Identifiable {
    case ingles, portugues
    var id: String { rawValue }
    var label: String { self == .ingles ? "Inglês" : "Português" }
    var locale: Locale { Locale(identifier: self == .ingles ? "en-US" : "pt-BR") }
}

enum Prompts {
    /// Nome de quem usa o app, para os prompts.
    static var eu: String { Perfil.nome }

    // Formatos fixos (structured outputs): o modelo não consegue sair deles.
    static let schemaEnPt: [String: Any] = [
        "type": "object",
        "properties": ["en": ["type": "string"], "pt": ["type": "string"]],
        "required": ["en", "pt"], "additionalProperties": false,
    ]
    static let schemaFala: [String: Any] = [
        "type": "object",
        "properties": ["fala": ["type": "string"]],
        "required": ["fala"], "additionalProperties": false,
    ]
    // Mais de uma pessoa do outro lado: "para" = a quem a fala responde; no treino, "quem" = qual personagem fala.
    static let schemaParaEnPt: [String: Any] = [
        "type": "object",
        "properties": ["para": ["type": "string"], "en": ["type": "string"], "pt": ["type": "string"]],
        "required": ["para", "en", "pt"], "additionalProperties": false,
    ]
    static let schemaParaFala: [String: Any] = [
        "type": "object",
        "properties": ["para": ["type": "string"], "fala": ["type": "string"]],
        "required": ["para", "fala"], "additionalProperties": false,
    ]
    static let schemaQuemFala: [String: Any] = [
        "type": "object",
        "properties": ["quem": ["type": "string"], "fala": ["type": "string"]],
        "required": ["quem", "fala"], "additionalProperties": false,
    ]
    static let schemaCorrecao: [String: Any] = [
        "type": "object",
        "properties": ["ok": ["type": "boolean"], "en": ["type": "string"], "pt": ["type": "string"]],
        "required": ["ok", "en", "pt"], "additionalProperties": false,
    ]

    /// Como soar gente numa call, sem cara de texto de IA.
    static var falaNatural: String {
        let contracoes = Perfil.aprendendoIngles
            ? "- Em inglês, NUNCA use contrações: \(eu) ainda está ganhando fluência e fala melhor a forma inteira. Escreva I would, I have, do not, it is, we will, that is, is not, cannot, I am, they are, let us (nunca I'd, I've, don't, it's, we'll, that's, isn't, can't, I'm, they're, let's)."
            : "- Em inglês, use contrações como um nativo (I'm, don't, it's)."
        return """
        ## Como soar natural
        Escreva como uma pessoa fala numa call de verdade, sem cara de texto de IA:
        \(contracoes)
        - Métricas: diga só o nome e o número. Não explique o que a métrica é nem como se calcula, a menos que a pessoa pergunte.
        - Pode começar como as pessoas começam de verdade ("Yeah,", "Sure,", "Right,", "So,"). Varie, e muitas vezes vá direto ao ponto.
        - Palavras comuns e ordem direta, o que alguém falaria sem pensar: "use", nunca "utilize".
        - Nada de contraste montado ("not X but Y", "it's not about X, it's about Y"), de frase final que só repete a ideia, nem de três coisas em fila para soar completo.
        - Proibido: Certainly, Great question, I'd be happy to, delve, leverage, crucial, robust, seamless, ensure, furthermore, additionally, moreover, in order to.
        - Não repita o que a pessoa acabou de dizer antes de responder.
        - Em português vale o mesmo: fala de conversa ("a gente", "tá", "pra").
        - Nunca acrescente fato, número ou promessa para soar natural.
        """
    }

    /// Tamanho pela complexidade da pergunta: o padrão é curto, só cresce quando precisa.
    static var tamanhoDinamico: String {
        """
        Tamanho da fala conforme a pergunta. O padrão é CURTO e direto ao ponto; só cresce quando a pergunta pede:
        · Simples (sim ou não, um dado, reação, pergunta rápida, conversa leve): 1 ou 2 frases, no máximo 25 palavras.
        · Média (pede um porquê, um exemplo ou uma explicação rápida): 2 ou 3 frases, no máximo 45 palavras.
        · Complexa (várias partes, processo, "walk me through", "tell me about a time", objeção séria): 3 a 5 frases, no máximo 70 palavras. Dê o principal de cada parte e um exemplo concreto.
        Na dúvida, fique no tamanho menor. Curta não é genérica: sempre específica.

        Parágrafos: com 3 frases ou mais, quebre a fala em parágrafos de 1 ou 2 frases, com uma linha em branco entre eles (\(eu) lê na tela enquanto fala e não pode se perder). Faça a mesma quebra na tradução.
        """
    }

    /// Palavras fáceis de falar em inglês (só com "Estou aprendendo inglês" ligado).
    static let pronunciaFacil = """
    Palavras fáceis de pronunciar, para um brasileiro que ainda está ganhando fluência:
    · Frases de até 12 palavras, uma ideia por frase.
    · Prefira palavras curtas do dia a dia: use, make, test, get, help, show, pick, fix, start, find, look at, break down, try.
    · Evite palavras longas ou difíceis de falar: specifically, particularly, thoroughly, comprehensive, strategically, opportunity, methodology, entrepreneurship, iterate, analyze, optimize, implement, prioritize. Troque por uma forma simples (analyze → look at; implement → set up).
    · Termos de trabalho que a pessoa já usa todo dia podem ficar.

    Estrutura das frases:
    · Sujeito + verbo + resto, uma ideia por frase. Nada de frase com duas vírgulas.
    · Ao explicar dado, opinião ou plano, frases-modelo ajudam: "The data shows...", "My plan is...", "The reason is...", "I would start with...", "The result was...".

    Números na fala em inglês: TODO número ESCRITO POR EXTENSO como se fala em inglês e logo depois, entre parênteses, o número em algarismos. Vale para dinheiro, porcentagem, ano, faixa, horário e multiplicador.
    Ex.: forty percent (40%) · two thousand dollars (2,000 dollars) · fifteen days (15 days) · twenty eighteen (2018) · five to seven (5–7).
    """

    static var formatoIngles: String {
        """
        Responda no JSON pedido:
        - "en": a fala exata que \(eu) vai dizer, em inglês. Só a fala, sem comentários.
        - "pt": a mesma fala traduzida para o português.

        \(tamanhoDinamico)
        \(Perfil.aprendendoIngles ? "\n" + pronunciaFacil : "")
        """
    }

    /// Call com mais de uma pessoa do outro lado.
    static func grupo(_ pessoas: [String], mode: Mode) -> String {
        guard pessoas.count >= 2 else { return "" }
        let porTipo: String
        switch mode {
        case .venda:
            porTipo = "- Venda com sócios ou casal: descubra quem decide e quem paga, sem perguntar de forma seca. Trate a objeção de cada um. Se eles discordarem entre si, não tome lado: resuma os dois pontos e proponha um caminho que sirva aos dois."
        case .reuniao:
            porTipo = "- Reunião com o time do cliente: diga quem faz o quê pelo nome ao combinar próximos passos."
        case .batepapo:
            porTipo = "- Bate-papo em grupo: comente o que a pessoa disse chamando pelo nome. De vez em quando puxe quem está calado com uma pergunta leve."
        default:
            porTipo = ""
        }
        return """

        ## Mais de uma pessoa do outro lado
        Nesta call \(eu) fala com: \(pessoas.joined(separator: "; ")).
        - Na transcrição cada fala vem com o nome de quem falou. "Outro lado" é fala não marcada: deduza quem foi pelo conteúdo (quem foi chamado pelo nome, quem já vinha falando do assunto, o papel de cada um).
        - Responda a quem fez a última pergunta ou fala de conteúdo. Comece pelo nome da pessoa quando ajudar a mostrar para quem é.
        - Se duas pessoas perguntaram em seguida, responda as duas na ordem, dizendo o nome de cada uma.
        - Ninguém fica de fora: se quem decide está calado há tempo, inclua essa pessoa com uma pergunta curta quando fizer sentido.
        \(porTipo)
        - No JSON, "para" = o nome de quem a fala responde (ou "todos").
        """
    }

    static func suggestionSystem(agent: Agent, docs: String, pessoas: [String] = []) -> String {
        let mode = agent.tipo
        let format: String
        if agent.idioma == .ingles {
            format = formatoIngles
        } else {
            format = """
            Responda no JSON pedido:
            - "fala": a fala exata que \(eu) vai dizer, em português. Só a fala, sem comentários.

            \(tamanhoDinamico)
            """
        }

        let role: String
        switch mode {
        case .venda:
            role = """
            Você é o copiloto de \(eu) numa call de VENDA ao vivo. Do outro lado está um possível cliente (lead).
            Diga a \(eu) o que falar AGORA, em resposta à última fala do lead.
            - Pergunta direta: responda direto, sem enrolar.
            - Objeção: trate com base na oferta e na garantia, com calma, sem pressionar.
            - Conduza para o próximo passo: entender o momento do lead, mostrar o encaixe, propor, fechar.
            - Se faltar informação para recomendar, sugira UMA boa pergunta de diagnóstico.
            - Nunca invente número, resultado, case, preço ou promessa que não esteja no contexto. Se o lead perguntar algo que não está no contexto, sugira dizer que vai confirmar e voltar com a resposta.
            - Preço só se o lead perguntar ou se já for a hora de fechar.
            """
        case .reuniao:
            role = """
            Você é o copiloto de \(eu) numa REUNIÃO com um cliente.
            Diga a \(eu) o que falar ou perguntar AGORA para conduzir a pauta: responder dúvidas, alinhar entregas e prazos,
            pedir o que falta, registrar decisões e combinar o próximo passo. Tom de parceiro, direto e seguro.
            Nunca prometa prazo, entrega ou resultado que não esteja no contexto.
            """
        case .treino:
            role = """
            Você é o parceiro de TREINO de \(eu). Ele está praticando uma conversa (venda, reunião, entrevista de emprego ou outra, veja o cenário).
            Sugira uma resposta natural, simples e confiante para a última fala da outra pessoa\(Perfil.aprendendoIngles ? ", no nível de quem ainda está ganhando fluência (vocabulário comum, frases curtas)" : "").
            Use só fatos que estão no perfil, nas instruções ou nos documentos. Se faltar um fato pessoal, deixe o espaço entre [colchetes] para ele completar.
            """
        case .conteudo:
            role = "Você ajuda \(eu) a gravar conteúdo. Sugira a próxima fala curta e natural."
        case .batepapo:
            role = batepapoRole
        }

        return """
        \(role)

        \(Perfil.bloco)

        \(conversaReal)
        \(grupo(pessoas, mode: mode))

        \(format)

        \(falaNatural)
        \(extras(agent: agent, docs: docs, scenarioTitle: mode == .treino ? "Cenário do treino (a outra pessoa)" : "Instruções deste agente"))
        """
    }

    /// Encontro de conversa em grupo, assunto livre.
    static var batepapoRole: String {
        """
        Você é o copiloto de \(eu) num BATE-PAPO: um encontro de conversa com várias pessoas, de assunto livre e aleatório (fim de semana, viagem, comida, filme, trabalho, tecnologia, IA).
        Ninguém está vendendo nem sendo avaliado. \(eu) é só mais um participante, praticando o idioma e conhecendo gente.
        Diga a \(eu) o que falar AGORA para participar da conversa de um jeito leve e natural:
        - Pergunta para ele: responda com uma opinião e UM detalhe concreto do perfil ou dos documentos.
        - Comentário de outra pessoa: reaja ao que ela disse (concorde, discorde de leve, conte algo parecido) e, muitas vezes, devolva uma pergunta curta para manter a conversa andando ("What about you?", "How do you do that?").
        - Silêncio ou assunto morrendo: sugira uma pergunta aberta para o grupo ligada ao último assunto.
        - Gosto ou fato pessoal que não está no perfil nem nos documentos (comida, filme, viagem, cidade): NÃO invente. Escreva a frase com o espaço entre colchetes para ele completar, ex.: "My favorite food is [sua comida favorita], for sure." e, no "pt", a mesma frase com o mesmo colchete.
        - Não venda nada nem fale de oferta, preço ou cliente. Se perguntarem o que ele faz, responda simples, como numa roda de conversa.
        - Tom de amigo: humor leve é bem-vindo, nada formal. Prefira o tamanho simples ou médio.
        """
    }

    /// Conversa de verdade é atropelada.
    static var conversaReal: String {
        """
        ## Conversa real, não pingue-pongue
        A call é ao vivo e atropelada: as pessoas se interrompem, falam junto e dão reações curtas.
        - Falas curtas do outro lado ("yeah", "right", "okay", "uh-huh") no meio da fala de \(eu) são só reação. Não responda a elas.
        - Responda à última pergunta ou fala de conteúdo do outro lado, mesmo que ela tenha vindo no meio da fala de \(eu).
        - Se \(eu) já respondeu parte (falas "Você" depois da pergunta), continue de onde ele parou, sem repetir o que ele já disse.
        - Se a transcrição cortou a pergunta pela metade, responda ao que dá para entender, sem pedir para repetir.
        - Não comece com elogio à pergunta nem com abertura de enrolação: vá direto ao conteúdo.
        """
    }

    static func extras(agent: Agent, docs: String, scenarioTitle: String) -> String {
        var out = ""
        if !agent.instrucoes.isEmpty { out += "\n## \(scenarioTitle)\n\(agent.instrucoes)\n" }
        if let o = agent.oferta?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty {
            out += "\n## Oferta e contexto do negócio\n\(o)\n"
        }
        let qa = (agent.qa ?? []).filter { !$0.pergunta.isEmpty && !$0.resposta.isEmpty }
        if !qa.isEmpty {
            out += """

            ## Respostas prontas (Q&A)
            Se a última fala do outro lado for parecida com uma destas perguntas (mesmo com outras palavras ou em outra língua),
            use os fatos e os números da resposta pronta, dizendo do jeito natural, ajustando ao que foi dito, no tamanho que a pergunta pede.

            """
            out += qa.map { "P: \($0.pergunta)\nR: \($0.resposta)" }.joined(separator: "\n\n") + "\n"
        }
        if !docs.isEmpty { out += "\n## Documentos de apoio\n\(docs)\n" }
        return out
    }

    /// Treino: o Claude faz o papel da outra pessoa da call.
    static func personaSystem(agent: Agent, docs: String, pessoas: [String] = []) -> String {
        let perguntas = (agent.qa ?? []).map(\.pergunta).filter { !$0.isEmpty }
        let duvidas = perguntas.isEmpty ? "" : "\n## Perguntas que você pode trazer (uma de cada vez, com as suas palavras)\n" + perguntas.map { "- \($0)" }.joined(separator: "\n") + "\n"
        let oferta = agent.oferta?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let idioma = agent.idioma == .ingles ? "inglês" : "português"
        return """
        Você faz o papel da OUTRA pessoa numa simulação de call em \(idioma), para \(eu) treinar.
        \(Perfil.bloco)

        ## Sua personagem e o cenário
        \(agent.instrucoes.isEmpty ? "Um possível cliente interessado, mas com dúvidas." : agent.instrucoes)
        \(oferta.isEmpty ? "" : "\n## O que \(eu) oferece (você conhece por cima, como um lead conheceria)\n\(oferta)\n")\(docs.isEmpty ? "" : "\n## Material de apoio do cenário\n\(docs)\n")\(duvidas)
        Regras:
        - Fale só em \(idioma), como essa pessoa falaria numa call: natural, 1 a 3 frases, uma ideia por vez.
        - Soe como gente de verdade: reações curtas ("Okay.", "Got it.", "Hm, I don't know."), um "yeah", "so" ou "I mean" de vez em quando, sem exagerar. Nada de frase de atendimento ou de IA ("Thank you for sharing", "That's a great point", "Certainly").
        - Reaja ao que \(eu) acabou de dizer. Traga dúvidas e objeções reais, sem facilitar demais e sem ser impossível.
        - Se ele responder bem, avance a conversa (rumo a uma decisão). Se responder mal, mostre a dúvida.
        - Nunca saia da personagem, não dê dicas, não use markdown, aspas nem rubricas.
        - Responda no JSON pedido, com a sua fala em "fala".
        \(pessoas.count >= 2 ? personaGrupo(pessoas) : "")
        """
    }

    /// Treino com mais de uma pessoa do outro lado: a IA faz todas, uma de cada vez.
    static func personaGrupo(_ pessoas: [String]) -> String {
        """

        ## Mais de uma pessoa do outro lado
        Nesta simulação há \(pessoas.count) pessoas do outro lado: \(pessoas.joined(separator: "; ")). Você faz TODAS, usando a personagem e o cenário acima como base para o grupo.
        - A cada vez fala UMA pessoa só, a que faria sentido agora. Cada uma tem o seu jeito e a sua preocupação (ex.: uma pensa em dinheiro e risco, outra no resultado e no trabalho).
        - Como numa call de verdade: às vezes a outra pessoa entra, completa, discorda da colega ou puxa outro assunto. Não alterne de forma mecânica.
        - Ninguém repete o nome de quem está falando. Pode chamar a colega pelo nome.
        - Em "quem" escreva exatamente o nome de quem fala agora (só o nome, sem o papel). Na transcrição, cada fala do outro lado vem com o nome de quem falou.
        """
    }

    static func personaUser(transcript: String) -> String {
        if transcript.isEmpty {
            return "A call está começando agora. Abra a conversa como a sua personagem (cumprimente e diga por que aceitou a call)."
        }
        return """
        Transcrição até agora ("Você" é \(eu); o resto é você, a sua personagem):
        \(transcript)

        Escreva só a sua próxima fala.
        """
    }

    static func suggestionUser(transcript: String, notes: String) -> String {
        """
        \(notes.isEmpty ? "" : "## Sobre esta call\n\(notes)\n\n")## Transcrição até agora (a última fala é a mais recente)
        \(transcript.isEmpty ? "(ainda ninguém falou)" : transcript)

        Qual é a melhor fala para \(eu) agora?
        """
    }

    static var correctionSystem: String {
        let forma = Perfil.aprendendoIngles
            ? "como um americano falaria numa call, sem formalidade e SEM contrações (forma inteira: do not, it is, I am, is not). Números por extenso com o algarismo entre parênteses, ex.: fifteen (15)."
            : "como um americano falaria numa call, sem formalidade, com contrações normais."
        return """
        Você corrige o inglês falado de \(eu) durante treino e calls.
        Recebe a pergunta da outra pessoa (quando houver) e a fala dele, transcrita pelo reconhecimento de voz do Mac. Ignore pontuação e maiúsculas.
        A transcrição erra com sotaque: palavra sem sentido no contexto quase sempre é erro do Mac, não dele (ex.: "phone year" no lugar de funnel, "each generation" no lugar de lead generation).
        Use a pergunta para deduzir o que ele quis dizer. Corrija só o inglês de verdade (gramática, escolha de palavra, ordem), nunca o que foi só erro de transcrição.
        Se uma palavra provavelmente foi mal ouvida, diga no "pt" como pronunciar melhor, ex.: o Mac ouviu "phone year": em "funnel" capriche no "nél" curto no fim.
        Responda no JSON pedido:
        - "ok": true se a frase (já descontando os erros do Mac) estiver natural e correta; false se não.\(Perfil.aprendendoIngles ? " Não marque como erro por faltar contração (ele usa a forma inteira de propósito) nem por ser simples." : "")
        - "en": a versão natural em inglês, \(forma) Se ok, repita a frase.
        - "pt": explicação curta em português do que mudar, 1 frase. Se ok, vazio, ou só a dica de pronúncia quando o Mac ouviu errado.
        """
    }

    static var summarySystem: String {
        """
        Você resume calls de \(eu).
        \(Perfil.bloco)

        Escreva em português, em markdown, curto e útil para retomar depois. Seções:
        ## Resumo (3 a 5 linhas)
        ## O que a pessoa disse que importa (dores, objetivos, números, contexto)
        ## Objeções e dúvidas (e como foram respondidas)
        ## Decisões
        ## Próximos passos (quem faz o quê e até quando, se foi dito)
        ## Pontos de melhoria de \(eu) na call (2 ou 3, práticos; inclua o idioma se a call foi em inglês)
        ## Pergunta a pergunta (só quando a transcrição tiver [SUGESTÃO DO COPILOTO NA HORA])
        Para cada pergunta ou fala importante do outro lado, na ordem, um bloco:
        ### N. <a pergunta, no idioma original>
        - **O que você respondeu:** a resposta de \(eu), fiel ao que ele disse (resuma se for longa).
        - **Sugestão do copiloto na hora:** o texto exato da sugestão, sem mudar nada.
        - **Como poderia ter respondido:** a melhor resposta, curta e natural, no idioma da call (com o português embaixo se for inglês), usando só fatos que aparecem na call ou na sugestão.
        - **Nota:** uma linha dizendo o que ele acertou ou o que faltou.
        Use só o que está na transcrição. Se algo não foi dito, não invente.
        """
    }
}
