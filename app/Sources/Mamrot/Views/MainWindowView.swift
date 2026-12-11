import SwiftUI

struct MainWindowView: View {
    @ObservedObject var appState: AppState
    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(appState: appState, switchTab: { selectedTab = $0 })
                .tabItem {
                    Label("Start", systemImage: "waveform")
                }
                .tag(0)

            ModesView(appState: appState)
                .tabItem {
                    Label("Tryby i prompty", systemImage: "slider.horizontal.3")
                }
                .tag(1)

            ModelsView(appState: appState)
                .tabItem {
                    Label("Modele", systemImage: "cpu")
                }
                .tag(2)

            LabHistoryView(appState: appState)
                .tabItem {
                    Label("Historia i testy", systemImage: "clock.arrow.circlepath")
                }
                .tag(3)
        }
        .frame(minWidth: 780, minHeight: 560)
    }
}

private struct DashboardView: View {
    @ObservedObject var appState: AppState
    let switchTab: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Nagłówek
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .frame(width: 52, height: 52)
                        Image(systemName: "waveform")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(.white)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mamrot")
                            .font(.title.weight(.bold))
                        Text("Lokalne dyktowanie i poprawianie tekstu na Twoim Macu")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button(action: {
                        if appState.phase == .recording {
                            appState.stopRecording()
                        } else {
                            appState.startRecording()
                        }
                    }) {
                        Label(
                            appState.phase == .recording ? "Zatrzymaj nagrywanie" : "Testuj nagrywanie",
                            systemImage: appState.phase == .recording ? "stop.circle.fill" : "mic.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                // Uprawnienia macOS
                GroupBox("1. Uprawnienia macOS (jednorazowo)") {
                    VStack(spacing: 10) {
                        PermissionRow(
                            title: "Mikrofon",
                            subtitle: "Potrzebny do nagrywania głosu.",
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
                            subtitle: "Potrzebne do globalnego skrótu ⌥ + Spacja i wklejania tekstu w miejsce kursora.",
                            granted: appState.hasAccessibilityPermission,
                            actionTitle: "Otwórz Ustawienia",
                            action: { appState.requestAccessibilityPermission() }
                        )
                    }
                    .padding(6)
                }

                // Skrót i aktualny zestaw
                GroupBox("2. Jak dyktować (⌥ + Spacja)") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Krótkie kliknięcie ⌥ + Spacja")
                                    .font(.subheadline.weight(.semibold))
                                Text("Włącza nagrywanie; kolejne kliknięcie zatrzymuje i wkleja tekst.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Divider().frame(height: 34)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Przytrzymanie ⌥ + Spacja")
                                    .font(.subheadline.weight(.semibold))
                                Text("Nagrywa dopóki trzymasz klawisze; puszczenie kończy i wkleja.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Divider().frame(height: 34)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Esc podczas dyktowania")
                                    .font(.subheadline.weight(.semibold))
                                Text("Natychmiast anuluje nagrywanie i chowa okienko.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(6)
                }

                // Aktywny zestaw i szybkie przełączanie
                GroupBox("3. Aktywny tryb i lokalne modele") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Aktywny tryb:")
                                .frame(width: 130, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { appState.config.activeModeId },
                                set: { appState.setActiveMode($0) }
                            )) {
                                ForEach(appState.config.modes) { mode in
                                    Text(mode.name).tag(mode.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 220)

                            Button("Edytuj prompty") {
                                switchTab(1)
                            }
                            .controlSize(.small)
                        }

                        HStack {
                            Text("Model mowy:")
                                .frame(width: 130, alignment: .leading)
                            Text(appState.friendlyModelName(for: appState.effectiveSTTModel))
                                .fontWeight(.medium)
                            Spacer()
                            Button("Zmień modele") {
                                switchTab(2)
                            }
                            .controlSize(.small)
                        }

                        HStack {
                            Text("Model językowy:")
                                .frame(width: 130, alignment: .leading)
                            Text(appState.friendlyModelName(for: appState.effectiveLLMModel))
                                .fontWeight(.medium)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(appState.engineConnected ? (appState.isLoadingModel ? .orange : .green) : .red)
                                    .frame(width: 8, height: 8)
                                Text(appState.engineStatusText)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(6)
                }

                // Ustawienia zachowania
                GroupBox("4. Zachowanie po zakończeniu dyktowania") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(
                            "Wklejaj tylko wtedy, gdy kursor stoi w polu tekstowym (w przeciwnym razie tylko kopiuj do schowka)",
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
                    .padding(6)
                }
            }
            .padding(22)
        }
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
                .foregroundColor(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if granted {
                Text("Aktywne")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green)
            } else {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
    }
}
