import SwiftUI

struct ModelsView: View {
    @ObservedObject var appState: AppState
    @State private var customSTTInput: String = ""
    @State private var customLLMInput: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Pasek statusu silnika i dysku
                HStack(spacing: 12) {
                    Circle()
                        .fill(appState.engineConnected ? (appState.isLoadingModel ? Color.orange : Color.green) : Color.red)
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.engineStatusText)
                            .font(.subheadline.weight(.medium))
                        if let freeGB = appState.freeDiskGB {
                            Text("Wolne miejsce na dysku: \(String(format: "%.1f", freeGB)) GB")
                                .font(.caption)
                                .foregroundColor(freeGB < 10 ? .orange : .secondary)
                        }
                    }

                    Spacer()

                    if appState.isLoadingModel {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Button("Odśwież") {
                        Task {
                            await appState.refreshEngineState()
                            await appState.refreshCatalog()
                        }
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // Sekcja STT
                VStack(alignment: .leading, spacing: 10) {
                    Text("1. Model rozpoznawania mowy (głos na tekst)")
                        .font(.headline)

                    ForEach(appState.sttModels) { model in
                        ModelRowCard(
                            model: model,
                            isSelected: appState.config.selectedSTTModel == model.id,
                            isLoaded: appState.loadedSTT == model.id,
                            isBusy: appState.isLoadingModel,
                            onSelect: { appState.selectAndLoadSTT(model.id) }
                        )
                    }

                    HStack {
                        TextField("Własny model STT z Hugging Face (np. mlx-community/...)", text: $customSTTInput)
                            .textFieldStyle(.roundedBorder)
                        Button("Załaduj") {
                            appState.selectAndLoadSTT(customSTTInput)
                            customSTTInput = ""
                        }
                        .disabled(customSTTInput.trimmingCharacters(in: .whitespaces).isEmpty || appState.isLoadingModel)
                    }
                }

                Divider()

                // Sekcja LLM
                VStack(alignment: .leading, spacing: 10) {
                    Text("2. Lokalny model językowy (poprawa i formatowanie tekstu)")
                        .font(.headline)

                    ForEach(appState.llmModels) { model in
                        ModelRowCard(
                            model: model,
                            isSelected: appState.config.selectedLLMModel == model.id,
                            isLoaded: appState.loadedLLM == model.id,
                            isBusy: appState.isLoadingModel,
                            onSelect: { appState.selectAndLoadLLM(model.id) }
                        )
                    }

                    HStack {
                        TextField("Własny model MLX lub Ollama (np. ollama:nazwa lub mlx-community/...)", text: $customLLMInput)
                            .textFieldStyle(.roundedBorder)
                        Button("Załaduj") {
                            appState.selectAndLoadLLM(customLLMInput)
                            customLLMInput = ""
                        }
                        .disabled(customLLMInput.trimmingCharacters(in: .whitespaces).isEmpty || appState.isLoadingModel)
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            Task {
                await appState.refreshEngineState()
                await appState.refreshCatalog()
            }
        }
    }
}

private struct ModelRowCard: View {
    let model: ModelSpecInfo
    let isSelected: Bool
    let isLoaded: Bool
    let isBusy: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(model.name)
                        .font(.subheadline.weight(.semibold))

                    Text(model.sizeLabel)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.14))
                        .clipShape(Capsule())

                    if isLoaded {
                        Text("W pamięci RAM")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.18))
                            .foregroundColor(.green)
                            .clipShape(Capsule())
                    } else if model.downloaded {
                        Text("Pobrany")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.14))
                            .foregroundColor(.blue)
                            .clipShape(Capsule())
                    } else {
                        Text("Do pobrania")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Text(model.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if isSelected && isLoaded {
                Label("Aktywny", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.green)
            } else {
                Button(model.downloaded ? "Użyj" : "Pobierz i użyj") {
                    onSelect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isBusy)
            }
        }
        .padding(11)
        .background(isSelected ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor.opacity(0.4) : Color.secondary.opacity(0.14), lineWidth: 1)
        )
    }
}
