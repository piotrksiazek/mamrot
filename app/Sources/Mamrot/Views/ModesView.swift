import SwiftUI

struct ModesView: View {
    @ObservedObject var appState: AppState
    @State private var selectedModeId: String = "default"

    var selectedMode: DictationMode? {
        appState.config.modes.first(where: { $0.id == selectedModeId })
            ?? appState.config.modes.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Nagłówek + pasek szklanych pigułek wyboru trybu
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tryby i prompty")
                            .font(.title.weight(.bold))
                        Text("Podglądaj i zmieniaj instrukcje gotowych trybów albo twórz własne.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action: createNewMode) {
                        Label("Nowy tryb", systemImage: "plus")
                    }
                    .liquidGlassButton(prominent: true)
                    .controlSize(.regular)
                }

                // Poziomy przełącznik trybów w Liquid Glass
                AdaptiveGlassContainer(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(appState.config.modes) { mode in
                                let isViewing = mode.id == selectedMode?.id
                                let isActive = mode.id == appState.config.activeModeId
                                Button(action: { selectedModeId = mode.id }) {
                                    HStack(spacing: 6) {
                                        Image(systemName: mode.icon)
                                        Text(mode.name)
                                            .fontWeight(isViewing ? .semibold : .medium)
                                        if isActive {
                                            Circle()
                                                .fill(Color.green)
                                                .frame(width: 6, height: 6)
                                        }
                                    }
                                    .font(.subheadline)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlass(
                                        in: Capsule(),
                                        tint: isViewing ? Color.accentColor.opacity(0.24) : nil,
                                        interactive: true
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let mode = selectedMode {
                    ModeEditorCard(
                        mode: mode,
                        appState: appState,
                        onSelectNew: { newId in selectedModeId = newId }
                    )
                }

                // Wspólny słownik nazw własnych
                LiquidContentCard(
                    title: "Słownik własnych nazw i pojęć",
                    subtitle: "Wpisz po przecinku nazwy stron, aplikacji lub terminy - model będzie zachowywał ich dokładną pisownię."
                ) {
                    TextEditor(text: Binding(
                        get: { appState.config.vocabularyText },
                        set: { newVal in
                            appState.config.vocabularyText = newVal
                            appState.saveConfig()
                        }
                    ))
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(height: 68)
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                }
            }
            .padding(24)
        }
        .onAppear {
            selectedModeId = appState.config.activeModeId
        }
    }

    private func createNewMode() {
        let created = appState.addCustomMode(
            name: "Własny tryb",
            prompt: """
            Jesteś redaktorem tekstu po polsku. Popraw poniższą dyktowaną wypowiedź zgodnie z moimi zasadami:
            - popraw interpunkcję i usuń zająknięcia,
            - zachowaj naturalny styl i wszystkie fakty.
            """
        )
        selectedModeId = created.id
    }
}

private struct ModeEditorCard: View {
    let mode: DictationMode
    @ObservedObject var appState: AppState
    let onSelectNew: (String) -> Void

    var body: some View {
        LiquidContentCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    if mode.isBuiltIn {
                        Label(mode.name, systemImage: mode.icon)
                            .font(.title3.weight(.semibold))
                        StatusPill(text: "Gotowy tryb", color: .secondary)
                    } else {
                        TextField("Nazwa trybu", text: Binding(
                            get: { mode.name },
                            set: { newVal in
                                var copy = mode
                                copy.name = newVal
                                appState.updateMode(copy)
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: 260)
                    }

                    Spacer()

                    AdaptiveGlassContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if appState.config.activeModeId != mode.id {
                                Button("Ustaw jako aktywny") {
                                    appState.setActiveMode(mode.id)
                                }
                                .liquidGlassButton(prominent: true)
                                .controlSize(.small)
                            } else {
                                StatusPill(text: "Aktywny tryb", color: .green)
                            }

                            Button("Duplikuj") {
                                let dup = appState.duplicateMode(mode)
                                onSelectNew(dup.id)
                            }
                            .liquidGlassButton()
                            .controlSize(.small)

                            if !mode.isBuiltIn {
                                Button(role: .destructive) {
                                    appState.deleteMode(mode.id)
                                    onSelectNew(appState.config.activeModeId)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .liquidGlassButton()
                                .controlSize(.small)
                                .help("Usuń własny tryb")
                            }
                        }
                    }
                }

                Toggle("Poprawiaj transkrypcję przez lokalny model językowy", isOn: Binding(
                    get: { mode.useLLM },
                    set: { val in
                        var copy = mode
                        copy.useLLM = val
                        appState.updateMode(copy)
                    }
                ))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Instrukcja (prompt) dla modelu językowego")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if mode.isBuiltIn, let def = mode.defaultPrompt, def != mode.prompt {
                            Button("Przywróć domyślny") {
                                appState.resetBuiltInMode(mode.id)
                            }
                            .liquidGlassButton()
                            .controlSize(.small)
                        }
                    }

                    TextEditor(text: Binding(
                        get: { mode.prompt },
                        set: { newVal in
                            var copy = mode
                            copy.prompt = newVal
                            appState.updateMode(copy)
                        }
                    ))
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 165)
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .disabled(!mode.useLLM)
                    .opacity(mode.useLLM ? 1.0 : 0.45)
                }

                DisclosureGroup("Opcjonalnie: osobne modele tylko dla tego trybu") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Model mowy:")
                                .frame(width: 130, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { mode.overrideSTTModel ?? "" },
                                set: { val in
                                    var copy = mode
                                    copy.overrideSTTModel = val.isEmpty ? nil : val
                                    appState.updateMode(copy)
                                }
                            )) {
                                Text("Domyślny (\(appState.friendlyModelName(for: appState.config.selectedSTTModel)))").tag("")
                                ForEach(appState.sttModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                            .labelsHidden()
                        }

                        HStack {
                            Text("Model językowy:")
                                .frame(width: 130, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { mode.overrideLLMModel ?? "" },
                                set: { val in
                                    var copy = mode
                                    copy.overrideLLMModel = val.isEmpty ? nil : val
                                    appState.updateMode(copy)
                                }
                            )) {
                                Text("Domyślny (\(appState.friendlyModelName(for: appState.config.selectedLLMModel)))").tag("")
                                ForEach(appState.llmModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.subheadline)
            }
        }
    }
}
