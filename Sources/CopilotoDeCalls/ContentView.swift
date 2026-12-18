import SwiftUI
import Translation
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: CallModel
    @EnvironmentObject var store: AgentStore
    @StateObject private var ui = HeaderState()
    @StateObject private var ajustes = AjustesModel()
    @ObservedObject private var gasto = CostMeter.shared

    var body: some View {
        if !ajustes.onboardingFeito {
            ZStack {
                VisualEffect().ignoresSafeArea()
                OnboardingView(ajustes: ajustes).padding(.top, 24)
            }
            .frame(minWidth: 700, minHeight: 560)
        } else {
            mainView
        }
    }

    private var mainView: some View {
        ZStack {
            VisualEffect().ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if ui.showDetails { details }
                if model.mode == .conteudo {
                    Divider().opacity(0.3)
                    Teleprompter()
                } else {
                    if model.isGroup { speakersBar }
                    if let c = model.agent.cola, !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { colaCard(c) }
                    // Treino técnico: a "tela compartilhada" ocupa a largura toda, como numa call de verdade.
                    if model.isTechTraining { TrainScreensPanel(train: model.techTrain).padding(.bottom, 6) }
                    // Tela dividida: o que você fala à esquerda, o que o outro lado fala à direita.
                    // Resposta grande não empurra a pergunta do cliente para fora da tela.
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            columnTitle("VOCÊ", color: .orange)
                            // A sugestão nova fica em cima e a anterior desce, em vermelho.
                            ScrollView {
                                if model.isTechTraining {
                                    VStack(spacing: 0) {
                                        TrainEvalPanel(train: model.techTrain)
                                        if !model.correctionEN.isEmpty || model.waitingNext { correctionCard }
                                    }
                                } else {
                                VStack(spacing: 0) {
                                    suggestionCard
                                    if model.isRoleplay && (!model.correctionEN.isEmpty || model.waitingNext) { correctionCard }
                                    previousCard
                                }
                                }
                            }
                        }
                        .frame(minWidth: 340, maxWidth: .infinity)
                        Divider()
                        VStack(spacing: 0) {
                            columnTitle(outroTitulo, color: .cyan)
                            transcriptView(outroLado: true)
                        }
                        .frame(minWidth: 300, maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(minWidth: model.mode == .conteudo ? 380 : 700, minHeight: 460)
        .translationTask(model.translationConfig) { session in
            try? await session.prepareTranslation()
            await model.translationPrepared()
        }
        .sheet(isPresented: $ui.showHistory) {
            HistoryView { ui.showHistory = false }
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showAjustes) {
            AjustesView(ajustes: ajustes) { model.showAjustes = false }
        }
        .sheet(item: $ui.editing) { agent in
            AgentEditor(agent: agent, isNew: !store.agents.contains { $0.id == agent.id }) {
                ui.editing = nil
            }
            .environmentObject(store)
        }
    }

    // MARK: Cabeçalho

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.running ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(CostMeter.texto(gasto.conversa))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Gasto estimado da IA nesta conversa, pelo preço público da Anthropic. Hoje, neste app: \(CostMeter.texto(gasto.hoje)).\(Perfil.economico ? " Modo econômico ligado." : "")")
                Button { ui.showDetails.toggle() } label: { Image(systemName: "slider.horizontal.3") }
                    .help("Dados desta call")
                Button { model.showAjustes = true } label: { Image(systemName: "gearshape") }
                    .help("Ajustes: chave, perfil, inglês e modo econômico (⌘,)")
            }
            .buttonStyle(.borderless)

            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .foregroundStyle(.secondary)
                Text(model.sessionTitle)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Button { model.newSession() } label: { Label("Nova", systemImage: "square.and.pencil") }
                    .help("Salvar esta conversa e começar uma nova")
                Button { ui.showHistory = true } label: { Label("Histórico", systemImage: "clock.arrow.circlepath") }
                    .help("Conversas anteriores")
            }
            .buttonStyle(.borderless)
            .font(.callout)

            HStack(spacing: 6) {
                // Seletor por grupos: treino com a IA e calls de verdade.
                AgentPickerButton()
                    .disabled(model.running)
                Button { ui.editing = store.selected } label: { Image(systemName: "pencil") }
                    .help("Editar este agente")
                    .disabled(model.running)
                Button { ui.editing = Agent(nome: "Novo agente", tipo: .venda, idioma: .portugues, instrucoes: "", oferta: "") } label: {
                    Image(systemName: "plus")
                }
                .help("Criar agente")
                .disabled(model.running)

                if model.mode != .conteudo {
                    Button {
                        model.toggle()
                    } label: {
                        Label(model.running ? "Parar" : (model.isRoleplay ? "Treinar" : "Iniciar"),
                              systemImage: model.running ? "stop.fill" : "play.fill")
                    }
                    .disabled(model.busy)
                }
                // Para a call (se estiver rodando), gera o resumo RES_ e abre no Finder.
                if !model.lines.isEmpty {
                    Button { model.summarize() } label: {
                        if model.busy {
                            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Resumindo...") }
                        } else {
                            Label("Encerrar e resumir", systemImage: "doc.text.fill")
                        }
                    }
                    .disabled(model.busy)
                    .help("Para de ouvir, gera o resumo e salva em Documentos > Copiloto de Calls")
                }
            }
            .buttonStyle(.borderless)

            if model.mode != .conteudo { AudioSourcesRow() }
            if model.isRoleplay {
                HStack(spacing: 6) {
                    Image(systemName: "forward.fill").frame(width: 14).foregroundStyle(.secondary)
                    Text("Próxima pergunta").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $model.treinoManual) {
                        Text("Eu aperto").tag(true)
                        Text("Automática").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                }
                .help("Eu aperto: a correção fica na tela até você apertar Próxima pergunta (⌥⌘N). Automática: o lead segue logo depois da sua resposta.")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 30)
        .padding(.bottom, 6)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Nome da pessoa", text: $model.name)
                TextField("Assunto", text: $model.subject)
            }
            TextField("Do outro lado, se for mais de uma pessoa: Ana (CEO), Bruno (marketing)", text: $model.participants)
                .help("Separe por vírgula. Com 2 ou mais nomes, aparece a barra de quem está falando (⌥⌘1 a ⌥⌘4) e a IA responde para a pessoa certa.")
                .disabled(model.running && model.isRoleplay)
            TextField("Contexto desta call (nicho, o que já sabe, objetivo)", text: $model.notes, axis: .vertical)
                .lineLimit(1...3)
            HStack {
                Toggle("Sugestão automática", isOn: $model.autoSuggest)
                Spacer()
                Text("Opacidade").font(.caption)
                Slider(value: $model.opacity, in: 0.35...1).frame(width: 90)
            }
            HStack {
                Button("Nova conversa") { model.newSession() }
                Spacer()
                Button("Encerrar e resumir") { model.summarize() }
                    .disabled(model.busy || model.lines.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: Números do caso (cola fixa do agente)

    private func colaCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { ui.colaOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "number.square.fill")
                    Text("LEMBRETES FIXOS").font(.caption2.weight(.heavy))
                    Spacer()
                    Image(systemName: ui.colaOpen ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .foregroundStyle(.yellow)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if ui.colaOpen {
                Text(Perfil.aprendendoIngles ? NumberSpeller.stress(text) : text)
                    .font(.system(size: 13, weight: .semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.yellow.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.yellow.opacity(0.5)))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    // MARK: Quem está falando (mais de uma pessoa do outro lado)

    private var speakersBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.2.wave.2").foregroundStyle(.secondary)
            Text(model.isRoleplay ? "Do outro lado" : "Falando").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(model.people.prefix(4).enumerated()), id: \.offset) { i, n in
                let on = model.currentWho == n
                Button { model.markSpeaker(i) } label: {
                    Text(model.isRoleplay ? n : "\(n) ⌥⌘\(i + 1)")
                        .font(.caption.weight(on ? .bold : .regular))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(PersonColor.of(i).opacity(on ? 0.45 : 0.15)))
                        .overlay(Capsule().stroke(PersonColor.of(i).opacity(on ? 1 : 0.4)))
                }
                .buttonStyle(.plain)
                .disabled(model.isRoleplay)
                .help("Marca \(n) como quem está falando agora. Se ninguém está falando, corrige o último bloco do outro lado.")
            }
            if !model.isRoleplay {
                Button { model.markSpeaker(nil) } label: {
                    Text("? ⌥⌘0").font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.gray.opacity(model.currentWho == nil ? 0.4 : 0.12)))
                }
                .buttonStyle(.plain)
                .help("Não sei quem está falando: a IA deduz pelo conteúdo")
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: O que falar (em destaque, no topo)

    private var suggestionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble.fill")
                Text(model.isRoleplay ? "SUGESTÃO DE RESPOSTA" : "O QUE FALAR")
                    .font(.caption.weight(.heavy))
                if model.suggesting { ProgressView().controlSize(.mini) }
                if let l = model.suggestionLatency {
                    Text(l).font(.caption2).foregroundStyle(.secondary)
                }
                if model.isGroup && !model.suggestionTo.isEmpty {
                    Text("PARA \(model.suggestionTo.uppercased())")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.3)))
                }
                Spacer()
                Button("Sugerir ⌥⌘S") { model.suggest() }
                    .controlSize(.small)
            }
            .foregroundStyle(Color.accentColor)

            if !model.hasKey {
                Button { model.showAjustes = true } label: {
                    Label("Falta a chave da Anthropic para as sugestões. Clique aqui para colocar.", systemImage: "key.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            } else if model.suggestionEN.isEmpty && model.suggestionPT.isEmpty {
                Text(model.suggesting ? "Pensando na resposta..." : model.isRoleplay ? "Aparece aqui depois que o lead falar." : "Aparece aqui quando o cliente terminar de falar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !model.suggestionEN.isEmpty {
                paragraphs(model.suggestionEN, size: 19, weight: .bold, style: .primary, gap: 10)
            }
            if !model.suggestionPT.isEmpty {
                paragraphs(model.suggestionPT, size: 14, weight: .regular, style: .secondary, gap: 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.22)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.85), lineWidth: 1.5))
        .shadow(color: Color.accentColor.opacity(0.35), radius: 10)
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    /// A sugestão que estava na tela antes da atual, em vermelho, embaixo.
    @ViewBuilder private var previousCard: some View {
        if !model.previousEN.isEmpty || !model.previousPT.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("ANTERIOR").font(.caption2.weight(.heavy)).foregroundStyle(.red)
                if !model.previousEN.isEmpty {
                    paragraphs(model.previousEN, size: 15, weight: .semibold, style: .primary, gap: 8)
                }
                if !model.previousPT.isEmpty {
                    paragraphs(model.previousPT, size: 12, weight: .regular, style: .secondary, gap: 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.red.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.red.opacity(0.6), lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// Fala grande em blocos com respiro: usa as quebras do modelo; se ele não quebrou e passou de 30 palavras,
    /// junta as frases de 2 em 2.
    private func paragraphs(_ text: String, size: CGFloat, weight: Font.Weight, style: HierarchicalShapeStyle, gap: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(Self.splitParagraphs(text).enumerated()), id: \.offset) { _, p in
                Text(p)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(style)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func splitParagraphs(_ text: String) -> [String] {
        let byModel = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if byModel.count > 1 { return byModel }
        guard text.split(separator: " ").count > 30 else { return [text] }
        // Frases: termina em . ? ! seguido de espaço e letra maiúscula.
        var sentences: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            current.append(c)
            if ".?!".contains(c), i + 2 < chars.count, chars[i + 1] == " ", chars[i + 2].isUppercase {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current.trimmingCharacters(in: .whitespaces)) }
        return stride(from: 0, to: sentences.count, by: 2).map { sentences[$0..<min($0 + 2, sentences.count)].joined(separator: " ") }
    }

    private var correctionCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SUA ÚLTIMA FALA").font(.caption2.weight(.heavy)).foregroundStyle(.green)
            Text(model.correctionEN).font(.system(size: 14, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            if model.correctionEN.isEmpty && model.waitingNext {
                Text("Corrigindo...").font(.system(size: 14)).foregroundStyle(.secondary)
            }
            if !model.correctionPT.isEmpty {
                Text(model.correctionPT).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.waitingNext {
                HStack {
                    Spacer()
                    Button { model.nextQuestion() } label: {
                        Label("Próxima pergunta  ⌥⌘N", systemImage: "forward.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.regular)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.12)))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var outroTitulo: String {
        switch model.mode {
        case .treino: model.isTechTraining ? "ENTREVISTADOR (IA) · TELA COMPARTILHADA" : "LEAD (IA)"
        case .batepapo: "GRUPO"
        default: model.isGroup ? "OUTRO LADO" : "CLIENTE"
        }
    }

    private func columnTitle(_ title: String, color: Color) -> some View {
        HStack {
            Text(title).font(.caption.weight(.heavy)).foregroundStyle(color)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    // MARK: Conversa (a mais nova em cima), uma coluna para cada lado

    private func transcriptView(outroLado: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 1).id("topo")
                    if outroLado && model.translationMissing {
                        HStack {
                            Text("A tradução para o português precisa ser baixada uma vez.")
                                .font(.caption)
                            Button("Baixar") { model.requestTranslationDownload() }
                        }
                        .padding(8)
                        .background(.orange.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if outroLado && model.personaThinking && model.pending[.cliente] == nil {
                        Text("O lead está pensando...").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.turns.filter { ($0.speaker != .voce) == outroLado }) { t in
                        TurnView(turn: t)
                    }
                    if outroLado && model.lines.isEmpty && model.pending.isEmpty && !model.personaThinking {
                        Text(emptyHint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.top, 12)
                    }
                }
                .padding(12)
            }
            .onChange(of: model.lines.count) { withAnimation { proxy.scrollTo("topo", anchor: .top) } }
            .onChange(of: model.lines.last?.original) { proxy.scrollTo("topo", anchor: .top) }
            .onChange(of: model.pending[.cliente]) { proxy.scrollTo("topo", anchor: .top) }
            .onChange(of: model.pending[.voce]) { proxy.scrollTo("topo", anchor: .top) }
        }
    }

    private var emptyHint: String {
        if model.isTechTraining {
            return "Quando o caso estiver pronto, aperte Treinar: o entrevistador mostra a tela aqui em cima e fala no seu fone. Peça o que quiser ver."
        }
        if model.isRoleplay {
            return "Aperte Treinar: a IA faz o papel do lead e fala no seu fone. Você responde em voz alta.\n\nO cenário vem do agente (lápis para editar)."
        }
        return model.running ? "Ouvindo..." : "Aperte Iniciar quando a call começar.\nUse fone de ouvido para não misturar as vozes."
    }
}

/// Um turno da conversa. Inglês grande e escuro; português pequeno, como observação.
struct TurnView: View {
    let turn: CallModel.Turn

    private var isCliente: Bool { turn.speaker != .voce }
    private var color: Color {
        if turn.speaker == .cliente, let i = turn.personIndex { return PersonColor.of(i) }
        switch turn.speaker {
        case .cliente: return .cyan
        case .voce: return .orange
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text((turn.label.isEmpty ? turn.speaker.label : turn.label).uppercased() + (turn.live != nil ? " · falando" : ""))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(color)
                english
                    .font(.system(size: isCliente ? 18 : 15, weight: isCliente ? .semibold : .regular))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let pt = portuguese {
                    Text(pt)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Parte já fechada em preto; o que a pessoa ainda está falando em cinza.
    private var english: Text {
        let done = Text(turn.text).foregroundStyle(.primary)
        guard let live = turn.live, !live.isEmpty else { return done }
        let sep = turn.text.isEmpty ? "" : " "
        return Text("\(done)\(Text(sep + live).foregroundStyle(.secondary))")
    }

    private var portuguese: String? {
        let parts = [turn.pt, turn.ptLive].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Uma cor por pessoa do outro lado (Você é laranja).
enum PersonColor {
    static let all: [Color] = [.cyan, .green, .pink, .yellow, .mint, .blue]
    static func of(_ i: Int) -> Color { all[i % all.count] }
}

// MARK: - Seletor de agente por grupos

/// Grupos do seletor: treino com a IA e calls de verdade, com cor própria.
enum AgentGroup: Int, CaseIterable, Identifiable {
    case treino, calls
    var id: Int { rawValue }

    static func of(_ m: Mode) -> AgentGroup {
        m == .treino ? .treino : .calls
    }
    var title: String { self == .treino ? "Treino com a IA" : "Calls de verdade" }
    var subtitle: String {
        self == .treino ? "A IA faz a outra pessoa, fala no seu fone e corrige seu inglês" : "Venda, reunião, bate-papo, gravar conteúdo"
    }
    var badge: String { self == .treino ? "TREINO" : "CALL" }
    var icon: String { self == .treino ? "figure.run" : "phone.fill" }
    var color: Color { self == .treino ? .purple : .blue }
}

enum AgentNames {
    static let prefixes = ["Treino: ", "Bate-papo: "]

    /// Nome sem o prefixo do tipo (o grupo já diz se é treino).
    static func short(_ a: Agent) -> String {
        for p in prefixes where a.nome.hasPrefix(p) {
            let rest = String(a.nome.dropFirst(p.count))
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return a.nome
    }
}

/// Etiqueta colorida do grupo (AO VIVO vermelho, TREINO roxo...).
struct GroupBadge: View {
    let group: AgentGroup
    var body: some View {
        Text(group.badge)
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(group.color))
    }
}

/// Botão do agente atual: etiqueta do grupo + nome. Abre a lista em grupos.
struct AgentPickerButton: View {
    @EnvironmentObject var store: AgentStore
    @StateObject private var state = PickerState()

    var body: some View {
        let a = store.selected
        let g = AgentGroup.of(a.tipo)
        Button { state.open.toggle() } label: {
            HStack(spacing: 6) {
                GroupBadge(group: g)
                Image(systemName: a.tipo.icon).foregroundStyle(g.color)
                Text(AgentNames.short(a))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(g.color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(g.color.opacity(0.45), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Escolher agente")
        .popover(isPresented: $state.open, arrowEdge: .bottom) {
            AgentPickerList { state.open = false }
                .environmentObject(store)
        }
    }
}

final class PickerState: ObservableObject {
    @Published var open = false
}

/// Lista em grupos: Treino com a IA e Calls de verdade.
struct AgentPickerList: View {
    @EnvironmentObject var store: AgentStore
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(AgentGroup.allCases) { g in
                    let items = store.agents.filter { AgentGroup.of($0.tipo) == g }
                    if !items.isEmpty { section(g, items) }
                }
            }
            .padding(14)
        }
        .frame(width: 340)
        .frame(maxHeight: 560)
    }

    private func section(_ g: AgentGroup, _ items: [Agent]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: g.icon).foregroundStyle(g.color)
                Text(g.title.uppercased())
                    .font(.caption.weight(.heavy))
                    .tracking(0.5)
                    .foregroundStyle(g.color)
                Spacer()
                Text("\(items.count)").font(.caption2).foregroundStyle(.secondary)
            }
            Text(g.subtitle).font(.caption2).foregroundStyle(.secondary)
                .padding(.bottom, 2)
            ForEach(items) { a in row(a, g) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(g.color.opacity(0.07)))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(g.color).frame(width: 3).padding(.vertical, 8)
        }
    }

    private func row(_ a: Agent, _ g: AgentGroup) -> some View {
        let isSel = a.id == store.selectedID
        return Button {
            store.selectedID = a.id
            close()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: a.tipo.icon)
                    .frame(width: 16)
                    .foregroundStyle(isSel ? .white : g.color)
                Text(AgentNames.short(a))
                    .font(.callout.weight(isSel ? .semibold : .regular))
                    .foregroundStyle(isSel ? .white : .primary)
                    .lineLimit(1)
                Spacer()
                if a.idioma == .portugues {
                    Text("PT").font(.caption2.weight(.bold))
                        .foregroundStyle(isSel ? .white.opacity(0.8) : .secondary)
                }
                if let n = a.qa?.filter({ !$0.resposta.isEmpty }).count, n > 0 {
                    Text("\(n) Q&A").font(.caption2)
                        .foregroundStyle(isSel ? .white.opacity(0.8) : .secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(isSel ? g.color : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension Mode {
    var icon: String {
        switch self {
        case .venda: "dollarsign.circle"
        case .reuniao: "person.2"
        case .treino: "figure.run"
        case .conteudo: "video"
        case .batepapo: "bubble.left.and.bubble.right"
        }
    }
}

// MARK: - Editor de agente

final class AgentDraft: ObservableObject {
    @Published var agent: Agent
    @Published var error: String?
    var addedDocs: [AgentDoc] = []
    init(_ a: Agent) { agent = a }
}

struct AgentEditor: View {
    @EnvironmentObject var store: AgentStore
    @StateObject private var draft: AgentDraft
    let isNew: Bool
    let onClose: () -> Void

    init(agent: Agent, isNew: Bool, onClose: @escaping () -> Void) {
        _draft = StateObject(wrappedValue: AgentDraft(agent))
        self.isNew = isNew
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? "Novo agente" : "Editar agente").font(.headline)
            ScrollView {
            VStack(alignment: .leading, spacing: 10) {

            TextField("Nome", text: $draft.agent.nome)
            HStack {
                Picker("Tipo", selection: $draft.agent.tipo) {
                    ForEach(Mode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Idioma", selection: $draft.agent.idioma) {
                    ForEach(CallLanguage.allCases) { Text($0.label).tag($0) }
                }
            }
            Text(tipoAjuda).font(.caption).foregroundStyle(.secondary)
            if draft.agent.tipo == .treino {
                Toggle("Treino técnico (a IA mostra telas de conta com problema escondido)", isOn: Binding(
                    get: { draft.agent.tecnico ?? false },
                    set: { draft.agent.tecnico = $0 ? true : nil }))
            }

            Text(draft.agent.tipo == .treino ? "Personagem e cenário do treino" : "Instruções do agente")
                .font(.caption.weight(.bold))
            TextEditor(text: $draft.agent.instrucoes)
                .font(.system(size: 13))
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))

            if draft.agent.tipo == .venda || draft.agent.tipo == .reuniao || draft.agent.tipo == .treino {
                Text("Sua oferta e o seu negócio").font(.caption.weight(.bold))
                Text("O que você vende, para quem, preço, garantia, prazo, o que está incluso. A IA só usa o que estiver escrito aqui ou nos documentos: nunca inventa preço nem promessa.")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { draft.agent.oferta ?? "" }, set: { draft.agent.oferta = $0 }))
                    .font(.system(size: 13))
                    .frame(minHeight: 90)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
            }

            Text("Lembretes fixos (cartão amarelo na tela, um por linha)")
                .font(.caption.weight(.bold))
            TextEditor(text: Binding(get: { draft.agent.cola ?? "" }, set: { draft.agent.cola = $0.isEmpty ? nil : $0 }))
                .font(.system(size: 13))
                .frame(minHeight: 60)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))

            HStack {
                Text("Documentos").font(.caption.weight(.bold))
                Spacer()
                Button("Adicionar…") { addDocuments() }
            }
            if draft.agent.documentos.isEmpty {
                Text("PDF, Word, TXT ou MD: roteiro, proposta, briefing, perfil do lead. Tudo entra no contexto do agente.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(draft.agent.documentos) { d in
                HStack {
                    Image(systemName: "doc.text")
                    Text(d.nome).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(d.caracteres / 1000) mil car.").font(.caption).foregroundStyle(.secondary)
                    Button { draft.agent.documentos.removeAll { $0.id == d.id } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                }
                .font(.callout)
            }
            if let e = draft.error { Text(e).font(.caption).foregroundStyle(.red) }

            Divider()
            HStack {
                Text("Perguntas e respostas prontas (Q&A)").font(.caption.weight(.bold))
                Spacer()
                Button("Adicionar") {
                    var list = draft.agent.qa ?? []
                    list.append(QA(pergunta: "", resposta: ""))
                    draft.agent.qa = list
                }
            }
            Text(draft.agent.tipo == .treino
                 ? "No treino, o lead usa estas perguntas como dúvidas. A resposta vira a sugestão para você."
                 : "Quando o lead perguntar algo parecido, a sugestão usa a sua resposta pronta. Escreva a resposta como você quer falar (curta).")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array((draft.agent.qa ?? []).enumerated()), id: \.element.id) { i, item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("Pergunta (ex.: Quanto custa?)", text: qaBinding(item.id, \.pergunta))
                        Button { draft.agent.qa?.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless)
                    }
                    TextField("Resposta pronta", text: qaBinding(item.id, \.resposta), axis: .vertical)
                        .lineLimit(1...4)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }
            }
            .padding(.trailing, 4)
            }

            HStack {
                if !isNew && store.agents.count > 1 {
                    Button("Excluir", role: .destructive) {
                        store.delete(draft.agent.id)
                        onClose()
                    }
                }
                if !isNew {
                    Button("Duplicar") {
                        var copy = draft.agent
                        copy.id = UUID().uuidString
                        copy.nome += " (cópia)"
                        store.upsert(copy)
                        onClose()
                    }
                }
                Spacer()
                Button("Cancelar") {
                    for d in draft.addedDocs { try? FileManager.default.removeItem(at: store.docURL(d)) }
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                Button("Salvar") {
                    store.upsert(draft.agent)
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.agent.nome.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .frame(width: 460, height: 680)
    }

    private var tipoAjuda: String {
        switch draft.agent.tipo {
        case .venda: "Call de venda ao vivo: ouve o lead e sugere o que falar."
        case .reuniao: "Reunião ao vivo com cliente: sugere como conduzir a pauta."
        case .treino: "A IA faz a outra pessoa com voz no seu fone. Você responde em voz alta e ela corrige seu inglês."
        case .batepapo: "Conversa em grupo, assunto livre (ótimo para clube de conversação)."
        case .conteudo: "Teleprompter para gravar vídeo. Não usa a IA."
        }
    }

    private func qaBinding(_ id: String, _ key: WritableKeyPath<QA, String>) -> Binding<String> {
        Binding(
            get: { draft.agent.qa?.first { $0.id == id }?[keyPath: key] ?? "" },
            set: { v in
                if let i = draft.agent.qa?.firstIndex(where: { $0.id == id }) { draft.agent.qa?[i][keyPath: key] = v }
            })
    }

    private func addDocuments() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .plainText, .rtf, .html, .commaSeparatedText, .text,
                                     UTType(filenameExtension: "md") ?? .text,
                                     UTType(filenameExtension: "docx") ?? .data,
                                     UTType(filenameExtension: "doc") ?? .data]
        guard panel.runModal() == .OK else { return }
        var errors: [String] = []
        for url in panel.urls {
            do {
                let doc = try store.importDocument(from: url)
                draft.agent.documentos.append(doc)
                draft.addedDocs.append(doc)
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        draft.error = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}

// MARK: - Teleprompter (tipo Conteúdo)

struct Teleprompter: View {
    @EnvironmentObject var model: CallModel
    @StateObject private var st = PrompterState()

    var body: some View {
        VStack(spacing: 0) {
            if st.playing {
                GeometryReader { geo in
                    TimelineView(.animation) { ctx in
                        let offset = st.baseOffset + ctx.date.timeIntervalSince(st.startDate) * st.speed
                        Text(model.script)
                            .font(.system(size: st.fontSize, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .frame(width: geo.size.width - 24)
                            .padding(.horizontal, 12)
                            .offset(y: geo.size.height * 0.35 - offset)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture { pause() }
            } else {
                TextEditor(text: $model.script)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .overlay(alignment: .topLeading) {
                        if model.script.isEmpty {
                            Text("Cole aqui o roteiro do vídeo.")
                                .foregroundStyle(.secondary)
                                .padding(14)
                                .allowsHitTesting(false)
                        }
                    }
            }
            HStack {
                Button(st.playing ? "Pausar" : "Rolar") { st.playing ? pause() : play() }
                    .keyboardShortcut(.space, modifiers: [.option])
                Button("Do início") { st.baseOffset = 0; st.startDate = Date() }
                Spacer()
                Image(systemName: "tortoise").font(.caption)
                Slider(value: $st.speed, in: 10...120).frame(width: 90)
                Image(systemName: "textformat.size").font(.caption)
                Slider(value: $st.fontSize, in: 18...56).frame(width: 70)
            }
            .controlSize(.small)
            .padding(10)
        }
    }

    private func play() {
        st.startDate = Date()
        st.playing = true
    }

    private func pause() {
        st.baseOffset += Date().timeIntervalSince(st.startDate) * st.speed
        st.playing = false
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

final class HeaderState: ObservableObject {
    @Published var showDetails = false
    @Published var showHistory = false
    @Published var editing: Agent?
    @Published var colaOpen = UserDefaults.standard.object(forKey: "colaOpen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(colaOpen, forKey: "colaOpen") }
    }
}

final class PrompterState: ObservableObject {
    @Published var playing = false
    @Published var startDate = Date()
    @Published var baseOffset: Double = 0
    @Published var speed: Double = 40
    @Published var fontSize: Double = 30
}

// MARK: - Histórico de conversas

struct HistoryView: View {
    @EnvironmentObject var model: CallModel
    let onClose: () -> Void

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Conversas").font(.headline)
                Spacer()
                Button {
                    model.newSession()
                    onClose()
                } label: { Label("Nova conversa", systemImage: "square.and.pencil") }
            }
            if model.history.isEmpty {
                Text("Nenhuma conversa salva ainda. Cada conversa é salva sozinha enquanto você fala.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.history) { s in
                            row(s)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Fechar") { onClose() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 440, height: 560)
    }

    private func row(_ s: Session) -> some View {
        let current = s.id == model.sessionID
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.titulo).font(.callout.weight(.semibold)).lineLimit(1)
                Text("\(Self.fmt.string(from: s.inicio)) · \(s.agenteNome) · \(s.falas.count) blocos")
                    .font(.caption).foregroundStyle(.secondary)
                if let first = s.falas.first(where: { $0.speaker == .cliente }) {
                    Text(first.original).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let r = s.resumo {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: r)) } label: { Image(systemName: "doc.text") }
                    .help("Abrir o resumo")
            }
            if current {
                Text("aberta").font(.caption).foregroundStyle(.green)
            } else {
                Button("Abrir") {
                    model.openSession(s)
                    onClose()
                }
            }
            Button { model.deleteSession(s.id) } label: { Image(systemName: "trash") }
                .help("Excluir esta conversa")
        }
        .buttonStyle(.borderless)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(current ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08)))
    }
}


// MARK: - De onde vem cada voz

struct AudioSourcesRow: View {
    @EnvironmentObject var model: CallModel
    @StateObject private var lists = SourceLists()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").frame(width: 14).foregroundStyle(.secondary)
                Text("Sua voz").font(.caption).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                Picker("", selection: $model.micUID) {
                    Text("Padrão do Mac (\(defaultMic))").tag("")
                    ForEach(inputs) { Text($0.name).tag($0.uid) }
                    if !model.micUID.isEmpty && !inputs.contains(where: { $0.uid == model.micUID }) {
                        Text("Escolhido antes (desconectado)").tag(model.micUID)
                    }
                }
                .labelsHidden()
                .disabled(model.running)
                LevelBar(level: model.micLevel, active: model.running)
            }
            .help(model.running ? "Usando agora: \(model.micInUse)" : "De onde vem a sua voz. Para trocar, pare a call.")

            if !model.isRoleplay {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill").frame(width: 14).foregroundStyle(.secondary)
                    Text("Outra pessoa").font(.caption).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                    Picker("", selection: $model.otherAppID) {
                        Text("Todo o som do Mac").tag("")
                        ForEach(apps) { Text("Só o \($0.name)").tag($0.bundleID) }
                        if !model.otherAppID.isEmpty && !apps.contains(where: { $0.bundleID == model.otherAppID }) {
                            Text("Só o \(model.otherAppID) (sem som agora)").tag(model.otherAppID)
                        }
                    }
                    .labelsHidden()
                    .disabled(model.running)
                    LevelBar(level: model.otherLevel, active: model.running)
                }
                .help(model.running ? "Ouvindo agora: \(model.otherInUse)" : "De onde vem a voz de quem está na call. Escolha o app da call (Chrome, Zoom...) para não pegar outros sons.")
            }
        }
        .font(.callout)
        .overlay(alignment: .topTrailing) {
            Button { refresh() } label: { Image(systemName: "arrow.clockwise").font(.caption2) }
                .buttonStyle(.borderless)
                .help("Atualizar a lista (fone ou app novo)")
                .disabled(model.running)
                .offset(x: 2, y: -14)
        }
        .onAppear { refresh() }
        .onChange(of: model.running) { refresh() }
    }

    private var inputs: [AudioDevices.Input] { lists.inputs }
    private var apps: [AudioDevices.App] { lists.apps }
    private var defaultMic: String { lists.defaultMic }

    private func refresh() {
        lists.inputs = AudioDevices.inputs()
        lists.apps = AudioDevices.apps()
        lists.defaultMic = AudioDevices.defaultInputName() ?? "nenhum"
    }
}

final class SourceLists: ObservableObject {
    @Published var inputs: [AudioDevices.Input] = []
    @Published var apps: [AudioDevices.App] = []
    @Published var defaultMic = ""
}

/// Barrinha de volume: mostra se a voz está chegando.
struct LevelBar: View {
    let level: Float
    let active: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.secondary.opacity(0.2))
            Capsule().fill(level > 0.75 ? Color.orange : Color.green)
                .frame(width: active ? max(CGFloat(level) * 44, 2) : 0)
                .animation(.linear(duration: 0.1), value: level)
        }
        .frame(width: 44, height: 6)
    }
}
