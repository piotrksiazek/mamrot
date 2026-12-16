import SwiftUI

enum MamrotSection: String, CaseIterable, Identifiable {
    case start = "Start"
    case modes = "Tryby i prompty"
    case models = "Modele"
    case history = "Historia i testy"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .start: return "waveform"
        case .modes: return "slider.horizontal.3"
        case .models: return "cpu"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var appState: AppState
    @State private var selectedSection: MamrotSection? = .start

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 250)
        } detail: {
            ZStack {
                ambientBackground
                    .ignoresSafeArea()

                Group {
                    switch selectedSection ?? .start {
                    case .start:
                        DashboardView(
                            appState: appState,
                            navigateTo: { selectedSection = $0 }
                        )
                    case .modes:
                        ModesView(appState: appState)
                    case .models:
                        ModelsView(appState: appState)
                    case .history:
                        LabHistoryView(appState: appState)
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 860, minHeight: 600)
    }

    private var sidebar: some View {
        List(MamrotSection.allCases, selection: $selectedSection) { section in
            HStack(spacing: 8) {
                Label(section.rawValue, systemImage: section.icon)
                Spacer()
                if section == .history && !appState.history.isEmpty {
                    Text("\(appState.history.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
            }
            .tag(section)
            .padding(.vertical, 2)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.34, green: 0.33, blue: 0.92), Color(red: 0.18, green: 0.18, blue: 0.44)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 32, height: 32)
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Mamrot")
                        .font(.headline)
                    Text("Lokalne dyktowanie")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .safeAreaInset(edge: .bottom, spacing: 8) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(appState.isLoadingModel ? "Ładowanie modelu..." : (appState.engineConnected ? "Silnik gotowy" : "Silnik rozłączony"))
                            .font(.caption.weight(.semibold))
                        Text(appState.effectiveSecondarySTTModel != nil ? "Podwójne ucho aktywne" : appState.friendlyModelName(for: appState.effectiveSTTModel))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button(action: {
                    if appState.phase == .recording {
                        appState.stopRecording()
                    } else {
                        appState.startRecording()
                    }
                }) {
                    Label(
                        appState.phase == .recording ? "Zatrzymaj" : "Dyktuj teraz",
                        systemImage: appState.phase == .recording ? "stop.circle.fill" : "mic.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .liquidGlassButton(prominent: true)
                .tint(appState.phase == .recording ? .red : .accentColor)
                .controlSize(.regular)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private var statusDotColor: Color {
        if !appState.engineConnected { return .red }
        return appState.isLoadingModel ? .orange : .green
    }

    private var ambientBackground: some View {
        LinearGradient(
            colors: [
                Color.accentColor.opacity(0.05),
                Color(nsColor: .windowBackgroundColor),
                Color.indigo.opacity(0.04)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct DashboardView: View {
    @ObservedObject var appState: AppState
    let navigateTo: (MamrotSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Górny panel Hero ze szklanymi kontrolkami
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.34, green: 0.33, blue: 0.92), Color(red: 0.16, green: 0.16, blue: 0.38)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 56, height: 56)
                        Image(systemName: "waveform")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: Color.accentColor.opacity(0.25), radius: 10, x: 0, y: 4)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mamrot")
                            .font(.largeTitle.weight(.bold))
                        Text("Dyktuj lokalnie skrótem ⌥ + Spacja, bez wysyłania głosu do chmury.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    AdaptiveGlassContainer(spacing: 8) {
                        Button(action: {
                            if appState.phase == .recording {
                                appState.stopRecording()
                            } else {
                                appState.startRecording()
                            }
                        }) {
                            Label(
                                appState.phase == .recording ? "Zatrzymaj" : "Testuj nagrywanie",
                                systemImage: appState.phase == .recording ? "stop.circle.fill" : "mic.fill"
                            )
                            .padding(.horizontal, 4)
                        }
                        .liquidGlassButton(prominent: true)
                        .tint(appState.phase == .recording ? .red : .accentColor)
                        .controlSize(.large)
                    }
                }
                .padding(.bottom, 4)

                // Pasek szybkiego wyboru aktywnego trybu (natywny Liquid Glass!)
                LiquidContentCard(
                    title: "Aktywny tryb i modele",
                    subtitle: "Kliknij tryb poniżej albo zmień go w locie na pływającym okienku podczas dyktowania."
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        AdaptiveGlassContainer(spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(appState.config.modes) { mode in
                                        let isSelected = mode.id == appState.config.activeModeId
                                        Button(action: { appState.setActiveMode(mode.id) }) {
                                            Label(mode.name, systemImage: mode.icon)
                                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .liquidGlass(
                                                    in: Capsule(),
                                                    tint: isSelected ? Color.accentColor.opacity(0.28) : nil,
                                                    interactive: true
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        Divider()

                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(appState.effectiveSecondarySTTModel != nil ? "Modele mowy (Podwójne ucho)" : "Model mowy")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(appState.activeSTTSummary)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }

                            Divider().frame(height: 28)

                            VStack(alignment: .leading, spacing: 3) {
                                Text("Model językowy")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(appState.friendlyModelName(for: appState.effectiveLLMModel))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }

                            Spacer()

                            AdaptiveGlassContainer(spacing: 8) {
                                HStack(spacing: 8) {
                                    Button("Prompty") { navigateTo(.modes) }
                                        .liquidGlassButton()
                                        .controlSize(.small)
                                    Button("Zmień modele") { navigateTo(.models) }
                                        .liquidGlassButton()
                                        .controlSize(.small)
                                }
                            }
                        }

                        Divider()

                        Toggle(
                            "Podwójne ucho: używaj jednocześnie dwóch modeli mowy (Parakeet + Whisper) dla maksymalnej trafności",
                            isOn: Binding(
                                get: { appState.config.dualEarEnabled },
                                set: { appState.setDualEarEnabled($0) }
                            )
                        )
                        .font(.subheadline)
                    }
                }

                // Skrót klawiszowy
                LiquidContentCard(title: "Jak działa skrót ⌥ + Spacja") {
                    HStack(spacing: 12) {
                        ShortcutTile(
                            badge: "Kliknięcie",
                            keys: ["⌥", "Space"],
                            description: "Włącza nagrywanie. Kolejne kliknięcie kończy i wkleja tekst."
                        )
                        ShortcutTile(
                            badge: "Przytrzymanie",
                            keys: ["⌥", "Space"],
                            description: "Nagrywa dopóki trzymasz klawisze. Puszczenie kończy i wkleja."
                        )
                        ShortcutTile(
                            badge: "Anulowanie",
                            keys: ["esc"],
                            description: "Natychmiast przerywa nagrywanie i chowa okienko."
                        )
                    }
                }

                // Uprawnienia macOS
                LiquidContentCard(
                    title: "Uprawnienia macOS",
                    subtitle: "Wymagane jednorazowo do działania globalnego skrótu i wklejania."
                ) {
                    VStack(spacing: 12) {
                        PermissionRow(
                            title: "Mikrofon",
                            subtitle: "Do lokalnego nagrywania głosu.",
                            granted: appState.hasMicPermission,
                            actionTitle: "Nadaj dostęp",
                            action: {
                                appState.requestMicPermission()
                                if !appState.hasMicPermission {
                                    PasteService.openMicrophoneSettings()
                                }
                            }
                        )
                        Divider()
                        PermissionRow(
                            title: "Ułatwienia dostępu (Accessibility)",
                            subtitle: "Do skrótu ⌥ + Spacja oraz wklejania tekstu w miejsce kursora.",
                            granted: appState.hasAccessibilityPermission,
                            actionTitle: "Otwórz Ustawienia",
                            action: { appState.requestAccessibilityPermission() }
                        )
                    }
                }

                // Mikrofon
                LiquidContentCard(
                    title: "Mikrofon",
                    subtitle: "Domyślnie Mamrot omija mikrofony Bluetooth, żeby nie przerywać dźwięku w słuchawkach i zachować lepszą jakość głosu."
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Picker("Wejście audio:", selection: Binding(
                                get: { appState.config.selectedMicrophoneUID },
                                set: { appState.setSelectedMicrophone($0) }
                            )) {
                                Text("Automatyczny (omija Bluetooth)").tag(MicrophonePreference.autoNoBluetooth)
                                Text("Domyślny systemowy").tag(MicrophonePreference.systemDefault)
                                Divider()
                                ForEach(appState.availableMicrophones) { mic in
                                    Text(micLabel(mic)).tag(mic.uid)
                                }
                            }
                            .frame(maxWidth: 420)

                            Button(action: { appState.refreshMicrophones() }) {
                                Image(systemName: "arrow.clockwise")
                            }
                            .liquidGlassButton()
                            .controlSize(.small)
                            .help("Odśwież listę podłączonych mikrofonów")

                            Spacer()
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "mic.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Aktywny teraz: \(appState.resolvedMicrophoneName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Zachowanie
                LiquidContentCard(title: "Zachowanie po zakończeniu dyktowania") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(
                            "Wklejaj tylko gdy kursor stoi w polu tekstowym (w przeciwnym razie tylko kopiuj do schowka)",
                            isOn: Binding(
                                get: { appState.config.smartCursorDetection },
                                set: { val in
                                    appState.config.smartCursorDetection = val
                                    appState.saveConfig()
                                }
                            )
                        )
                        Toggle(
                            "Delikatny dźwięk przy starcie i zakończeniu nagrywania",
                            isOn: Binding(
                                get: { appState.config.playSounds },
                                set: { val in
                                    appState.config.playSounds = val
                                    appState.saveConfig()
                                }
                            )
                        )
                    }
                }
            }
            .padding(24)
        }
        .onAppear {
            appState.refreshMicrophones()
        }
    }

    private func micLabel(_ mic: AudioInputDevice) -> String {
        if mic.isBuiltIn { return "\(mic.name) (Wbudowany)" }
        if mic.isBluetooth { return "\(mic.name) (Bluetooth - może przyciszać dźwięk)" }
        return mic.name
    }
}

private struct ShortcutTile: View {
    let badge: String
    let keys: [String]
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 3) {
                    ForEach(keys, id: \.self) { k in
                        KeyCap(label: k)
                    }
                }
            }
            Text(description)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PermissionRow: View {
    let title: String
    let subtitle: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                StatusPill(text: "Aktywne", color: .green)
            } else {
                Button(actionTitle, action: action)
                    .liquidGlassButton()
                    .controlSize(.small)
            }
        }
    }
}
