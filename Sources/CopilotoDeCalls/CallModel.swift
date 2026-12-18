import AppKit
import Foundation
import Translation

enum Speaker: String, Codable {
    case cliente, voce
    var label: String {
        switch self {
        case .cliente: "Cliente"
        case .voce: "Você"
        }
    }
}

struct Line: Identifiable, Equatable, Codable {
    var id: UUID = UUID()
    let speaker: Speaker
    var original: String
    var traducao: String?
    let time: Date
    /// Quem falou do outro lado, quando há mais de uma pessoa (nil = não marcado).
    var quem: String?
    /// Sugestão que o copiloto mostrou para responder esta fala (entra no resumo).
    var sugestao: String? = nil
}

/// Pessoas do outro lado da call. Texto livre: "Ana (CEO), Bruno (marketing)".
enum Participants {
    /// Cada entrada completa (nome + papel), na ordem digitada.
    static func entries(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Só o nome (o que vem antes do parêntese ou do traço).
    static func name(_ entry: String) -> String {
        let cut = entry.firstIndex { "(-–—".contains($0) } ?? entry.endIndex
        let n = entry[..<cut].trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? entry : n
    }

    static func names(_ text: String) -> [String] { entries(text).map(name) }
}

@MainActor
final class CallModel: ObservableObject {
    let store: AgentStore

    // Transcrição
    @Published var lines: [Line] = []
    @Published var pending: [Speaker: String] = [:]
    @Published var pendingPT: String?
    @Published var running = false
    @Published var busy = false
    @Published var status = "Pronto"

    // Dados da call
    @Published var autoSuggest = true
    @Published var name = ""
    @Published var subject = ""
    @Published var notes = ""

    // Mais de uma pessoa do outro lado.
    @Published var participants = ""
    /// Quem está falando agora do outro lado (marcado por ele). nil = não marcado.
    @Published var currentWho: String?
    /// Para quem a sugestão responde (a IA diz).
    @Published var suggestionTo = ""
    var people: [String] { Participants.names(participants) }
    var isGroup: Bool { people.count >= 2 && mode != .conteudo }
    private var lastClienteFinalAt = Date.distantPast

    // Sugestão
    @Published var suggestionEN = ""
    @Published var suggestionPT = ""
    @Published var suggesting = false
    @Published var suggestionLatency: String?
    // A sugestão que estava na tela antes da nova: fica embaixo, menor, para não sumir no meio da leitura.
    @Published var previousEN = ""
    @Published var previousPT = ""

