import SwiftUI

struct ModesView: View {
    @ObservedObject var appState: AppState
    @State private var selectedModeId: String = "default"

    var selectedMode: DictationMode? {
        appState.config.modes.first(where: { $0.id == selectedModeId })
            ?? appState.config.modes.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Lewa kolumna: lista trybów
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Tryby dyktowania")
                        .font(.headline)
                    Spacer()
                    Button(action: createNewMode) {
                        Label("Nowy", systemImage: "plus")
                            .labelStyle(.titleAndIcon)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)

                List(selection: $selectedModeId) {
                    ForEach(appState.config.modes) { mode in
                        HStack(spacing: 8) {
                            Image(systemName: mode.icon)
                                .foregroundColor(mode.id == appState.config.activeModeId ? .accentColor : .secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(mode.name)
                                        .fontWeight(mode.id == appState.config.activeModeId ? .semibold : .regular)
                                    if mode.id == appState.config.activeModeId {
                                        Text("Aktywny")
                                            .font(.caption2)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.18))
                                            .foregroundColor(.accentColor)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(mode.isBuiltIn ? "Gotowy tryb" : "Własny tryb")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tag(mode.id)
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.sidebar)
            }
            .frame(width: 220)

            Divider()

            // Prawa kolumna: szczegóły i prompt
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let mode = selectedMode {
                        ModeEditorPane(
                            mode: mode,
                            appState: appState,
                            onSelectNew: { newId in selectedModeId = newId }
                        )
                    }

                    Divider()

                    // Słownik nazw własnych (wspólny dla wszystkich trybów)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Słownik własnych nazw i pojęć")
                            .font(.headline)
                        Text("Wpisz po przecinku nazwy stron, aplikacji lub terminy, które model ma zapisywać dokładnie tak jak poniżej.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextEditor(text: Binding(
                            get: { appState.config.vocabularyText },
                            set: { newVal in
                                appState.config.vocabularyText = newVal
                                appState.saveConfig()
                            }
                        ))
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 68)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                        )
                    }
                }
                .padding(20)
            }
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

private struct ModeEditorPane: View {
    let mode: DictationMode
    @ObservedObject var appState: AppState
    let onSelectNew: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if mode.isBuiltIn {
                    Label(mode.name, systemImage: mode.icon)
                        .font(.title2.weight(.semibold))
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

                if appState.config.activeModeId != mode.id {
                    Button("Ustaw jako aktywny") {
                        appState.setActiveMode(mode.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Label("Aktywny tryb", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.green)
                }

                Button("Duplikuj") {
                    let dup = appState.duplicateMode(mode)
                    onSelectNew(dup.id)
                }
                .controlSize(.small)

                if !mode.isBuiltIn {
                    Button(role: .destructive) {
                        appState.deleteMode(mode.id)
                        onSelectNew(appState.config.activeModeId)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                    .help("Usuń własny tryb")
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
                        Button("Przywróć domyślny prompt") {
                            appState.resetBuiltInMode(mode.id)
                        }
                        .controlSize(.small)
                    }
                }

                Text("Możesz podglądać i dowolnie modyfikować instrukcję także w gotowych trybach.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                TextEditor(text: Binding(
                    get: { mode.prompt },
                    set: { newVal in
                        var copy = mode
                        copy.prompt = newVal
                        appState.updateMode(copy)
                    }
                ))
                .font(.system(.body))
                .frame(minHeight: 165)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                )
                .disabled(!mode.useLLM)
                .opacity(mode.useLLM ? 1.0 : 0.5)
            }

            // Opcjonalne nadpisanie modeli dla tego trybu
            DisclosureGroup("Opcjonalnie: inne modele tylko dla tego trybu") {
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
                .padding(.top, 6)
            }
            .font(.subheadline)
        }
    }
}
