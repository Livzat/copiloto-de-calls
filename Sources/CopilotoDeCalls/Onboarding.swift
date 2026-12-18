import AVFoundation
import SwiftUI

/// Estado da tela da chave (sem @State: o compilador só de linha de comando não tem os macros do SwiftUI).
@MainActor
final class ChaveForm: ObservableObject {
    @Published var texto = ""
    @Published var testando = false
    @Published var erro: String?
    @Published var ok = false

    /// Testa a chave na Anthropic e, se funcionar, guarda no Chaveiro.
    func testarESalvar(_ ajustes: AjustesModel) async -> Bool {
        let k = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k.hasPrefix("sk-ant-") else {
            erro = "A chave da Anthropic começa com sk-ant-. Copie de novo do site."
            return false
        }
        testando = true
        erro = nil
        defer { testando = false }
        if let e = await ClaudeClient.testKey(k) {
            erro = e
            return false
        }
        guard KeyStore.save(k) else {
            erro = "Não consegui guardar a chave no Chaveiro do Mac. Tente de novo."
            return false
        }
        texto = ""
        ok = true
        ajustes.temChave = true
        return true
    }
}

@MainActor
final class OnboardingState: ObservableObject {
    @Published var passo = 0
    @Published var microfone = AVCaptureDevice.authorizationStatus(for: .audio)
}

enum Links {
    static let chaves = URL(string: "https://platform.claude.com/keys/api-keys")!
    static let creditos = URL(string: "https://platform.claude.com/spending/billing")!
}

// MARK: - Primeira abertura

