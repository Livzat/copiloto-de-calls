import SwiftUI

// MARK: - Treino técnico (entrevista de media buyer)
//
// A IA monta um caso falso de conta (Google ou Meta) com um problema escondido e uma pista falsa,
// em 3 a 5 telas. O entrevistador (voz no fone) "compartilha" a tela no app; você pede o que
// quer ver, fala o diagnóstico e o plano, e recebe nota, o que acertou, o que faltou e a resposta ideal.

struct TrainScreen: Codable, Identifiable, Equatable {
    var id: String
    var titulo: String
    var periodo: String
    var colunas: [String]
    var linhas: [[String]]
    var nota: String
}

struct TrainCase: Codable, Equatable {
    var plataforma: String
    var empresa: String
    var abertura: String
    var problema_real: String
    var distrator: String
    var plano_ideal: String
    var resposta_ideal_en: String
    var resposta_ideal_pt: String
    var telas: [TrainScreen]
}

@MainActor
final class TechTrain: ObservableObject {
    @Published var caso: TrainCase?
    @Published var shownIDs: [String] = []
    @Published var currentID: String?
    @Published var generating = false
    @Published var revealed = false
    // Avaliação da última resposta
    @Published var nota = ""
    @Published var acertou = ""
    @Published var faltou = ""
    @Published var idealEN = ""
    @Published var idealPT = ""
    @Published var evaluating = false
    /// Google, Meta ou os dois (sorteia).
    @Published var plataforma = UserDefaults.standard.string(forKey: "treinoTecnicoPlataforma") ?? "Google" {
        didSet { UserDefaults.standard.set(plataforma, forKey: "treinoTecnicoPlataforma") }
    }

    var evalTask: Task<Void, Never>?
    /// Caso sendo montado em segundo plano (começa ao escolher o agente).
    var prepTask: Task<Bool, Never>?

    var current: TrainScreen? {
        guard let caso, let id = currentID else { return nil }
        return caso.telas.first { $0.id == id }
    }

    func reset() {
        evalTask?.cancel()
        prepTask?.cancel()
        prepTask = nil
        caso = nil
        shownIDs = []
        currentID = nil
        generating = false
        revealed = false
        clearEval()
    }

    func clearEval() {
        nota = ""; acertou = ""; faltou = ""; idealEN = ""; idealPT = ""
        evaluating = false
    }

    func show(_ id: String) {
        guard let caso, caso.telas.contains(where: { $0.id == id }) else { return }
        currentID = id
        if !shownIDs.contains(id) { shownIDs.append(id) }
    }
}

extension Prompts {
    /// Problemas para sortear: cada caso sai diferente.
    static let problemasGoogle = [
        "conversão contada em dobro (tag do Google Ads e importação do GA4 as duas como ação primária)",
        "campanha que dá o melhor CPA está limitada pelo orçamento e perde muita parcela de impressões, enquanto outra gasta muito com CPA alto",
        "termos de pesquisa ruins (empregos, DIY, 'free', cidades fora da área) em correspondência ampla sem negativas",
        "Performance Max levando crédito de pesquisas de marca (canibalizando a campanha de marca)",
        "CTR bom e muitos cliques mas taxa de conversão caiu de repente: página de destino quebrada ou formulário parou de disparar",
        "lances otimizando para uma conversão fraca (clique no telefone / visualização de página) em vez de ligação qualificada ou formulário",
        "segmentação geográfica com 'presença ou interesse' trazendo cliques de fora da área atendida",
        "anúncios rodando de madrugada e no fim de semana com CPA muito pior, sem programação de anúncios",
    ]
    static let problemasMeta = [
        "fadiga de criativo: frequência alta, CTR caindo e CPM subindo nos mesmos anúncios",
        "pixel e API de conversões duplicando o evento Lead (sem desduplicação por event_id)",
        "conjuntos demais com verba pequena, todos em aprendizado limitado",
        "campanha otimizando para cliques no link em vez de leads, com CPC barato e quase nenhum lead",
        "público muito estreito (interesses empilhados) com CPM alto e entrega travada",
        "formulário instantâneo com muitos leads baratos de baixa qualidade (sem pergunta de qualificação), contra landing page com menos leads e melhor fechamento",
        "um criativo leva quase toda a verba e os outros nem rodam; o vencedor está cansando",
        "posicionamento Audience Network gastando com CTR alto e zero conversão",
    ]

