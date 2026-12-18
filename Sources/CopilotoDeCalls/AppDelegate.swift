import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Janela flutuante: fica por cima de tudo, em todas as mesas, sem roubar o foco da call.
final class CopilotPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        setFrameAutosaveName("CopilotoDeCallsJanela")
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AgentStore()
    lazy var model = CallModel(store: store)
    var panel: CopilotPanel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = CopilotPanel(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720))
        panel.title = "Copiloto de Calls"
        panel.contentView = NSHostingView(rootView: ContentView().environmentObject(model).environmentObject(store))
        if panel.frame.origin == .zero { panel.center() }
        model.panel = panel
        model.applyWindowSettings()

        NSApp.mainMenu = buildMainMenu()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)

        HotKeys.install()
        // ⌥⌘S sugerir · ⌥⌘H mostrar/esconder · ⌥⌘R iniciar/parar
        HotKeys.register(id: 1, keyCode: UInt32(kVK_ANSI_S)) { [weak self] in self?.model.suggest() }
        HotKeys.register(id: 2, keyCode: UInt32(kVK_ANSI_H)) { [weak self] in self?.togglePanel() }
        HotKeys.register(id: 3, keyCode: UInt32(kVK_ANSI_R)) { [weak self] in self?.model.toggle() }
        // ⌥⌘N treino: próxima pergunta
        HotKeys.register(id: 7, keyCode: UInt32(kVK_ANSI_N)) { [weak self] in self?.model.nextQuestion() }
        // ⌥⌘1…4 quem está falando (mais de uma pessoa do outro lado) · ⌥⌘0 não sei
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4]
        for (i, k) in keys.enumerated() {
            HotKeys.register(id: UInt32(10 + i), keyCode: UInt32(k)) { [weak self] in self?.model.markSpeaker(i) }
        }
        HotKeys.register(id: 14, keyCode: UInt32(kVK_ANSI_0)) { [weak self] in self?.model.markSpeaker(nil) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveSession()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicou no ícone do Dock: mostra a janela.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !panel.isVisible { showPanel() }
    }

    /// Menu do botão direito no ícone do Dock.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        m.addItem(item("Iniciar ou parar", #selector(toggleRunAction)))
        m.addItem(item("Sugerir resposta", #selector(suggestAction)))
        m.addItem(item("Abrir pasta dos resumos", #selector(openCallsAction)))
        return m
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        return i
    }

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Copiloto de Calls")
        appMenu.addItem(withTitle: "Sobre o Copiloto de Calls", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("Ajustes…", #selector(ajustesAction), ","))
        appMenu.addItem(item("Permissões do Mac…", #selector(openPrivacyAction)))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar o Copiloto de Calls", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Sair do Copiloto de Calls", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Editar: sem ele, copiar e colar não funcionam nos campos de texto.
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Editar")
        edit.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Refazer", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let callItem = NSMenuItem()
        let call = NSMenu(title: "Call")
        call.addItem(item("Nova conversa", #selector(newSessionAction), "n"))
        call.addItem(.separator())
        call.addItem(item("Iniciar ou parar  (⌥⌘R)", #selector(toggleRunAction)))
        call.addItem(item("Sugerir resposta  (⌥⌘S)", #selector(suggestAction)))
        call.addItem(item("Treino: próxima pergunta  (⌥⌘N)", #selector(nextQuestionAction)))
        call.addItem(item("Quem fala: pessoa 1 a 4  (⌥⌘1 a ⌥⌘4, ⌥⌘0 não sei)", #selector(noopAction)))
        call.addItem(item("Encerrar e resumir", #selector(summarizeAction)))
        call.addItem(.separator())
        call.addItem(item("Mostrar ou esconder a janela  (⌥⌘H)", #selector(togglePanelAction)))
        call.addItem(.separator())
        call.addItem(item("Abrir pasta dos resumos", #selector(openCallsAction)))
        callItem.submenu = call
        main.addItem(callItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "Janela")
        win.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.windowsMenu = win
        return main
    }

    func showPanel() {
        panel.makeKeyAndOrderFront(nil)
    }

    func togglePanel() {
        if panel.isVisible { panel.orderOut(nil) } else { showPanel() }
    }

    @objc private func togglePanelAction() { togglePanel() }
    @objc private func newSessionAction() { model.newSession() }
    @objc private func toggleRunAction() { model.toggle() }
    @objc private func suggestAction() { model.suggest() }
    @objc private func nextQuestionAction() { model.nextQuestion() }
    @objc private func summarizeAction() { model.summarize() }
    @objc private func noopAction() { model.status = model.isGroup ? "⌥⌘1 a ⌥⌘4 marcam quem fala; ⌥⌘0 = não sei" : "Coloque 2+ nomes em \"Do outro lado\" (ajustes da call)" }
    @objc private func openPrivacyAction() { CallModel.openPrivacySettings("Privacy_Microphone") }
    @objc private func ajustesAction() {
        showPanel()
        model.showAjustes = true
    }

    @objc private func openCallsAction() {
        let url = Config.load().callsFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

/// Atalhos globais (funcionam com a janela da call em foco), sem pedir permissão de Acessibilidade.
enum HotKeys {
    nonisolated(unsafe) static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) static var refs: [EventHotKeyRef?] = []

    static func install() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    static func register(id: UInt32, keyCode: UInt32, action: @escaping () -> Void) {
        handlers[id] = action
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x4350_4C54), id: id) // "CPLT"
        RegisterEventHotKey(keyCode, UInt32(optionKey | cmdKey), hkID, GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }
}
