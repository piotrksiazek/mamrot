import SwiftUI

struct ModelsView: View {
    @ObservedObject var appState: AppState
    @State private var customSTTInput: String = ""
    @State private var customLLMInput: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lokalne modele")
                            .font(.title.weight(.bold))
                        Text("Wybrane modele siedzą na stałe w pamięci RAM, dzięki czemu dyktowanie działa szybko i bez internetu.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // Pływający szklany pasek statusu silnika i wolnego miejsca na dysku
                HStack(spacing: 12) {
                    Circle()
                        .fill(appState.engineConnected ? (appState.isLoadingModel ? Color.orange : Color.green) : Color.red)
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.engineStatusText)
                            .font(.subheadline.weight(.semibold))
                        if let freeGB = appState.freeDiskGB {
                            Text("Wolne miejsce na dysku: \(String(format: "%.1f", freeGB)) GB")
                                .font(.caption)
                                .foregroundStyle(freeGB < 10 ? .orange : .secondary)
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
                    .liquidGlassButton()
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Karta Podwójne ucho
                LiquidContentCard(
                    title: "Podwójne ucho (2 modele mowy naraz)",
                    subtitle: "Oba modele przesłuchują to samo nagranie po kolei, a model językowy wybiera lepsze słowa z obu wersji. Gdy oba usłyszą to samo, działa szybka ścieżka."
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(
                            "Włącz Podwójne ucho (wyższa trafność kosztem ok. +0,6 s)",
                            isOn: Binding(
                                get: { appState.config.dualEarEnabled },
                                set: { appState.setDualEarEnabled($0) }
                            )
                        )
                        .font(.subheadline.weight(.medium))

                        if appState.config.dualEarEnabled {
                            HStack(spacing: 10) {
                                Text("Drugi model mowy:")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Picker("", selection: Binding(
                                    get: { appState.config.secondarySTTModel },
                                    set: { appState.selectAndLoadSecondarySTT($0) }
                                )) {
                                    ForEach(appState.sttModels.filter { $0.id != appState.config.selectedSTTModel }) { m in
                                        Text("\(m.name) (\(m.downloaded ? "pobrany" : "pobierze \(m.sizeLabel)"))").tag(m.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: 340)

                                if let sec = appState.effectiveSecondarySTTModel, appState.isSTTModelLoaded(sec) {
                                    StatusPill(text: "W pamięci RAM", color: .green)
                                }
                            }

                            Toggle(
                                "Szybka detekcja języka (Parakeet podpowiada Whisperowi polski lub angielski - oszczędza ok. 0,45 s)",
                                isOn: Binding(
                                    get: { appState.config.smartLanguageFromPrimary },
                                    set: { val in
                                        appState.config.smartLanguageFromPrimary = val
                                        appState.saveConfig()
                                    }
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                // 1. Główny model mowy
                LiquidContentCard(
                    title: "1. Główny model rozpoznawania mowy",
                    subtitle: "Zamienia nagranie z mikrofonu na surowy tekst (w Podwójnym uchu jest pierwszym modelem)."
                ) {
                    VStack(spacing: 10) {
                        ForEach(appState.sttModels) { model in
                            let isSecondary = appState.effectiveSecondarySTTModel == model.id
                            ModelRowCard(
                                model: model,
                                isSelected: appState.config.selectedSTTModel == model.id,
                                isSecondarySelected: isSecondary,
                                isLoaded: appState.isSTTModelLoaded(model.id),
                                isBusy: appState.isLoadingModel,
                                onSelect: { appState.selectAndLoadSTT(model.id) }
                            )
                        }

                        HStack(spacing: 8) {
                            TextField("Własny model mowy MLX (np. mlx-community/...)", text: $customSTTInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Załaduj") {
                                appState.selectAndLoadSTT(customSTTInput)
                                customSTTInput = ""
                            }
                            .liquidGlassButton()
                            .disabled(customSTTInput.trimmingCharacters(in: .whitespaces).isEmpty || appState.isLoadingModel)
                        }
                        .padding(.top, 4)
                    }
                }

                // 2. Modele językowe
                LiquidContentCard(
                    title: "2. Poprawa tekstu (lokalny model językowy)",
                    subtitle: "Łączy obie wersje (w Podwójnym uchu), usuwa zająknięcia i pilnuje interpunkcji bez zmieniania Twojego stylu."
                ) {
                    VStack(spacing: 10) {
                        ForEach(appState.llmModels) { model in
                            ModelRowCard(
                                model: model,
                                isSelected: appState.config.selectedLLMModel == model.id,
                                isSecondarySelected: false,
                                isLoaded: appState.loadedLLM == model.id,
                                isBusy: appState.isLoadingModel,
                                onSelect: { appState.selectAndLoadLLM(model.id) }
                            )
                        }

                        HStack(spacing: 8) {
                            TextField("Własny model MLX lub Ollama (np. ollama:nazwa lub mlx-community/...)", text: $customLLMInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Załaduj") {
                                appState.selectAndLoadLLM(customLLMInput)
                                customLLMInput = ""
                            }
                            .liquidGlassButton()
                            .disabled(customLLMInput.trimmingCharacters(in: .whitespaces).isEmpty || appState.isLoadingModel)
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .padding(24)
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
    let isSecondarySelected: Bool
    let isLoaded: Bool
    let isBusy: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(model.name)
                        .font(.subheadline.weight(.semibold))

                    Text(model.sizeLabel)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())

                    if isSecondarySelected {
                        StatusPill(text: "Drugi (Podwójne ucho)", color: .indigo)
                    }

                    if isLoaded {
                        StatusPill(text: "W pamięci RAM", color: .green)
                    } else if model.downloaded {
                        StatusPill(text: "Pobrany", color: .blue)
                    } else {
                        Text("Do pobrania")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(model.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if isSelected && isLoaded {
                Label("Główny", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button(model.downloaded ? "Użyj jako główny" : "Pobierz i użyj") {
                    onSelect()
                }
                .liquidGlassButton(prominent: isSelected)
                .controlSize(.small)
                .disabled(isBusy)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : (isSecondarySelected ? Color.indigo.opacity(0.07) : Color.primary.opacity(0.03)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.42) : (isSecondarySelected ? Color.indigo.opacity(0.32) : Color.primary.opacity(0.07)),
                    lineWidth: 1
                )
        )
    }
}