    static let schemaCaso: [String: Any] = [
        "type": "object",
        "properties": [
            "plataforma": ["type": "string"],
            "empresa": ["type": "string"],
            "abertura": ["type": "string"],
            "problema_real": ["type": "string"],
            "distrator": ["type": "string"],
            "plano_ideal": ["type": "string"],
            "resposta_ideal_en": ["type": "string"],
            "resposta_ideal_pt": ["type": "string"],
            "telas": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "string"],
                        "titulo": ["type": "string"],
                        "periodo": ["type": "string"],
                        "colunas": ["type": "array", "items": ["type": "string"]],
                        "linhas": ["type": "array", "items": ["type": "array", "items": ["type": "string"]]],
                        "nota": ["type": "string"],
                    ],
                    "required": ["id", "titulo", "periodo", "colunas", "linhas", "nota"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["plataforma", "empresa", "abertura", "problema_real", "distrator", "plano_ideal", "resposta_ideal_en", "resposta_ideal_pt", "telas"],
        "additionalProperties": false,
    ]

    static let schemaFalaTela: [String: Any] = [
        "type": "object",
        "properties": ["fala": ["type": "string"], "tela": ["type": "string"]],
        "required": ["fala", "tela"], "additionalProperties": false,
    ]

    static let schemaAvaliacao: [String: Any] = [
        "type": "object",
        "properties": [
            "nota": ["type": "string"], "acertou": ["type": "string"], "faltou": ["type": "string"],
            "en": ["type": "string"], "pt": ["type": "string"],
        ],
        "required": ["nota", "acertou", "faltou", "en", "pt"], "additionalProperties": false,
    ]

    /// Regra da fala ideal em inglês: depende de "Estou aprendendo inglês".
    static var falaIdealIngles: String {
        Perfil.aprendendoIngles
            ? "SEM contrações, frases curtas, palavras fáceis, todo número por extenso com o algarismo entre parênteses (ex.: forty dollars ($40))"
            : "em inglês natural de nativo, frases curtas"
    }

