import SwiftUI

struct LabHistoryView: View {
    @ObservedObject var appState: AppState
    @State private var selectedItemId: UUID?
    @State private var compareSTT: String = ""
    @State private var compareUseDual: Bool = true
    @State private var compareSecondarySTT: String = "mlx-community/whisper-large-v3-turbo"
    @State private var compareLLM: String = ""
    @State private var compareModeId: String = "default"
    @State private var compareError: String?

    var selectedItem: HistoryItem? {
        if let id = selectedItemId, let found = appState.history.first(where: { $0.id == id }) {
            return found
        }
        return appState.history.first
    }

    var body: some View {
        if appState.history.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .padding(18)
                    .liquidGlass(in: Circle())
                Text("Brak jeszcze żadnych dyktowań")
                    .font(.title3.weight(.semibold))
                Text("Naciśnij ⌥ + Spacja i powiedz pierwsze zdanie. Zapiszemy nagranie, żebyś mógł porównywać na nim różne modele.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                // Lista ostatnich nagrań
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(appState.history) { item in
                            let isSelected = item.id == selectedItem?.id
                            Button(action: { selectedItemId = item.id }) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.finalText)
                                        .lineLimit(2)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)

                                    HStack(spacing: 6) {
                                        StatusPill(text: item.modeName, color: isSelected ? .accentColor : .secondary)
                                        if item.secondarySTTModel != nil {
                                            StatusPill(text: "2×", color: .indigo)
                                        }
                                        Text(formatTime(item.totalMs))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(item.createdAt, style: .time)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
                .frame(width: 255)

                Divider()

                // Szczegóły i laboratorium porównawcze
                if let item = selectedItem {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Dyktowanie (\(item.modeName))")
                                        .font(.title3.weight(.semibold))
                                    Text(timingSummary(for: item))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()

                                AdaptiveGlassContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button(action: { appState.togglePlayAudio(path: item.audioPath) }) {
                                            Label(
                                                appState.playingAudioPath == item.audioPath ? "Stop" : "Odsłuchaj",
                                                systemImage: appState.playingAudioPath == item.audioPath ? "stop.fill" : "play.fill"
                                            )
                                        }
                                        .liquidGlassButton()
                                        .controlSize(.small)

                                        Button("Kopiuj") {
                                            PasteService.copyToClipboard(item.finalText)
                                        }
                                        .liquidGlassButton()
                                        .controlSize(.small)

                                        Button(role: .destructive) {
                                            appState.deleteHistoryItem(item.id)
                                            selectedItemId = appState.history.first?.id
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .liquidGlassButton()
                                        .controlSize(.small)
                                    }
                                }
                            }

                            LiquidContentCard(title: "Gotowy tekst (po poprawie)") {
                                Text(item.finalText)
                                    .textSelection(.enabled)
                                    .font(.body)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if let secRaw = item.secondaryRawText, !secRaw.isEmpty, let secModel = item.secondarySTTModel {
                                LiquidContentCard(title: "Surowe transkrypcje (Podwójne ucho)") {
                                    VStack(alignment: .leading, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("1. \(appState.friendlyModelName(for: item.sttModel))\(item.primarySTTMs.map { " (\($0) ms)" } ?? "")")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Text(item.rawText)
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                        }
                                        Divider()
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("2. \(appState.friendlyModelName(for: secModel))\(item.secondarySTTMs.map { " (\($0) ms)" } ?? "")")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Text(secRaw)
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                            } else {
                                LiquidContentCard(title: "Surowy tekst prosto z modelu mowy") {
                                    Text(item.rawText)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }

                            // Laboratorium porównawcze
                            LiquidContentCard(
                                title: "Przetestuj to samo nagranie na innych modelach",
                                subtitle: "Wybierz inną parę modeli, Podwójne ucho lub inny tryb i porównaj jakość oraz dokładny czas."
                            ) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 10) {
                                        Picker("Mowa 1", selection: $compareSTT) {
                                            ForEach(appState.sttModels) { m in
                                                Text("\(m.name)\(m.downloaded ? "" : " (pobierze \(m.sizeLabel))")").tag(m.id)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)

                                        Picker("Językowy", selection: $compareLLM) {
                                            ForEach(appState.llmModels) { m in
                                                Text("\(m.name)\(m.downloaded ? "" : " (pobierze \(m.sizeLabel))")").tag(m.id)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                    }

                                    HStack(spacing: 10) {
                                        Toggle("Podwójne ucho", isOn: $compareUseDual)
                                            .frame(width: 140, alignment: .leading)

                                        if compareUseDual {
                                            Picker("Mowa 2", selection: $compareSecondarySTT) {
                                                ForEach(appState.sttModels.filter { $0.id != compareSTT }) { m in
                                                    Text("\(m.name)\(m.downloaded ? "" : " (pobierze \(m.sizeLabel))")").tag(m.id)
                                                }
                                            }
                                            .frame(maxWidth: .infinity)
                                        }
                                    }

                                    HStack {
                                        Picker("Tryb", selection: $compareModeId) {
                                            ForEach(appState.config.modes) { mode in
                                                Text(mode.name).tag(mode.id)
                                            }
                                        }
                                        .frame(width: 200)

                                        Spacer()

                                        if appState.runningComparisonForItem == item.id {
                                            ProgressView()
                                                .controlSize(.small)
                                        }

                                        Button("Uruchom test") {
                                            runTest(for: item)
                                        }
                                        .liquidGlassButton(prominent: true)
                                        .disabled(appState.runningComparisonForItem != nil || compareSTT.isEmpty || compareLLM.isEmpty)
                                    }

                                    if let err = compareError {
                                        Text(err)
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                }
                            }

                            if !item.comparisons.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Wyniki testów porównawczych (\(item.comparisons.count))")
                                        .font(.headline)

                                    ForEach(item.comparisons) { comp in
                                        LiquidContentCard {
                                            VStack(alignment: .leading, spacing: 8) {
                                                HStack {
                                                    Text(comparisonHeader(for: comp))
                                                        .font(.caption.weight(.semibold))
                                                    StatusPill(text: comp.modeName, color: .secondary)
                                                    Spacer()
                                                    Text("\(formatTime(comp.sttMs)) + \(formatTime(comp.llmMs)) = \(formatTime(comp.totalMs))")
                                                        .font(.caption.monospacedDigit().weight(.semibold))
                                                        .foregroundStyle(Color.accentColor)
                                                }
                                                Text(comp.finalText)
                                                    .textSelection(.enabled)
                                                    .font(.body)
                                                if comp.rawText != comp.finalText {
                                                    Text("Surowy 1: \(comp.rawText)")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                if let secRaw = comp.secondaryRawText, !secRaw.isEmpty, secRaw != comp.rawText {
                                                    Text("Surowy 2: \(secRaw)")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(22)
                    }
                }
            }
            .onAppear {
                selectedItemId = appState.history.first?.id
                if compareSTT.isEmpty { compareSTT = appState.config.selectedSTTModel }
                compareUseDual = appState.config.dualEarEnabled
                compareSecondarySTT = appState.config.secondarySTTModel
                if compareLLM.isEmpty { compareLLM = appState.config.selectedLLMModel }
                compareModeId = appState.config.activeModeId
            }
        }
    }

    private func runTest(for item: HistoryItem) {
        compareError = nil
        let mode = appState.config.modes.first(where: { $0.id == compareModeId }) ?? appState.activeMode
        let secModel = (compareUseDual && compareSecondarySTT != compareSTT) ? compareSecondarySTT : nil
        Task {
            do {
                try await appState.runComparison(
                    itemId: item.id,
                    sttModel: compareSTT,
                    secondarySTTModel: secModel,
                    llmModel: compareLLM,
                    mode: mode
                )
            } catch {
                compareError = "Błąd testu: \(error.localizedDescription)"
            }
        }
    }

    private func timingSummary(for item: HistoryItem) -> String {
        if let secModel = item.secondarySTTModel {
            let pMs = item.primarySTTMs ?? item.sttMs
            let sMs = item.secondarySTTMs ?? 0
            return "\(appState.friendlyModelName(for: item.sttModel)) (\(formatTime(pMs))) + \(appState.friendlyModelName(for: secModel)) (\(formatTime(sMs))) + \(appState.friendlyModelName(for: item.llmModel)) (\(formatTime(item.llmMs))) = \(formatTime(item.totalMs))"
        }
        return "\(appState.friendlyModelName(for: item.sttModel)) (\(formatTime(item.sttMs))) + \(appState.friendlyModelName(for: item.llmModel)) (\(formatTime(item.llmMs))) = \(formatTime(item.totalMs))"
    }

    private func comparisonHeader(for comp: ModelComparison) -> String {
        if let sec = comp.secondarySTTModel {
            return "\(appState.friendlyModelName(for: comp.sttModel)) + \(appState.friendlyModelName(for: sec)) -> \(appState.friendlyModelName(for: comp.llmModel))"
        }
        return "\(appState.friendlyModelName(for: comp.sttModel)) + \(appState.friendlyModelName(for: comp.llmModel))"
    }

    private func formatTime(_ ms: Int) -> String {
        if ms < 1000 {
            return "\(ms) ms"
        }
        return String(format: "%.2f s", Double(ms) / 1000.0)
    }
}