    // Treino
    @Published var correctionEN = ""
    @Published var correctionPT = ""
    @Published var personaThinking = false
    /// Treino no seu tempo: o lead só faz a próxima pergunta quando você aperta o botão.
    @Published var treinoManual = UserDefaults.standard.object(forKey: "treinoManual") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(treinoManual, forKey: "treinoManual")
            if !treinoManual && waitingNext { nextQuestion() }
        }
    }
    @Published var waitingNext = false

    // Tradução: pacote de idioma
    @Published var translationConfig: TranslationSession.Configuration?
    @Published var translationMissing = false

    // Janela
    @Published var showAjustes = false
    @Published var opacity: Double = 0.94 { didSet { applyWindowSettings() } }
    weak var panel: NSPanel?

    // De onde vem cada voz (fica salvo). Vazio = padrão.
    @Published var micUID = UserDefaults.standard.string(forKey: "micUID") ?? "" {
        didSet { UserDefaults.standard.set(micUID, forKey: "micUID") }
    }
    @Published var otherAppID = UserDefaults.standard.string(forKey: "otherAppID") ?? "" {
        didSet { UserDefaults.standard.set(otherAppID, forKey: "otherAppID") }
    }
    @Published var micLevel: Float = 0
    @Published var otherLevel: Float = 0
    /// Nome do que está sendo usado agora (para mostrar na tela).
    @Published var micInUse = ""
    @Published var otherInUse = ""

    // Teleprompter
    @Published var script = ""

    var config = Config.load()
    private var clienteT: LiveTranscriber?
    private var voceT: LiveTranscriber?
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var translator: Translator?
    private let voice = Voice()
    private var autoTask: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var correctTask: Task<Void, Never>?
    private var personaTask: Task<Void, Never>?
    private var personaWait: Task<Void, Never>?
    private var pendingTranslateAt = Date.distantPast
    private var pendingTranslating = false
    private var startedAt: Date?
    /// Você já está falando a sugestão da tela: ela não é cortada nem trocada até o outro lado falar algo de verdade.
    private var suggestionLocked = false
    var lastVoceAt = Date.distantPast

    // Sugestão mais rápida: resposta pronta do Q&A na hora + tempo de cada etapa.
    private var pendingQA: QA?
    private var qaShowing = false
    private var lastClientePartialAt = Date.distantPast
    private var finalAt = Date.distantPast
    private var finalLag: Double = 0
    private var lastEchoLog = Date.distantPast

    let techTrain = TechTrain()

    // Sugestão adiantada: começa a ser escrita escondida e aparece quando o lead passa a palavra.
    private var draftAcc = ""
    private var draftDone = false
    private var revealed = true
    private var revealAt = Date()

    // Conversa atual e histórico
    @Published var sessionID = UUID()
    @Published var history: [Session] = []
    private var sessionResumo: String?

    init(store: AgentStore) {
        self.store = store
        history = SessionFiles.list()
    }

    var agent: Agent { store.selected }
    var mode: Mode { agent.tipo }
    var language: CallLanguage { agent.idioma }
    var isRoleplay: Bool { mode == .treino }
    var hasKey: Bool { config.apiKey != nil }

    func applyWindowSettings() {
        guard let panel else { return }
        panel.alphaValue = opacity
    }

    // MARK: - Iniciar / parar

    func toggle() {
        Task { running ? await stop() : await start() }
    }

    func start() async {
        guard !running, !busy, mode != .conteudo else { return }
        busy = true
        defer { busy = false }
        config = Config.load()

        status = "Pedindo acesso ao microfone..."
        guard await MicCapture.requestAccess() else {
            status = "Sem acesso ao microfone: marque o Copiloto de Calls em Ajustes do Sistema > Privacidade > Microfone."
            Self.openPrivacySettings("Privacy_Microphone")
            return
        }

        do {
            status = "Preparando a transcrição (na 1ª vez baixa o idioma)..."
            let locale = language.locale
            // Seu microfone: modo preciso + palavras do seu trabalho (o Mac erra menos termo técnico).
            let me = LiveTranscriber(locale: locale, fast: false, vocabulary: language == .ingles ? vocabulary() : []) { [weak self] text, final in
                Task { @MainActor in self?.handle(.voce, text, final) }
            }
            try await me.prepare()
            voceT = me
            // Treino: enquanto a voz do lead toca, o microfone manda silêncio (senão a fala dele entrava na sua).
            me.muted = false
            voice.onBusyChange = { [weak me] busy in me?.muted = busy }

            if language == .ingles {
                if await Translator.isInstalled() {
                    let tr = Translator()
                    translator = tr
                    translationMissing = false
                    // A 1ª tradução carrega o modelo (~9 s); aquece agora para a 1ª fala sair rápida.
                    Task { _ = await tr.translate("Hello, how are you?") }
                } else {
                    translator = nil
                    translationMissing = true
                }
            }

            let micMeter = LevelMeter { [weak self] l in Task { @MainActor in self?.micLevel = l } }
            let m = MicCapture { buffer in me.feed(buffer); micMeter.feed(buffer) }
            let chosen = micUID.isEmpty ? nil : AudioDevices.inputs().first { $0.uid == micUID }
            if !micUID.isEmpty && chosen == nil {
                status = "O microfone escolhido não está conectado. Usando o padrão do Mac."
            }
            try m.start(uid: chosen?.uid, name: chosen?.name)
            micInUse = chosen?.name ?? (AudioDevices.defaultInputName() ?? "padrão do Mac")
            mic = m

            if !isRoleplay {
                // Numa call de verdade, a outra pessoa vem pelo som do computador.
                let cli = LiveTranscriber(locale: locale) { [weak self] text, final in
                    Task { @MainActor in self?.handle(.cliente, text, final) }
                }
                try await cli.prepare()
                clienteT = cli
                status = "Pedindo acesso ao som do computador..."
                let otherMeter = LevelMeter { [weak self] l in Task { @MainActor in self?.otherLevel = l } }
                let s = SystemAudioCapture { buffer in cli.feed(buffer); otherMeter.feed(buffer) }
                s.onError = { [weak self] error in
                    Task { @MainActor in self?.status = "Som do computador parou: \(error.localizedDescription)" }
                }
                let app = otherAppID.isEmpty ? nil : otherAppID
                try await s.start(appBundleID: app)
                otherInUse = app.map { id in AudioDevices.apps().first { $0.bundleID == id }?.name ?? id } ?? "todo o som do Mac"
                system = s
            }

            running = true
            warmUp()
            startedAt = startedAt ?? Date()
            status = isRoleplay ? "Treino: o lead vai abrir a conversa" : "Ouvindo"
            if isRoleplay && lines.isEmpty { personaTurn() }
        } catch {
            status = "Erro: \(error.localizedDescription)"
            if (error as NSError).domain == "Copiloto", status.contains("Gravação de áudio") || status.contains("som do sistema") {
                Self.openPrivacySettings("Privacy_AudioCapture")
            }
            await teardown()
        }
    }

    /// Abre a tela certa de Ajustes > Privacidade e Segurança.
    static func openPrivacySettings(_ anchor: String) {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)",
            "x-apple.systempreferences:com.apple.preference.security?\(anchor)",
        ]
        for u in urls {
            if let url = URL(string: u), NSWorkspace.shared.open(url) { return }
        }
    }

    func stop() async {
        guard running else { return }
        running = false
        await teardown()
        status = "Parado"
    }

    private func teardown() async {
        personaTask?.cancel()
        personaWait?.cancel()
        voice.stop()
        personaThinking = false
        waitingNext = false
        mic?.stop()
        mic = nil
        await system?.stop()
        system = nil
        await clienteT?.finish()
        await voceT?.finish()
        clienteT = nil
        voceT = nil
        autoTask?.cancel()
        micLevel = 0
        otherLevel = 0
        micInUse = ""
        otherInUse = ""
    }

    func clear() {
        lines.removeAll()
        pending.removeAll()
        pendingPT = nil
        suggestionEN = ""
        suggestionPT = ""
        previousEN = ""
        previousPT = ""
        correctionEN = ""
        correctionPT = ""
        suggestionLatency = nil
        suggestionLocked = false
        suggestionTo = ""
        currentWho = nil
        startedAt = running ? Date() : nil
    }

    // MARK: - Quem está falando (mais de uma pessoa do outro lado)

    /// ⌥⌘1…4 ou clique no nome: marca quem está falando agora.
    /// Se ninguém está falando e o último bloco é do outro lado, ele também recebe o nome (corrigir depois).
    func markSpeaker(_ index: Int?) {
        guard isGroup else { return }
        let who = index.flatMap { $0 < people.count ? people[$0] : nil }
        currentWho = who
        if pending[.cliente] == nil, let i = lines.indices.last, lines[i].speaker == .cliente {
            lines[i].quem = who
            saveSession()
        }
        status = who.map { "Falando agora: \($0)" } ?? "Quem fala: não marcado (a IA deduz)"
    }

    /// Nome que aparece na tela e vai para a IA.
    func label(_ speaker: Speaker, quem: String?) -> String {
        guard speaker == .cliente, isGroup || quem != nil else { return speaker.label }
        return quem ?? "Outro lado"
    }

    // MARK: - Conversas (sessões)

    var sessionTitle: String {
        if !name.isEmpty || !subject.isEmpty {
            return [name, subject].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return lines.isEmpty ? "Nova conversa" : "Conversa · \(agent.nome)"
    }

    /// Salva a conversa atual (só se tiver alguma fala).
    func saveSession() {
        guard !lines.isEmpty else { return }
        let s = Session(
            id: sessionID, agenteID: agent.id, agenteNome: agent.nome,
            nome: name, assunto: subject, notas: notes,
            inicio: startedAt ?? lines.first?.time ?? Date(), atualizado: Date(),
            falas: lines, resumo: sessionResumo,
            participantes: participants.isEmpty ? nil : participants,
            custo: CostMeter.shared.conversa)
        SessionFiles.save(s)
        if let i = history.firstIndex(where: { $0.id == s.id }) {
            history[i] = s
        } else {
            history.insert(s, at: 0)
        }
    }

    func newSession() {
        Task {
            if running { await stop() }
            saveSession()
            resetForSession()
            status = "Nova conversa"
        }
    }

    func openSession(_ s: Session) {
        Task {
            if running { await stop() }
            saveSession()
            resetForSession()
            sessionID = s.id
            name = s.nome
            subject = s.assunto
            notes = s.notas
            participants = s.participantes ?? ""
            lines = s.falas
            startedAt = s.inicio
            sessionResumo = s.resumo
            CostMeter.shared.conversa = s.custo ?? 0
            if store.agents.contains(where: { $0.id == s.agenteID }) { store.selectedID = s.agenteID }
            status = "Conversa aberta. Iniciar continua nela."
        }
    }

    func deleteSession(_ id: UUID) {
        SessionFiles.delete(id)
        history.removeAll { $0.id == id }
        if id == sessionID {
            resetForSession()
        }
    }

    func resetForSession() {
        suggestTask?.cancel()
        techTrain.reset()
        techTrainPrepare()
        clear()
        sessionID = UUID()
        sessionResumo = nil
        CostMeter.shared.conversa = 0
        startedAt = nil
        name = ""
        subject = ""
        notes = ""
        participants = ""
    }

    // MARK: - Tradução: baixar o pacote de idioma

    func requestTranslationDownload() {
        translationConfig = TranslationSession.Configuration(source: Translator.source, target: Translator.target)
    }

    func translationPrepared() async {
        if await Translator.isInstalled() {
            translator = Translator()
            translationMissing = false
            for line in lines where line.speaker != .voce && line.traducao == nil {
                translateLine(line.id, line.original)
            }
        }
        translationConfig = nil
    }

    /// Palavras que o Mac deve esperar ouvir de você: termos de negócio + seu nome + nomes da call.
    private func vocabulary() -> [String] {
        var v = [
            "sales", "funnel", "lead", "leads", "clients", "agency", "marketing", "landing page", "checkout",
            "upsell", "launch", "webinar", "budget", "pricing", "proposal", "contract", "deadline", "onboarding",
            "paid media", "media buyer", "Meta Ads", "Google Ads", "ROAS", "CPA", "CPM", "CTR", "CPL", "ROI",
            "creatives", "hook", "UGC", "tracking", "pixel", "A/B test", "scale", "scaling", "ad spend", "LTV",
            "full refund", "money back", "guarantee", "Brazil",
        ]
        let extra = Perfil.nome + " " + agent.nome + " " + participants + " " + name
        let skip: Set<String> = ["Treino", "Venda", "Reunião", "Lead", "Call", "Bate", "Papo"]
        for w in extra.components(separatedBy: CharacterSet.letters.inverted) where w.count > 2 && w.first?.isUppercase == true && !skip.contains(w) {
            v.append(w)
        }
        return v
    }

    // MARK: - Resultados da transcrição

    private func handle(_ speaker: Speaker, _ raw: String, _ isFinal: Bool) {
        // No treino, ignora o que o microfone pegar da voz do lead.
        if speaker == .voce && isRoleplay && voice.busy { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Conversa real é atropelada: "yeah", "right", "uh-huh" do outro lado enquanto você fala
        // é só reação. Não vira turno novo, não corta e não troca a sugestão que você está lendo.
        let reaction = speaker == .cliente && isReaction(text)
        if speaker == .cliente && !isFinal && !text.isEmpty { lastClientePartialAt = Date() }

        if speaker == .voce && !text.isEmpty && pending[.cliente] != nil && Date().timeIntervalSince(lastEchoLog) > 5 {
            // Sua voz "ouvida" enquanto o outro lado fala: quase sempre é o microfone pegando o alto-falante.
            lastEchoLog = Date()
            CallLog.write("sua voz ouvida junto com o outro lado (eco?): \(text.suffix(60))")
        }
        if speaker == .voce && !text.isEmpty {
            lastVoceAt = Date()
            // Você começou a falar: a sugestão da tela fica parada até o outro lado falar algo de verdade.
            if revealed { suggestionLocked = true }
        } else if speaker == .cliente && !text.isEmpty && !reaction && !isFinal {
            // O outro lado está falando de verdade: espera ele terminar para sugerir.
            autoTask?.cancel()
            if !revealed {
                // O rascunho escondido ficou velho; refaz quando ele terminar.
                suggestTask?.cancel()
                suggesting = false
                revealed = true
            } else if suggesting && !suggestionLocked && !isRoleplay {
                // A sugestão que estava saindo era para uma pergunta pela metade.
                suggestTask?.cancel()
                suggesting = false
            }
        }

        if isFinal {
            pending[speaker] = nil
            if speaker == .cliente { pendingPT = nil }
            guard !text.isEmpty else { return }
            addFinal(speaker, text)
            // O que você fala entra na transcrição e o quadro usa na próxima atualização,
            // mas a fala na tela NÃO muda enquanto você fala.
            if speaker == .voce { lastVoceAt = Date() }
            if speaker == .cliente {
                if !reaction {
                    // Quanto o Mac demorou para fechar a frase depois da última palavra ouvida.
                    finalAt = Date()
                    let lag = finalAt.timeIntervalSince(lastClientePartialAt)
                    finalLag = lag < 10 ? lag : 0
                    CallLog.write(String(format: "outro lado terminou (texto +%.1fs): %@", finalLag, String(text.suffix(80))))
                    scheduleAutoSuggest()
                }
            } else if isRoleplay {
                // Corrige o turno inteiro (você pode ter falado em várias frases).
                correct(lines.last?.speaker == .voce ? lines.last!.original : text)
                if isTechTraining { techEvaluate(lines.last?.speaker == .voce ? lines.last!.original : text) }
                if treinoManual {
                    waitingNext = true
                    status = "Leia a correção e aperte Próxima pergunta (⌥⌘N)"
                } else {
                    schedulePersonaReply()
                }
            }
        } else {
            pending[speaker] = text.isEmpty ? nil : text
            if speaker == .cliente {
                translatePending(text)
            } else if isRoleplay {
                personaWait?.cancel()
            }
        }
    }

    /// Palavras de reação curta (inglês e português).
    private static let reactionWords: Set<String> = [
        "yeah", "yes", "yep", "yup", "uh", "huh", "uh-huh", "mhm", "mm", "mmm", "mm-hmm", "hmm", "hm",
        "ok", "okay", "right", "sure", "cool", "nice", "great", "good", "got", "it", "gotcha", "i", "see",
        "makes", "sense", "perfect", "totally", "exactly", "interesting", "awesome", "wow", "oh", "ah",
        "alright", "all", "true", "absolutely", "definitely", "that's", "thats", "so", "and", "love", "that",
        "sim", "tá", "ta", "uhum", "aham", "entendi", "certo", "beleza", "legal", "show", "claro", "isso", "é", "hum",
    ]

    /// Reação curta do outro lado enquanto você fala (ou logo depois). Pergunta nunca é reação.
    private func isReaction(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains("?") else { return false }
        let voceFalando = pending[.voce] != nil || Date().timeIntervalSince(lastVoceAt) < 3
        guard voceFalando else { return false }
        let keep = CharacterSet.letters.union(CharacterSet(charactersIn: "'-"))
        let words = text.lowercased().components(separatedBy: keep.inverted).filter { !$0.isEmpty }
        return !words.isEmpty && words.count <= 4 && words.allSatisfy { Self.reactionWords.contains($0) }
    }

    /// A sugestão da tela desce para "anterior" antes de entrar a nova.
    private func keepPrevious() {
        if !suggestionEN.isEmpty || !suggestionPT.isEmpty {
            previousEN = suggestionEN
            previousPT = suggestionPT
        }
        suggestionEN = ""
        suggestionPT = ""
        suggestionTo = ""
        suggestionLocked = false
        qaShowing = false
    }

    /// Junta as falas seguidas da mesma pessoa num bloco só (um turno).
    /// Com várias pessoas, só junta se for a mesma pessoa marcada e sem pausa longa
    /// (sem marcação, pausa de 2 s vira bloco novo: pode ser outra pessoa e a IA deduz).
    private func addFinal(_ speaker: Speaker, _ text: String, who: String? = nil) {
        let quem = speaker == .cliente && isGroup ? (who ?? currentWho) : nil
        let sameTurn: Bool = {
            guard let last = lines.last, last.speaker == speaker else { return false }
            guard speaker == .cliente && isGroup else { return true }
            if last.quem != quem { return false }
            return quem != nil || Date().timeIntervalSince(lastClienteFinalAt) < 2
        }()
        if sameTurn, let i = lines.indices.last {
            lines[i].original += " " + text
            if speaker == .cliente && language == .ingles { translateLine(lines[i].id, lines[i].original) }
        } else {
            var line = Line(speaker: speaker, original: text, time: Date())
            line.quem = quem
            lines.append(line)
            if speaker == .cliente && language == .ingles { translateLine(line.id, text) }
        }
        if speaker == .cliente { lastClienteFinalAt = Date() }
        saveSession()
    }

    private func translateLine(_ id: UUID, _ text: String) {
        guard let translator else { return }
        Task {
            let pt = await translator.translate(text)
            // Só grava se o bloco não cresceu enquanto traduzia (senão vale a tradução mais nova).
            if let i = lines.firstIndex(where: { $0.id == id }), lines[i].original == text {
                lines[i].traducao = pt
                saveSession()
            }
        }
    }

    /// Blocos para a tela, o mais novo primeiro. A fala em andamento entra no bloco da mesma pessoa.
    struct Turn: Identifiable {
        let id: String
        let speaker: Speaker
        let text: String
        let live: String?
        let pt: String?
        let ptLive: String?
        var quem: String? = nil
        var label: String = ""
        /// Posição da pessoa na lista (cor própria). nil = não marcado.
        var personIndex: Int? = nil
    }

    var turns: [Turn] {
        let names = people
        func make(_ id: String, _ sp: Speaker, _ text: String, live: String?, pt: String?, ptLive: String?, quem: String?) -> Turn {
            Turn(id: id, speaker: sp, text: text, live: live, pt: pt, ptLive: ptLive, quem: quem,
                 label: label(sp, quem: quem), personIndex: quem.flatMap { names.firstIndex(of: $0) })
        }
        var out = lines.map { make($0.id.uuidString, $0.speaker, $0.original, live: nil, pt: $0.traducao, ptLive: nil, quem: $0.quem) }
        for sp in [Speaker.cliente, .voce] {
            guard let p = pending[sp], !p.isEmpty else { continue }
            let ptLive = sp == .cliente ? pendingPT : nil
            let quem = sp == .cliente && isGroup ? currentWho : nil
            if let last = out.last, last.speaker == sp, lines.last?.speaker == sp, !isGroup || sp == .voce || last.quem == quem {
                out[out.count - 1] = make(last.id, sp, last.text, live: p, pt: last.pt, ptLive: ptLive, quem: last.quem)
            } else {
                out.append(make("falando-\(sp.rawValue)", sp, "", live: p, pt: nil, ptLive: ptLive, quem: quem))
            }
        }
        return out.reversed()
    }

    /// Tradução da fala em andamento, no máximo a cada 0,6 s.
    private func translatePending(_ text: String) {
        guard let translator, !pendingTranslating, Date().timeIntervalSince(pendingTranslateAt) > 0.6 else { return }
        pendingTranslating = true
        pendingTranslateAt = Date()
        Task {
            let pt = await translator.translate(text)
            pendingTranslating = false
            if pending[.cliente] != nil { pendingPT = pt }
        }
    }

    // MARK: - Treino: o lead responde

    private func schedulePersonaReply() {
        personaWait?.cancel()
        personaWait = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            if Task.isCancelled { return }
            personaTurn()
        }
    }

    /// Botão / ⌥⌘N: o lead faz a próxima pergunta.
    func nextQuestion() {
        guard isRoleplay, running else { return }
        personaWait?.cancel()
        waitingNext = false
        personaTurn()
    }

    /// O Claude fala como o lead. A voz começa na 1ª frase pronta, sem esperar o resto.
    func personaTurn() {
        waitingNext = false
        config = Config.load()
        guard let key = config.apiKey else {
            status = "Falta a chave da Anthropic: abra Ajustes (⌘,) e cole a sua."
            return
        }
        personaTask?.cancel()
        voice.stop()
        let ag = agent
        let techCase = isTechTraining
        let group = isGroup && !techCase
        let names = people
        let model = config.modelSuggest
        personaThinking = true
        keepPrevious()
        if !group { voice.person = 0 }

        personaTask = Task {
            // Treino técnico: monta o caso antes da 1ª fala do entrevistador.
            if techCase {
                guard await techTrainEnsureCase(), let caso = techTrain.caso else {
                    personaThinking = false
                    return
                }
                _ = caso
            }
            if Task.isCancelled { return }
            let system = techCase
                ? Prompts.techPersonaSystem(agent: ag, caso: techTrain.caso!, shown: techTrain.shownIDs)
                : Prompts.personaSystem(agent: ag, docs: store.docsText(for: ag), pessoas: group ? Participants.entries(participants) : [])
            let user = Prompts.personaUser(transcript: transcript(last: 40, withPending: false))
            var raw = ""
            var acc = ""
            var spoken = 0
            var who: String?
            do {
                for try await chunk in ClaudeClient(apiKey: key).stream(model: model, system: system, user: user, effort: "low", maxTokens: 2048, schema: techCase ? Prompts.schemaFalaTela : (group ? Prompts.schemaQuemFala : Prompts.schemaFala)) {
                    if Task.isCancelled { return }
                    raw += chunk
                    // Com várias pessoas, "quem" vem antes da fala: já fecha o nome e escolhe a voz.
                    if group && who == nil, raw.contains("\"fala\""), let q = PartialJSON.string("quem", in: raw) {
                        who = names.first { $0.caseInsensitiveCompare(q.trimmingCharacters(in: .whitespaces)) == .orderedSame } ?? q
                        currentWho = who
                        voice.person = who.flatMap { names.firstIndex(of: $0) } ?? 0
                    }
                    acc = PartialJSON.string("fala", in: raw) ?? ""
                    pending[.cliente] = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                    // Fala cada frase assim que ela termina.
                    let chars = Array(acc)
                    var cut = spoken
                    for i in spoken..<chars.count where ".?!".contains(chars[i]) && (i + 1 < chars.count && chars[i + 1] == " ") {
                        cut = i + 1
                    }
                    if cut > spoken {
                        voice.say(String(chars[spoken..<cut]))
                        spoken = cut
                    }
                }
            } catch {
                personaThinking = false
                pending[.cliente] = nil
                status = "Treino parou: \(error.localizedDescription)"
                return
            }
            if Task.isCancelled { return }
            // Treino técnico: a tela que o entrevistador mostra junto com esta fala.
            if techCase, let t = PartialJSON.string("tela", in: raw)?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
                techTrain.show(t)
            }
            let chars = Array(acc)
            if spoken < chars.count { voice.say(String(chars[spoken...])) }
            personaThinking = false
            pending[.cliente] = nil
            let text = acc.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            addFinal(.cliente, text, who: who)
            suggestionLocked = false
            status = "Treino: sua vez de responder"
            // No treino técnico não tem cola: a resposta ideal vem depois que você responde.
            if autoSuggest && !techCase { suggest() }
        }
    }

    // MARK: - Sugestão

    /// O lead fechou uma frase: já começa a escrever a sugestão (escondida).
    /// Se ele passar a palavra (1,2 s de silêncio), ela aparece, quase sempre já pronta.
    private func scheduleAutoSuggest() {
        autoTask?.cancel()
        guard autoSuggest, mode != .conteudo, hasKey else { return }
        // Modo econômico: não escreve a sugestão adiantada (que às vezes é jogada fora quando o outro lado
        // continua falando). Gasta menos e demora um pouco mais para aparecer.
        let adiantada = !Perfil.economico
        if adiantada { startSuggestion(show: false) }
        // Procura a pergunta no Q&A no próprio Mac enquanto a IA escreve.
        pendingQA = nil
        if language == .ingles && !isGroup,
           let text = lines.last(where: { $0.speaker == .cliente })?.original {
            let id = agent.id
            Task { pendingQA = await QAMatcher.shared.best(for: text, agentID: id) }
        }
        autoTask = Task {
            // 0,7 s de silêncio.
            try? await Task.sleep(for: .milliseconds(700))
            // Se você ainda estiver falando (o outro lado te interrompeu), a nova só aparece
            // numa pausa sua, para o texto não trocar no meio da frase.
            // Só conta fala SUA que está mudando agora, e no máximo 3 s
            // (microfone aberto pegando o alto-falante travaria a sugestão para sempre).
            let waitStart = Date()
            while !Task.isCancelled && Date().timeIntervalSince(lastVoceAt) < 0.8 && Date().timeIntervalSince(waitStart) < 3 {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if Task.isCancelled { CallLog.write("sugestão cancelada (o outro lado voltou a falar)"); return }
            let waited = Date().timeIntervalSince(waitStart)
            if waited > 0.3 { CallLog.write(String(format: "esperou sua fala %.1fs%@", waited, waited >= 3 ? " (limite: microfone pode estar pegando o alto-falante)" : "")) }
            if adiantada { reveal() } else { startSuggestion(show: true) }
        }
    }

    private func reveal() {
        CallLog.write("mostrou a sugestão\(pendingQA != nil && !draftDone ? " (Q&A)" : draftDone ? " (já pronta)" : "")")
        revealed = true
        revealAt = Date()
        keepPrevious()
        // Pergunta conhecida e a IA ainda não terminou: mostra a resposta pronta do Q&A já.
        if !draftDone, let qa = pendingQA {
            qaShowing = true
            suggestionEN = Self.paraFalar(qa.resposta, final: true)
            suggestionPT = "Resposta pronta (Q&A). Se você ainda não começou a falar, a IA ajusta em seguida."
            suggestionLatency = timing(ia: "Q&A na hora")
            suggesting = true
            return
        }
        if !draftAcc.isEmpty {
            publish(draftAcc, final: draftDone)
            suggestionLatency = timing(ia: "pronta")
        } else {
            suggestionLatency = nil
        }
        suggesting = !draftDone
    }

    /// Tempo de cada etapa, no cabeçalho da sugestão: o Mac fechar a frase · espera do silêncio · IA.
    private func timing(ia: String) -> String {
        var parts: [String] = []
        if finalLag > 0.05 { parts.append(String(format: "texto %.1fs", finalLag)) }
        let w = revealAt.timeIntervalSince(finalAt)
        if w >= 0 && w < 30 { parts.append(String(format: "espera %.1fs", w)) }
        parts.append("IA \(ia)")
        return parts.joined(separator: " · ")
    }

    /// ⌥⌘S: sugestão nova agora.
    func suggest() {
        startSuggestion(show: true)
    }

    private func startSuggestion(show: Bool) {
        config = Config.load()
        guard let key = config.apiKey else {
            if show {
                suggestionEN = ""
                suggestionPT = "Falta a chave da Anthropic: abra Ajustes (⌘,) e cole a sua."
            }
            return
        }
        suggestTask?.cancel()
        let ag = agent
        let group = isGroup
        let system = Prompts.suggestionSystem(agent: ag, docs: store.docsText(for: ag),
                                              pessoas: group ? Participants.entries(participants) : [])
        let user = Prompts.suggestionUser(transcript: transcript(last: 40, withPending: true), notes: callNotes())
        let model = suggestionModel(ag)
        let english = language == .ingles

        draftAcc = ""
        draftDone = false
        revealed = show
        revealAt = Date()
        if show {
            keepPrevious()
            suggesting = true
            suggestionLatency = nil
        }
        suggestTask = Task {
            do {
                let schema = suggestionSchema(english: english, group: group)
                for try await chunk in ClaudeClient(apiKey: key).stream(model: model, system: system, user: user, effort: "low", maxTokens: 2048, schema: schema) {
                    if Task.isCancelled { return }
                    draftAcc += chunk
                    if revealed && !qaShowing {
                        if suggestionLatency == nil {
                            suggestionLatency = timing(ia: String(format: "%.1fs", Date().timeIntervalSince(revealAt)))
                        }
                        publish(draftAcc)
                    }
                }
            } catch {
                if !Task.isCancelled && revealed && !qaShowing {
                    suggestionEN = ""
                    suggestionPT = "Sem sugestão: \(error.localizedDescription)"
                }
            }
            if !Task.isCancelled {
                draftDone = true
                if revealed {
                    if qaShowing {
                        // Troca pela versão da IA só se você ainda não começou a ler em voz alta.
                        qaShowing = false
                        if !suggestionLocked && !draftAcc.isEmpty {
                            publish(draftAcc, final: true)
                            suggestionLatency = timing(ia: String(format: "Q&A na hora, ajustada em %.1fs", Date().timeIntervalSince(revealAt)))
                        } else {
                            suggestionPT = ""
                            recordSuggestion()
                        }
                    } else {
                        publish(draftAcc, final: true)
                    }
                    suggesting = false
                }
            }
        }
    }

    private func suggestionModel(_ ag: Agent) -> String { config.modelSuggest }

    private func suggestionSchema(english: Bool, group: Bool) -> [String: Any] {
        english ? (group ? Prompts.schemaParaEnPt : Prompts.schemaEnPt) : (group ? Prompts.schemaParaFala : Prompts.schemaFala)
    }

    /// No Iniciar: deixa o contexto (CV, documentos, Q&A) guardado na IA por 1 hora antes da 1ª pergunta,
    /// e prepara a busca no Q&A. Assim a 1ª sugestão não sai fria.
    private func warmUp() {
        let ag = agent
        Task { await QAMatcher.shared.prepare(agent: ag) }
        guard let key = config.apiKey, mode != .conteudo, !isTechTraining, !Perfil.economico else { return }
        let group = isGroup
        let system = Prompts.suggestionSystem(agent: ag, docs: store.docsText(for: ag),
                                              pessoas: group ? Participants.entries(participants) : [])
        let model = suggestionModel(ag)
        let schema = suggestionSchema(english: language == .ingles, group: group)
        Task {
            do {
                for try await _ in ClaudeClient(apiKey: key).stream(model: model, system: system, user: "Teste de conexão: responda só com campos vazios.",
                                                                   effort: "low", maxTokens: 16, schema: schema) {}
            } catch {}
        }
    }

    private func publish(_ acc: String, final: Bool = false) {
        // "para" só fecha quando a fala começou (senão o nome sairia pela metade).
        if isGroup, acc.contains(language == .ingles ? "\"en\"" : "\"fala\"") {
            suggestionTo = PartialJSON.string("para", in: acc) ?? ""
        } else {
            suggestionTo = ""
        }
        if language == .ingles {
            // Todo número com a pronúncia por extenso, mesmo se o modelo esquecer.
            let en = PartialJSON.string("en", in: acc) ?? ""
            suggestionEN = Self.paraFalar(en, final: final)
            suggestionPT = PartialJSON.string("pt", in: acc) ?? ""
        } else {
            suggestionEN = PartialJSON.string("fala", in: acc) ?? ""
            suggestionPT = ""
        }
        if final { recordSuggestion() }
    }

    /// Guarda a sugestão mostrada na fala do outro lado que ela responde (vai para o resumo).
    private func recordSuggestion() {
        let en = suggestionEN.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !en.isEmpty, !suggestionPT.hasPrefix("Sem sugestão"),
              let i = lines.lastIndex(where: { $0.speaker != .voce }) else { return }
        let pt = suggestionPT.trimmingCharacters(in: .whitespacesAndNewlines)
        lines[i].sugestao = pt.isEmpty ? en : "\(en)\n(PT) \(pt)"
        saveSession()
    }

    private func correct(_ text: String) {
        guard let key = config.apiKey else { return }
        correctTask?.cancel()
        let model = config.modelSuggest
        let pergunta = lines.last { $0.speaker == .cliente }?.original ?? ""
        let user = pergunta.isEmpty ? "Fala de \(Perfil.nome): \(text)" : "Pergunta da outra pessoa: \(pergunta)\n\nFala de \(Perfil.nome) (transcrita): \(text)"
        correctTask = Task {
            // Espera você terminar o turno (cada pedaço novo cancela e recomeça).
            try? await Task.sleep(for: .milliseconds(1200))
            if Task.isCancelled { return }
            var acc = ""
            do {
                for try await chunk in ClaudeClient(apiKey: key).stream(model: model, system: Prompts.correctionSystem, user: user, effort: "low", maxTokens: 1024, schema: Prompts.schemaCorrecao) {
                    acc += chunk
                }
            } catch {
                if !Task.isCancelled { correctionPT = "Sem correção: \(error.localizedDescription)" }
                return
            }
            if Task.isCancelled { return }
            if PartialJSON.bool("ok", in: acc) == true {
                let dica = PartialJSON.string("pt", in: acc)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                correctionEN = "✓ \(PartialJSON.string("en", in: acc) ?? text)"
                correctionPT = dica.isEmpty ? "Ficou natural." : "Ficou natural. \(dica)"
            } else {
                correctionEN = Self.paraFalar(PartialJSON.string("en", in: acc) ?? text, final: true)
                correctionPT = PartialJSON.string("pt", in: acc) ?? ""
            }
        }
    }

    /// Com "Estou aprendendo inglês": sem contração e todo número com a pronúncia por extenso,
    /// mesmo se o modelo esquecer. Desligado: o texto como veio.
    static func paraFalar(_ en: String, final: Bool) -> String {
        Perfil.aprendendoIngles ? NumberSpeller.spell(Contractions.expand(en), final: final) : en
    }

    // MARK: - Resumo pós-call

    func summarize() {
        Task { await summarizeAndSave() }
    }

    private func summarizeAndSave() async {
        if running { await stop() }
        guard !lines.isEmpty else {
            status = "Nada para resumir ainda."
            return
        }
        config = Config.load()
        busy = true
        defer { busy = false }

        var summary = ""
        if let key = config.apiKey {
            status = "Resumindo a call..."
            let user = """
            Tipo de call: \(mode.label) · agente: \(agent.nome) · idioma: \(language.label)
            \(isRoleplay ? "Foi um TREINO: o outro lado é a IA fazendo um papel. Foque o resumo no desempenho de \(Perfil.nome)." : "")
            \(isGroup ? "Havia MAIS DE UMA PESSOA do outro lado: separe o que cada uma disse e quer, e diga quem decide. \"Outro lado\" = fala não marcada (deduza quem foi pelo conteúdo, se der)." : "")
            \(callNotes())
            \(hasSuggestions ? "Na transcrição, [SUGESTÃO DO COPILOTO NA HORA] é o que o copiloto mostrou para \(Perfil.nome) responder àquela fala. Inclua a seção \"## Pergunta a pergunta\"." : "")

            ## Transcrição
            \(transcript(last: nil, withPending: false, withSuggestion: true))
            """
            do {
                for try await chunk in ClaudeClient(apiKey: key).stream(model: config.modelSummary, system: Prompts.summarySystem, user: user, effort: "high", maxTokens: 16000) {
                    summary += chunk
                }
            } catch {
                summary = "_Resumo não gerado: \(error.localizedDescription)_"
                status = "Resumo não gerado: \(error.localizedDescription)"
            }
        } else {
            summary = "_Resumo não gerado: falta a chave da Anthropic (Ajustes, ⌘,)._"
        }

        let date = Self.dateString(startedAt ?? Date())
        let defaultName = isRoleplay ? "Treino" : "Sem-Nome"
        let nameSlug = Self.slug(name.isEmpty ? defaultName : name)
        let subjectSlug = Self.slug(subject.isEmpty ? agent.nome : subject)
        let fileName = "Resumo_\(date)_\(mode.category)_\(nameSlug)-\(subjectSlug).md"
        let subj = subject.isEmpty ? agent.nome : subject
        let title = name.isEmpty ? "Call | \(subj)" : "Call com \(name) | \(subj)"

        let doc = """
        # \(title)

        Data: \(date) · Agente: \(agent.nome) · Idioma: \(language.label) · Gasto da IA: \(CostMeter.texto(CostMeter.shared.conversa))
        \(notes.isEmpty ? "" : "\nContexto: \(notes)\n")
        \(summary)

        ## Transcrição

        \(transcript(last: nil, withPending: false, withTranslation: true, withSuggestion: true))
        """

        do {
            try FileManager.default.createDirectory(at: config.callsFolder, withIntermediateDirectories: true)
            var url = config.callsFolder.appendingPathComponent(fileName)
            var n = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = config.callsFolder.appendingPathComponent(fileName.replacingOccurrences(of: ".md", with: "-\(n).md"))
                n += 1
            }
            try doc.write(to: url, atomically: true, encoding: .utf8)
            sessionResumo = url.path
            saveSession()
            status = "Salvo: \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            status = "Erro ao salvar: \(error.localizedDescription)"
        }
    }

    // MARK: - Texto da transcrição

    func callNotes() -> String {
        var parts: [String] = []
        if !name.isEmpty { parts.append("Pessoa: \(name)") }
        if isGroup { parts.append("Do outro lado: \(Participants.entries(participants).joined(separator: ", "))") }
        if !subject.isEmpty { parts.append("Assunto: \(subject)") }
        if !notes.isEmpty { parts.append("Observações: \(notes)") }
        return parts.joined(separator: "\n")
    }

    private var hasSuggestions: Bool { lines.contains { $0.sugestao != nil } }

    func transcript(last: Int?, withPending: Bool, withTranslation: Bool = false, withSuggestion: Bool = false) -> String {
        let slice = last.map { Array(lines.suffix($0)) } ?? lines
        var out: [String] = []
        for l in slice {
            out.append("\(label(l.speaker, quem: l.quem)): \(l.original)")
            if withTranslation, let pt = l.traducao { out.append("    (PT) \(pt)") }
            if withSuggestion, let sug = l.sugestao {
                out.append("    [SUGESTÃO DO COPILOTO NA HORA] " + sug.replacingOccurrences(of: "\n", with: "\n    "))
            }
        }
        if withPending {
            if let p = pending[.cliente] { out.append("\(label(.cliente, quem: isGroup ? currentWho : nil)) (falando): \(p)") }
            if let p = pending[.voce] { out.append("Você (falando): \(p)") }
        }
        return out.joined(separator: "\n")
    }

    private static func dateString(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    private static func slug(_ s: String) -> String {
        let plain = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let words = plain.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
    }
}