    static func caseSystem(agent: Agent, docs: String) -> String {
        """
        Você cria casos de ENTREVISTA TÉCNICA de mídia paga, para \(eu) treinar a fase técnica de entrevistas de emprego em agências dos EUA.
        O caso é uma conta de anúncios fictícia, com números coerentes, que um entrevistador mostra compartilhando a tela.

        Regras do caso:
        - UM problema principal real, que dá para diagnosticar pelos dados (o tema vem no pedido), e UMA pista falsa: algo que parece problema mas não é (ex.: CPC alto numa campanha que converte bem, CTR baixo em PMax, campanha de marca com CPA baratíssimo).
        - 3 a 5 telas. A tela "1" é a visão geral (lista de campanhas, ou de campanhas/conjuntos no Meta). As outras são aprofundamentos que o candidato precisa PEDIR para ver: termos de pesquisa, conjuntos, anúncios, segmentos (dispositivo, horário, local, posicionamento), ações de conversão ou Gerenciador de Eventos, GA4 ou CRM. Pelo menos uma tela confirma o problema principal.
        - Colunas com o nome REAL da plataforma, em inglês (Google: Campaign, Budget, Impr., Clicks, CTR, Avg. CPC, Cost, Conversions, Cost / conv., Conv. rate, Search impr. share, Search lost IS (budget)... Meta: Campaign name, Ad set name, Delivery, Results, Cost per result, Amount spent, Reach, Impressions, Frequency, CPM, CTR (link click-through rate)...). 4 a 8 linhas por tela, até 9 colunas.
        - Números coerentes: as contas batem (custo ÷ conversões = custo por conversão, cliques ÷ impressões = CTR), e as telas de aprofundamento somam com a visão geral. Moeda USD com $ e vírgula de milhar (ex.: $4,500).
        - Empresa fictícia de negócio local dos EUA, no nicho da vaga se houver (home services, saúde, estética...). Cidade dos EUA.
        - "id" das telas: "1", "2", "3"...; "titulo": como aparece na plataforma (ex.: "Google Ads · Search terms · Search | Roof Replacement"); "periodo": ex. "Last 30 days (Oct 18 – Nov 16, 2026)"; "nota": "" ou SÓ um aviso que a própria plataforma mostra (ex.: "Limited by budget", "Learning limited", "Bid strategy learning"). NUNCA escreva no aviso, no título ou em nenhuma tela a conclusão ou uma dica do problema: o candidato tem que achar sozinho pelos números.

        Campos de texto:
        - "plataforma": "Google Ads" ou "Meta Ads".
        - "empresa": nome, nicho e cidade numa linha.
        - "abertura": o que o entrevistador diz ao abrir a tela 1, em inglês falado (1 ou 2 frases, com contrações, natural). Ex.: "So this is one of our roofing clients in Dallas. They say leads got too expensive this month. Take a look and walk me through what you see."
        - "problema_real" (PT): o diagnóstico certo, com os números que provam e em que tela estão.
        - "distrator" (PT): a pista falsa e por que não é o problema.
        - "plano_ideal" (PT): 4 a 6 passos numerados, um por linha, em ordem de prioridade.
        - "resposta_ideal_en": como um media buyer sênior responderia ao final, 70 a 100 palavras, \(falaIdealIngles).
        - "resposta_ideal_pt": a mesma resposta em português.

        \(agent.instrucoes.isEmpty ? "" : "## A vaga / o cenário\n\(agent.instrucoes)\n")
        \(docs.isEmpty ? "" : "## Referências de \(eu) (métricas, tracking, método)\n\(String(docs.prefix(30000)))\n")
        """
    }

    static func techPersonaSystem(agent: Agent, caso: TrainCase, shown: [String]) -> String {
        let data = (try? String(data: JSONEncoder().encode(caso), encoding: .utf8)) ?? ""
        let telas = caso.telas.map { "· tela \($0.id): \($0.titulo)" }.joined(separator: "\n")
        return """
        Você faz o papel do ENTREVISTADOR na fase técnica de uma entrevista de emprego de mídia paga, em inglês, para \(eu) treinar.
        Você é um head of paid media de uma agência dos EUA. Simpático, direto, exigente. Você compartilha a tela de uma conta de cliente e quer ver como o candidato pensa.

        \(agent.instrucoes.isEmpty ? "" : "## Sua personagem e a vaga\n\(agent.instrucoes)\n")
        ## O caso (SÓ VOCÊ SABE a resposta; nunca entregue)
        \(data)

        ## Telas que você pode mostrar
        \(telas)
        Já mostradas: \(shown.isEmpty ? "nenhuma" : shown.joined(separator: ", ")).

        ## Como conduzir
        - Na abertura, mostre a tela 1 e diga a "abertura" do caso.
        - Quando ele pedir um dado que existe numa tela, mostre essa tela ("Sure, here are the search terms.") e coloque o id em "tela". Se pedir algo que não existe no caso, diga que não tem esse dado agora e peça para ele trabalhar com o que tem.
        - Você também pode mostrar uma tela de aprofundamento por conta própria se ele travar por duas respostas seguidas, mas nunca diga a resposta.
        - Resposta vaga ("I would optimize the campaigns"): peça detalhe ("Optimize how? What exactly would you change first?").
        - Se ele cair na pista falsa, questione de leve ("Is that really the main issue? Why?").
        - Se ele acertar o problema, peça o plano, o que faria primeiro e como mediria. Depois, uma pergunta de acompanhamento (como explicaria ao cliente, quanto tempo esperaria).
        - Quando ele tiver diagnóstico e plano (ou depois de umas 8 trocas), encerre: agradeça e diga que o exercício acabou.
        - Fale como gente: inglês natural, 1 a 3 frases, contrações, sem markdown. Nunca saia da personagem.

        Responda no JSON pedido:
        - "fala": a sua fala.
        - "tela": o id da tela que você mostra AGORA junto com esta fala ("1", "2"...), ou "" se não muda a tela.
        """
    }

