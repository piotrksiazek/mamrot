import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var overlayController: OverlayWindowController?
    private var cancellables: Set<AnyCancellable> = []

    let appState = AppState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Normalna aplikacja okienkowa: widoczna w Docku i w Command + Tab,
        // a jednocześnie z ikonką na górnym pasku do szybkiego przełączania trybów.
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        setupMenuBar()

        overlayController = OverlayWindowController(appState: appState)
        appState.onOverlayPhaseChange = { [weak self] phase in
            self?.overlayController?.update(for: phase)
            self?.updateStatusIcon(for: phase)
        }

        // Odświeżaj menu po zmianie trybów lub statusu silnika
        appState.$config
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)
        appState.$engineStatusText
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)
        appState.$hotkeyActive
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)
        appState.$availableMicrophones
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        appState.bootstrap()

        // Otwórz główne okno przy uruchomieniu, aby od razu widzieć status i ustawienia
        openMainWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Po zamknięciu głównego okna Mamrot nadal działa w tle na skrót ⌥ + Spacja
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Mamrot")
        appMenu.addItem(withTitle: "Otwórz okno Mamrota", action: #selector(openMainWindow), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Ukryj Mamrot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Zakończ Mamrot", action: #selector(quitAction), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edycja")
        editMenu.addItem(withTitle: "Cofnij", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Ponów", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Wytnij", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Kopiuj", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Wklej", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Zaznacz wszystko", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Okno")
        windowMenu.addItem(withTitle: "Zamknij okno", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimalizuj", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Mamrot")
            button.image?.isTemplate = true
        }
        self.statusItem = item
        rebuildMenu()
    }

    private func updateStatusIcon(for phase: DictationPhase) {
        guard let button = statusItem?.button else { return }
        switch phase {
        case .recording:
            button.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "Nagrywanie")
            button.contentTintColor = .systemRed
        case .processing:
            button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Przetwarzanie")
            button.contentTintColor = .systemIndigo
        default:
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Mamrot")
            button.image?.isTemplate = true
            button.contentTintColor = nil
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let statusLine = NSMenuItem(
            title: "Silnik: \(appState.engineStatusText)",
            action: nil,
            keyEquivalent: ""
        )
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        let shortcutLine = NSMenuItem(
            title: appState.hotkeyActive ? "Skrót aktywny: ⌥ + Spacja" : "Skrót ⌥ + Spacja wymaga Ułatwień dostępu",
            action: nil,
            keyEquivalent: ""
        )
        shortcutLine.isEnabled = false
        menu.addItem(shortcutLine)

        menu.addItem(NSMenuItem.separator())

        let toggleDictation = NSMenuItem(
            title: appState.phase == .recording ? "Zatrzymaj dyktowanie" : "Rozpocznij dyktowanie",
            action: #selector(toggleRecordingAction),
            keyEquivalent: ""
        )
        toggleDictation.target = self
        menu.addItem(toggleDictation)

        menu.addItem(NSMenuItem.separator())

        let modesHeader = NSMenuItem(title: "Tryb dyktowania", action: nil, keyEquivalent: "")
        modesHeader.isEnabled = false
        menu.addItem(modesHeader)

        for mode in appState.config.modes {
            let item = NSMenuItem(title: mode.name, action: #selector(selectModeAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.id
            item.state = (mode.id == appState.config.activeModeId) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let micMenuItem = NSMenuItem(title: "Mikrofon (\(appState.resolvedMicrophoneName))", action: nil, keyEquivalent: "")
        let micSubmenu = NSMenu(title: "Mikrofon")

        let autoItem = NSMenuItem(title: "Automatyczny (omija Bluetooth)", action: #selector(selectMicrophoneAction(_:)), keyEquivalent: "")
        autoItem.target = self
        autoItem.representedObject = MicrophonePreference.autoNoBluetooth
        autoItem.state = (appState.config.selectedMicrophoneUID == MicrophonePreference.autoNoBluetooth) ? .on : .off
        micSubmenu.addItem(autoItem)

        let sysItem = NSMenuItem(title: "Domyślny systemowy", action: #selector(selectMicrophoneAction(_:)), keyEquivalent: "")
        sysItem.target = self
        sysItem.representedObject = MicrophonePreference.systemDefault
        sysItem.state = (appState.config.selectedMicrophoneUID == MicrophonePreference.systemDefault) ? .on : .off
        micSubmenu.addItem(sysItem)

        micSubmenu.addItem(NSMenuItem.separator())

        for mic in appState.availableMicrophones {
            let suffix = mic.isBluetooth ? " (Bluetooth)" : (mic.isBuiltIn ? " (Wbudowany)" : "")
            let item = NSMenuItem(title: "\(mic.name)\(suffix)", action: #selector(selectMicrophoneAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mic.uid
            item.state = (appState.config.selectedMicrophoneUID == mic.uid) ? .on : .off
            micSubmenu.addItem(item)
        }

        micMenuItem.submenu = micSubmenu
        menu.addItem(micMenuItem)

        menu.addItem(NSMenuItem.separator())

        let openItem = NSMenuItem(title: "Otwórz okno Mamrota...", action: #selector(openMainWindow), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(title: "Zakończ Mamrot", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func toggleRecordingAction() {
        if appState.phase == .recording {
            appState.stopRecording()
        } else {
            appState.startRecording()
        }
    }

    @objc private func selectModeAction(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            appState.setActiveMode(id)
        }
    }

    @objc private func selectMicrophoneAction(_ sender: NSMenuItem) {
        if let uid = sender.representedObject as? String {
            appState.setSelectedMicrophone(uid)
        }
    }

    @objc func openMainWindow() {
        if let win = mainWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainWindowView(appState: appState)
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Mamrot"
        window.setContentSize(NSSize(width: 920, height: 640))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.center()
        window.isReleasedWhenClosed = false
        self.mainWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

@main
struct MamrotLauncher {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