struct OnboardingView: View {
    @ObservedObject var ajustes: AjustesModel
    @StateObject private var st = OnboardingState()
    @StateObject private var chave = ChaveForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                ForEach(0..<4) { i in
                    Capsule().fill(i <= st.passo ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(height: 4)
                }
            }
            Group {
                switch st.passo {
                case 0: boasVindas
                case 1: passoChave
                case 2: passoPerfil
                default: passoPermissoes
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(28)
        .frame(maxWidth: 620)
    }

    private func titulo(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.title2.weight(.bold))
            Text(sub).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func item(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 20).foregroundStyle(Color.accentColor)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    private var boasVindas: some View {
        VStack(alignment: .leading, spacing: 14) {
            titulo("Bem-vindo ao Copiloto de Calls",
                   "Ele ouve a sua call e mostra na tela o que falar, com a fala em inglês e o português embaixo. Também treina com você: a IA faz o lead ou o recrutador com voz no fone e corrige o seu inglês.")
            item("lock.shield", "A transcrição e a tradução rodam no próprio Mac. Só o texto da conversa vai para a Anthropic, com a SUA chave, para gerar a sugestão.")
            item("dollarsign.circle", "O app é grátis. Você paga só o uso da IA direto para a Anthropic, e o app mostra quanto cada conversa gastou.")
            item("headphones", "Use fone de ouvido. Sem fone, o microfone pega a voz da outra pessoa e mistura tudo.")
            item("desktopcomputer", "Precisa de Mac com macOS 26 ou mais novo.")
            Spacer()
            HStack {
                Spacer()
                Button("Começar") { st.passo = 1 }.keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
    }

    private var passoChave: some View {
        VStack(alignment: .leading, spacing: 14) {
            titulo("1. Sua chave da Anthropic",
                   "É ela que paga a IA. Fica guardada no Chaveiro do seu Mac e só é usada para falar com a Anthropic.")
            item("1.circle", "Crie uma conta em platform.claude.com e coloque crédito (o mínimo é US$ 5; uma call costuma custar centavos).")
            item("2.circle", "Na página de chaves (API keys), clique em Create key e copie a chave (começa com sk-ant-).")
            item("3.circle", "Cole aqui embaixo e clique em Testar e salvar.")
            HStack {
                Button("Abrir as chaves no site") { NSWorkspace.shared.open(Links.chaves) }
                Button("Colocar crédito") { NSWorkspace.shared.open(Links.creditos) }
            }
            .buttonStyle(.link)
            SecureField("sk-ant-...", text: $chave.texto)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { if await chave.testarESalvar(ajustes) { st.passo = 2 } } }
            if chave.testando {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Testando a chave...").font(.callout) }
            }
            if let e = chave.erro { Text(e).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if ajustes.temChave && !chave.ok {
                Label("Já tem uma chave salva neste Mac.", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.callout)
            }
            Spacer()
            HStack {
                Button("Voltar") { st.passo = 0 }
                Spacer()
                Button(ajustes.temChave ? "Continuar" : "Pular por agora") { st.passo = 2 }
                    .help("Sem chave, a transcrição e o teleprompter funcionam, mas não há sugestão nem resumo.")
                Button("Testar e salvar") {
                    Task { if await chave.testarESalvar(ajustes) { st.passo = 2 } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chave.testando || chave.texto.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var passoPerfil: some View {
        VStack(alignment: .leading, spacing: 12) {
            titulo("2. Sobre você",
                   "A IA usa isso para falar como você. Ela nunca inventa fato: o que não estiver aqui, nos agentes ou nos documentos, vem entre [colchetes] para você completar.")
            TextField("Seu nome", text: $ajustes.nome).textFieldStyle(.roundedBorder)
            Text("O que você faz (uma ou duas frases)").font(.caption.weight(.bold))
            TextEditor(text: $ajustes.sobre)
                .font(.system(size: 13))
                .frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
            Text("Ex.: Sou gestor de tráfego, atendo clínicas e e-commerce há 5 anos. Quero fechar clientes nos EUA.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: $ajustes.aprendendoIngles) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Estou aprendendo inglês")
                    Text("Fala em inglês sem contrações (I do not, it is), números por extenso com o algarismo do lado e palavras fáceis de pronunciar. Desligado, o inglês sai como o de um nativo.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            HStack {
                Button("Voltar") { st.passo = 1 }
                Spacer()
                Button("Continuar") { st.passo = 3 }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private var passoPermissoes: some View {
        VStack(alignment: .leading, spacing: 14) {
            titulo("3. Permissões do Mac",
                   "O Mac pergunta uma vez. Se você negar sem querer, dá para liberar depois em Ajustes do Sistema > Privacidade e Segurança.")
            HStack {
                item("mic.fill", "Microfone: para transcrever a sua voz.")
                Spacer()
                switch st.microfone {
                case .authorized:
                    Label("Liberado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .notDetermined:
                    Button("Liberar") {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .audio)
                            st.microfone = AVCaptureDevice.authorizationStatus(for: .audio)
                        }
                    }
                default:
                    Button("Abrir Ajustes do Sistema") { CallModel.openPrivacySettings("Privacy_Microphone") }
                }
            }
            item("speaker.wave.2.fill", "Som do computador: para ouvir a outra pessoa da call. O Mac pede na primeira vez que você aperta Iniciar (\"Gravação de áudio do sistema\").")
            item("arrow.down.circle", "Na primeira call o Mac baixa o idioma da transcrição e, para inglês, o pacote de tradução. Leva um ou dois minutos, uma vez só.")
            item("person.crop.rectangle.stack", "Já vem com agentes de exemplo: venda, reunião, treinos e bate-papo. Abra um com o lápis para colocar a sua oferta.")
            Spacer()
            HStack {
                Button("Voltar") { st.passo = 2 }
                Spacer()
                Button("Abrir o Copiloto") { ajustes.onboardingFeito = true }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
    }
}

// MARK: - Ajustes (⌘,)

struct AjustesView: View {
    @ObservedObject var ajustes: AjustesModel
    @StateObject private var chave = ChaveForm()
    @ObservedObject private var gasto = CostMeter.shared
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ajustes").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    secao("Chave da Anthropic") {
                        if ajustes.temChave {
                            Label("Chave salva no Chaveiro do Mac.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        } else {
                            Label("Sem chave: as sugestões e o resumo não funcionam.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        HStack {
                            SecureField(ajustes.temChave ? "Trocar a chave: cole a nova (sk-ant-...)" : "Cole a chave (sk-ant-...)", text: $chave.texto)
                            Button("Testar e salvar") { Task { _ = await chave.testarESalvar(ajustes) } }
                                .disabled(chave.testando || chave.texto.isEmpty)
                        }
                        if chave.testando { Text("Testando...").font(.caption) }
                        if chave.ok { Text("Chave nova salva.").font(.caption).foregroundStyle(.green) }
                        if let e = chave.erro { Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                        HStack {
                            Button("Pegar uma chave") { NSWorkspace.shared.open(Links.chaves) }
                            Button("Colocar crédito") { NSWorkspace.shared.open(Links.creditos) }
                            Spacer()
                            if ajustes.temChave {
                                Button("Apagar a chave deste Mac", role: .destructive) {
                                    KeyStore.delete()
                                    ajustes.temChave = KeyStore.read() != nil
                                }
                            }
                        }
                        .buttonStyle(.link)
                    }

                    secao("Sobre você") {
                        TextField("Seu nome", text: $ajustes.nome)
                        TextEditor(text: $ajustes.sobre)
                            .font(.system(size: 13))
                            .frame(height: 60)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
                        Text("O que você faz. A IA usa para falar como você.").font(.caption).foregroundStyle(.secondary)
                    }

                    secao("Como a IA escreve") {
                        Toggle("Estou aprendendo inglês", isOn: $ajustes.aprendendoIngles)
                        Text("Ligado: sem contrações, números por extenso e palavras fáceis de pronunciar. Desligado: inglês de nativo.")
                            .font(.caption).foregroundStyle(.secondary)
                        Toggle("Modo econômico", isOn: $ajustes.economico)
                        Text("Ligado: a sugestão só começa a ser escrita quando a pessoa termina de falar. Gasta menos, mas aparece cerca de 1 segundo depois. Desligado: o app adianta a sugestão a cada frase (mais rápido, gasta mais).")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }

                    secao("Gasto") {
                        Text("Nesta conversa: \(CostMeter.texto(gasto.conversa)) · Hoje, neste app: \(CostMeter.texto(gasto.hoje))")
                        Text("Estimativa pelo preço público da Anthropic. O valor exato fica em platform.claude.com, em Usage.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    secao("Pastas") {
                        HStack {
                            Button("Abrir os resumos") { abrir(Config().callsFolder) }
                            Button("Abrir agentes e conversas") { abrir(Config.dataFolder) }
                        }
                        Button("Ver a apresentação de novo") {
                            ajustes.onboardingFeito = false
                            onClose()
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(.trailing, 6)
            }
            HStack {
                Spacer()
                Button("Fechar") { onClose() }.keyboardShortcut(.cancelAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .frame(width: 520, height: 640)
        .onAppear { ajustes.temChave = KeyStore.read() != nil }
    }

    private func secao<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(.secondary)
            c()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
    }

    private func abrir(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