    static func evalSystem(caso: TrainCase) -> String {
        let data = (try? String(data: JSONEncoder().encode(caso), encoding: .utf8)) ?? ""
        return """
        Você avalia a resposta de \(eu) num treino de entrevista técnica de mídia paga (ele é o candidato).
        O caso completo, com a resposta certa:
        \(data)

        Avalie SÓ a última resposta dele, considerando as telas que já foram mostradas e o que o entrevistador perguntou.
        A transcrição erra com sotaque: palavra sem sentido quase sempre é erro do Mac. Avalie a ideia técnica, não a transcrição.

        Responda no JSON pedido, em português (menos "en"):
        - "nota": de 0 a 10, no formato "7/10". Peso: diagnóstico certo com número (40%), prioridade e plano concreto (30%), não cair na pista falsa (15%), clareza (15%). Se ainda era cedo para o diagnóstico (só viu a tela 1), avalie se ele leu os dados certos e pediu a tela certa.
        - "acertou": o que ele acertou, 1 ou 2 frases curtas. Se nada, "".
        - "faltou": o que faltou ou errou, 1 ou 2 frases curtas, direto (qual número olhar, qual tela pedir, qual passo vem antes).
        - "en": a resposta ideal para ESTE momento da conversa, como ele falaria: até 70 palavras, \(falaIdealIngles), modelos "What I see here is...", "My hypothesis is...", "The first thing I would check is...", "I would...". Não use dado de tela que ainda não foi mostrada (pode PEDIR a tela).
        - "pt": a mesma resposta em português.
        """
    }
}

extension CallModel {
    var isTechTraining: Bool { mode == .treino && agent.tecnico == true }

    /// Começa a montar o caso já (ao escolher o agente), para o Treinar não esperar 30 s.
    func techTrainPrepare() {
        guard isTechTraining, techTrain.caso == nil, techTrain.prepTask == nil, hasKey else { return }
        techTrain.prepTask = Task { await self.buildCase() }
    }

    /// Monta o caso antes da 1ª fala do entrevistador (ou espera o que já está sendo montado).
    func techTrainEnsureCase() async -> Bool {
        if techTrain.caso != nil { return true }
        if let t = techTrain.prepTask { return await t.value }
        let t = Task { await self.buildCase() }
        techTrain.prepTask = t
        return await t.value
    }

    private func buildCase() async -> Bool {
        config = Config.load()
        guard let key = config.apiKey else { return false }
        techTrain.generating = true
        defer { techTrain.generating = false }
        let ag = agent
        var plat = techTrain.plataforma
        if plat == "Os dois" { plat = Bool.random() ? "Google" : "Meta" }
        let tema = (plat == "Meta" ? Prompts.problemasMeta : Prompts.problemasGoogle).randomElement()!
        status = "Montando o caso (\(plat == "Meta" ? "Meta Ads" : "Google Ads"))..."
        let user = "Plataforma: \(plat == "Meta" ? "Meta Ads" : "Google Ads").\nProblema principal deste caso: \(tema).\nCrie o caso."
        var acc = ""
        do {
            for try await chunk in ClaudeClient(apiKey: key).stream(model: config.modelTecnica, system: Prompts.caseSystem(agent: ag, docs: store.docsText(for: ag)),
                                                                   user: user, effort: "low", maxTokens: 12000, schema: Prompts.schemaCaso) {
                if Task.isCancelled { return false }
                acc += chunk
            }
            guard let data = acc.data(using: .utf8) else { return false }
            let caso = try JSONDecoder().decode(TrainCase.self, from: data)
            techTrain.caso = caso
            status = "Caso pronto: aperte Treinar"
            return true
        } catch {
            status = "Caso não montado: \(error.localizedDescription)"
            techTrain.prepTask = nil
            return false
        }
    }

