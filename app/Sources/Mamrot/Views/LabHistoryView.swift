import SwiftUI

struct LabHistoryView: View {
    @ObservedObject var appState: AppState
    @State private var selectedItemId: UUID?
    @State private var compareSTT: String = ""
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
            VStack(spacing: 12) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 38))
                    .foregroundColor(.secondary)
                Text("Brak jeszcze żadnych dyktowań")
                    .font(.headline)
                Text("Naciśnij ⌥ + Spacja i powiedz pierwsze zdanie. Zapiszemy nagranie, żebyś mógł porównywać na nim różne modele.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                // Lista ostatnich nagrań
                List(selection: $selectedItemId) {
                    ForEach(appState.history) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.finalText)
                                .lineLimit(2)
                                .font(.subheadline)
                            HStack(spacing: 6) {
                                Text(item.modeName)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.15))
                                    .clipShape(Capsule())
                                Text(formatTime(item.totalMs))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(item.createdAt, style: .time)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(item.id)
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 245)

                Divider()

                // Szczegóły i laboratorium porównawcze
                if let item = selectedItem {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            // Nagłówek z akcjami
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Dyktowanie (\(item.modeName))")
                                        .font(.headline)
                                    Text("\(appState.friendlyModelName(for: item.sttModel)) (\(formatTime(item.sttMs))) + \(appState.friendlyModelName(for: item.llmModel)) (\(formatTime(item.llmMs))) = \(formatTime(item.totalMs))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()

                                Button(action: { appState.togglePlayAudio(path: item.audioPath) }) {
                                    Label(
                                        appState.playingAudioPath == item.audioPath ? "Stop" : "Odsłuchaj",
                                        systemImage: appState.playingAudioPath == item.audioPath ? "stop.fill" : "play.fill"
                                    )
                                }
                                .controlSize(.small)

                                Button("Kopiuj wynik") {
                                    PasteService.copyToClipboard(item.finalText)
                                }
                                .controlSize(.small)

                                Button(role: .destructive) {
                                    appState.deleteHistoryItem(item.id)
                                    selectedItemId = appState.history.first?.id
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .controlSize(.small)
                            }

                            // Wynik główny vs surowy tekst
                            GroupBox("Gotowy tekst (po poprawie)") {
                                Text(item.finalText)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            }

                            GroupBox("Surowy tekst prosto z modelu mowy") {
                                Text(item.rawText)
                                    .font(.callout)
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            }

                            Divider()

                            // Panel porównywania modeli na tym samym nagraniu
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Przetestuj to samo nagranie na innych modelach")
                                    .font(.headline)
                                Text("Nie musisz dyktować od nowa - wybierz inną parę modeli lub inny tryb i porównaj wynik oraz czas.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                HStack(spacing: 10) {
                                    Picker("Mowa", selection: $compareSTT) {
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
                                    .buttonStyle(.borderedProminent)
                                    .disabled(appState.runningComparisonForItem != nil || compareSTT.isEmpty || compareLLM.isEmpty)
                                }

                                if let err = compareError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundColor(.red)
                                }
                            }
                            .padding(12)
                            .background(Color.secondary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                            // Wyniki porównań
                            if !item.comparisons.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Wyniki testów porównawczych (\(item.comparisons.count))")
                                        .font(.subheadline.weight(.semibold))

                                    ForEach(item.comparisons) { comp in
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Text("\(appState.friendlyModelName(for: comp.sttModel)) + \(appState.friendlyModelName(for: comp.llmModel))")
                                                    .font(.caption.weight(.semibold))
                                                Text("(\(comp.modeName))")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                                Spacer()
                                                Text("\(formatTime(comp.sttMs)) + \(formatTime(comp.llmMs)) = \(formatTime(comp.totalMs))")
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundColor(.accentColor)
                                            }
                                            Text(comp.finalText)
                                                .textSelection(.enabled)
                                                .font(.body)
                                            if comp.rawText != comp.finalText {
                                                Text("Surowy: \(comp.rawText)")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(nsColor: .textBackgroundColor))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                                        )
                                    }
                                }
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .onAppear {
                selectedItemId = appState.history.first?.id
                if compareSTT.isEmpty { compareSTT = appState.config.selectedSTTModel }
                if compareLLM.isEmpty { compareLLM = appState.config.selectedLLMModel }
                compareModeId = appState.config.activeModeId
            }
        }
    }

    private func runTest(for item: HistoryItem) {
        compareError = nil
        let mode = appState.config.modes.first(where: { $0.id == compareModeId }) ?? appState.activeMode
        Task {
            do {
                try await appState.runComparison(
                    itemId: item.id,
                    sttModel: compareSTT,
                    llmModel: compareLLM,
                    mode: mode
                )
            } catch {
                compareError = "Błąd testu: \(error.localizedDescription)"
            }
        }
    }

    private func formatTime(_ ms: Int) -> String {
        if ms < 1000 {
            return "\(ms) ms"
        }
        return String(format: "%.2f s", Double(ms) / 1000.0)
    }
}