    /// Avalia a resposta técnica do turno (junto com a correção do inglês).
    func techEvaluate(_ answer: String) {
        guard let caso = techTrain.caso, let key = config.apiKey else { return }
        techTrain.evalTask?.cancel()
        let shown = techTrain.shownIDs
        let model = config.modelTecnica
        let t = transcript(last: 30, withPending: false)
        techTrain.evalTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if Task.isCancelled { return }
            techTrain.clearEval()
            techTrain.evaluating = true
            let user = """
            Telas já mostradas: \(shown.joined(separator: ", "))

            ## Conversa até agora ("Você" é \(Perfil.nome))
            \(t)

            ## Última resposta de \(Perfil.nome)
            \(answer)
            """
            var acc = ""
            do {
                for try await chunk in ClaudeClient(apiKey: key).stream(model: model, system: Prompts.evalSystem(caso: caso), user: user,
                                                                       effort: "low", maxTokens: 2048, schema: Prompts.schemaAvaliacao) {
                    if Task.isCancelled { return }
                    acc += chunk
                    techTrain.nota = PartialJSON.string("nota", in: acc) ?? ""
                    techTrain.acertou = PartialJSON.string("acertou", in: acc) ?? ""
                    techTrain.faltou = PartialJSON.string("faltou", in: acc) ?? ""
                    techTrain.idealEN = PartialJSON.string("en", in: acc) ?? ""
                    techTrain.idealPT = PartialJSON.string("pt", in: acc) ?? ""
                }
            } catch {
                techTrain.faltou = "Erro na avaliação: \(error.localizedDescription)"
            }
            if Task.isCancelled { return }
            techTrain.idealEN = CallModel.paraFalar(techTrain.idealEN, final: true)
            techTrain.evaluating = false
        }
    }

    /// Caso novo: conversa nova e outro problema sorteado.
    func techTrainNewCase() {
        Task {
            if running { await stop() }
            saveSession()
            resetForSession()   // zera a conversa e já começa a montar o próximo caso
            status = "Montando o caso novo..."
        }
    }
}

// MARK: - Telas

/// A "tela compartilhada" do entrevistador: tabela no jeito do gerenciador.
struct TrainScreenView: View {
    let screen: TrainScreen
    let plataforma: String

    private var color: Color { plataforma.contains("Meta") ? Color(red: 0.03, green: 0.4, blue: 1) : Color(red: 0.1, green: 0.45, blue: 0.91) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(color)
                Text("TELA \(screen.id)").font(.caption2.weight(.heavy)).foregroundStyle(color)
                Text(screen.titulo).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
            }
            Text(screen.periodo).font(.caption2).foregroundStyle(.secondary)
            if !screen.nota.isEmpty {
                Label(screen.nota, systemImage: "exclamationmark.circle").font(.caption2).foregroundStyle(.orange)
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    row(screen.colunas, header: true)
                    ForEach(Array(screen.linhas.enumerated()), id: \.offset) { i, r in
                        row(r, header: false)
                            .background(i % 2 == 1 ? Color.primary.opacity(0.04) : Color.clear)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor).opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.4)))
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { j, c in
                Text(c)
                    .font(header ? .caption2.weight(.bold) : .caption.monospacedDigit())
                    .foregroundStyle(header ? color : .primary)
                    .lineLimit(2)
                    .frame(width: j == 0 ? 210 : 88, alignment: j == 0 ? .leading : .trailing)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 4)
            }
        }
        .background(header ? color.opacity(0.08) : Color.clear)
    }
}

/// Coluna da direita no treino técnico: a tela que o entrevistador mostra + abas das já vistas.
struct TrainScreensPanel: View {
    @ObservedObject var train: TechTrain

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if train.generating {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Montando o caso (uns 20 segundos)...").font(.callout).foregroundStyle(.secondary)
                }
                .padding(10)
            } else if let caso = train.caso {
                HStack(spacing: 6) {
                    Text(caso.plataforma.uppercased()).font(.caption2.weight(.heavy)).foregroundStyle(.blue)
                    Text(caso.empresa).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    ForEach(train.shownIDs, id: \.self) { id in
                        Button { train.currentID = id } label: {
                            Text(id).font(.caption2.weight(.bold))
                                .foregroundStyle(train.currentID == id ? .white : .blue)
                                .frame(width: 20, height: 18)
                                .background(RoundedRectangle(cornerRadius: 4).fill(train.currentID == id ? Color.blue : Color.blue.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .help("Ver a tela \(id) de novo")
                    }
                }
                if let s = train.current {
                    TrainScreenView(screen: s, plataforma: caso.plataforma)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }
}

/// Coluna da esquerda no treino técnico: avaliação, resposta ideal, plataforma, caso novo, revelar.
struct TrainEvalPanel: View {
    @EnvironmentObject var model: CallModel
    @ObservedObject var train: TechTrain

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.doc.horizontal").foregroundStyle(.purple)
                Text("TREINO TÉCNICO").font(.caption.weight(.heavy)).tracking(0.5).foregroundStyle(.purple)
                Spacer()
                Picker("", selection: $train.plataforma) {
                    Text("Google").tag("Google")
                    Text("Meta").tag("Meta")
                    Text("Os dois").tag("Os dois")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.running)
                .onChange(of: train.plataforma) { _, _ in
                    if !model.running && model.lines.isEmpty { train.reset(); model.techTrainPrepare() }
                }
                .help("Plataforma do caso")
                Button { model.techTrainNewCase() } label: { Label("Caso novo", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(.borderless)
                    .disabled(train.caso == nil || train.generating)
            }

            if train.caso == nil && !train.generating {
                Text("Aperte Treinar. A IA monta uma conta com um problema escondido e uma pista falsa. O entrevistador mostra a tela e pergunta o que você vê.\n\nPeça o que quiser ver (\"Can I see the search terms?\"). Depois de cada resposta vem a nota, o que faltou e a resposta ideal.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if train.evaluating || !train.nota.isEmpty || !train.faltou.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("SUA RESPOSTA").font(.caption.weight(.heavy)).foregroundStyle(.purple)
                        if train.evaluating { ProgressView().controlSize(.mini) }
                        Spacer()
                        if !train.nota.isEmpty {
                            Text(train.nota).font(.title3.weight(.heavy)).foregroundStyle(notaColor)
                        }
                    }
                    if !train.acertou.isEmpty { Label(train.acertou, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green) }
                    if !train.faltou.isEmpty { Label(train.faltou, systemImage: "arrow.up.circle.fill").font(.callout).foregroundStyle(.orange) }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.purple.opacity(0.08)))
            }

            if !train.idealEN.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("COMO RESPONDER").font(.caption.weight(.heavy)).foregroundStyle(.orange)
                    Text(train.idealEN).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)
                    if !train.idealPT.isEmpty { Text(train.idealPT).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
            }

            if let caso = train.caso {
                if train.revealed {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("GABARITO").font(.caption.weight(.heavy)).foregroundStyle(.red)
                        Text("Problema: \(caso.problema_real)").font(.callout.weight(.semibold))
                        Text("Pista falsa: \(caso.distrator)").font(.callout)
                        Text(caso.plano_ideal).font(.callout)
                        Divider()
                        Text(CallModel.paraFalar(caso.resposta_ideal_en, final: true)).font(.callout.weight(.medium))
                        Text(caso.resposta_ideal_pt).font(.caption).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.06)))
                } else {
                    Button { train.revealed = true } label: { Label("Ver o gabarito", systemImage: "eye") }
                        .buttonStyle(.borderless)
                        .help("Mostra o problema certo, a pista falsa e a resposta ideal")
                }
            }
        }
        .padding(10)
        .onAppear { model.techTrainPrepare() }
    }

    private var notaColor: Color {
        let n = Int(train.nota.split(separator: "/").first ?? "") ?? 0
        return n >= 8 ? .green : (n >= 5 ? .orange : .red)
    }
}
