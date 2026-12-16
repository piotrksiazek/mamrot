import AVFoundation
import AppKit
import Combine
import Foundation

enum DictationPhase: Equatable {
    case idle
    case recording
    case processing(String)
    case copiedToast(String)
    case errorToast(String)
}

@MainActor
final class AppState: ObservableObject {
    @Published var config: MamrotConfig
    @Published var history: [HistoryItem] = []

    @Published var phase: DictationPhase = .idle
    @Published var waveformBars: [CGFloat] = Array(repeating: 0.08, count: 40)

    @Published var engineConnected: Bool = false
    @Published var engineStatusText: String = "Uruchamiam lokalny silnik AI..."
    @Published var isLoadingModel: Bool = false
    @Published var loadedSTT: String?
    @Published var loadedSTTModels: [String] = []
    @Published var loadedLLM: String?

    @Published var sttModels: [ModelSpecInfo] = []
    @Published var llmModels: [ModelSpecInfo] = []
    @Published var freeDiskGB: Double?
    @Published var availableMicrophones: [AudioInputDevice] = []

    @Published var hasMicPermission: Bool = AudioRecorder.hasPermission
    @Published var hasAccessibilityPermission: Bool = PasteService.hasAccessibilityPermission
    @Published var hotkeyActive: Bool = false

    @Published var runningComparisonForItem: UUID?
    @Published var playingAudioPath: String?

    let engineClient = EngineClient()
    let audioRecorder = AudioRecorder()
    let hotkeyManager = HotkeyManager()

    private var currentTask: Task<Void, Never>?
    private var toastHideTask: Task<Void, Never>?
    private var monitorTimer: Timer?
    private var audioPlayer: AVAudioPlayer?
    private var activeRecordingURL: URL?

    var onOverlayPhaseChange: ((DictationPhase) -> Void)?

    private static let appSupportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Mamrot", isDirectory: true)
    }()

    private static let configURL = appSupportDir.appendingPathComponent("config.json")
    private static let historyURL = appSupportDir.appendingPathComponent("history.json")
    private static let recordingsDir = appSupportDir.appendingPathComponent("recordings", isDirectory: true)

    init() {
        var loadedConfig = Self.loadConfig()
        let migrated = Self.ensureBuiltInModesAndMigrate(in: &loadedConfig)
        self.config = loadedConfig
        self.history = Self.loadHistory()
        if migrated {
            saveConfig()
        }
        setupCallbacks()
    }

    var activeMode: DictationMode {
        config.modes.first(where: { $0.id == config.activeModeId })
            ?? config.modes.first
            ?? DictationMode.builtInDefaults[0]
    }

    var effectiveSTTModel: String {
        if let override = activeMode.overrideSTTModel, !override.isEmpty {
            return override
        }
        return config.selectedSTTModel
    }

    var effectiveSecondarySTTModel: String? {
        guard config.dualEarEnabled else { return nil }
        // Jeśli tryb ręcznie nadpisuje konkretny model STT, nie dokładamy drugiego
        if let override = activeMode.overrideSTTModel, !override.isEmpty {
            return nil
        }
        let sec = config.secondarySTTModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sec.isEmpty, sec != "none", sec != effectiveSTTModel else { return nil }
        return sec
    }

    var effectiveLLMModel: String {
        if !activeMode.useLLM {
            return "none"
        }
        if let override = activeMode.overrideLLMModel, !override.isEmpty {
            return override
        }
        return config.selectedLLMModel
    }

    var vocabularyList: [String] {
        config.vocabularyText
            .replacingOccurrences(of: "\n", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func friendlyModelName(for id: String) -> String {
        if id == "none" { return "Bez poprawy" }
        if let found = sttModels.first(where: { $0.id == id }) { return found.name }
        if let found = llmModels.first(where: { $0.id == id }) { return found.name }
        return id.split(separator: "/").last.map(String.init) ?? id
    }

    var activeSTTSummary: String {
        let primary = friendlyModelName(for: effectiveSTTModel)
        if let sec = effectiveSecondarySTTModel {
            return "\(primary) + \(friendlyModelName(for: sec))"
        }
        return primary
    }

    func isSTTModelLoaded(_ id: String) -> Bool {
        loadedSTT == id || loadedSTTModels.contains(id)
    }

    // MARK: - Cykl życia

    func bootstrap() {
        refreshPermissions()
        refreshMicrophones()
        if hasAccessibilityPermission {
            hotkeyActive = hotkeyManager.start()
        }

        startStatusMonitor()

        Task {
            do {
                engineStatusText = "Uruchamiam lokalny silnik MLX..."
                try await engineClient.startIfNeeded(
                    preloadSTT: effectiveSTTModel,
                    preloadSecondarySTT: effectiveSecondarySTTModel,
                    preloadLLM: effectiveLLMModel
                )
                engineConnected = true
                await refreshEngineState()
                await refreshCatalog()
            } catch {
                engineConnected = false
                engineStatusText = "Błąd silnika: \(error.localizedDescription)"
            }
        }
    }

    func shutdown() {
        monitorTimer?.invalidate()
        hotkeyManager.stop()
        audioRecorder.cancelRecording()
        engineClient.stop()
    }

    private func setupCallbacks() {
        audioRecorder.onLevelUpdate = { [weak self] level in
            Task { @MainActor in
                self?.pushAudioLevel(CGFloat(level))
            }
        }

        hotkeyManager.onStartRecording = { [weak self] in
            Task { @MainActor in
                self?.startRecording()
            }
        }

        hotkeyManager.onStopRecording = { [weak self] in
            Task { @MainActor in
                self?.stopRecording()
            }
        }

        hotkeyManager.onCancel = { [weak self] in
            Task { @MainActor in
                self?.cancelDictation()
            }
        }
    }

    private func startStatusMonitor() {
        monitorTimer?.invalidate()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.refreshPermissions()
                if self.hasAccessibilityPermission && !self.hotkeyActive {
                    self.hotkeyActive = self.hotkeyManager.start()
                }
                if self.engineConnected && (self.isLoadingModel || self.loadedSTT == nil) {
                    await self.refreshEngineState()
                }
            }
        }
    }

    func refreshPermissions() {
        hasMicPermission = AudioRecorder.hasPermission
        hasAccessibilityPermission = PasteService.hasAccessibilityPermission
    }

    func refreshMicrophones() {
        availableMicrophones = AudioRecorder.listInputDevices()
    }

    func setSelectedMicrophone(_ uid: String) {
        config.selectedMicrophoneUID = uid
        saveConfig()
    }

    var resolvedMicrophoneName: String {
        AudioRecorder.resolveInputDevice(preferenceUID: config.selectedMicrophoneUID)?.name ?? "Domyślny systemowy"
    }

    func requestMicPermission() {
        AudioRecorder.requestPermission { [weak self] granted in
            Task { @MainActor in
                self?.hasMicPermission = granted
            }
        }
    }

    func requestAccessibilityPermission() {
        PasteService.requestAccessibilityPrompt()
        PasteService.openAccessibilitySettings()
    }

    // MARK: - Silnik i modele

    func refreshEngineState() async {
        do {
            let health = try await engineClient.health()
            engineConnected = health.ok
            loadedSTT = health.loadedSTT
            loadedSTTModels = health.loadedSTTModels ?? (health.loadedSTT.map { [$0] } ?? [])
            loadedLLM = health.loadedLLM
            isLoadingModel = (health.status == "loading")
            if health.status == "ready" {
                engineStatusText = "Gotowy w pamięci RAM"
            } else {
                engineStatusText = health.message
            }
            if !isLoadingModel {
                await refreshCatalog()
            }
        } catch {
            engineConnected = false
            engineStatusText = "Brak połączenia z lokalnym silnikiem"
        }
    }

    func refreshCatalog() async {
        do {
            let catalog = try await engineClient.fetchCatalog()
            sttModels = catalog.stt
            llmModels = catalog.llm
            freeDiskGB = catalog.freeDiskGB
        } catch {
            // Zachowaj dotychczasową listę
        }
    }

    func selectAndLoadSTT(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        config.selectedSTTModel = trimmed
        saveConfig()
        loadSelectedModels(stt: trimmed, secondarySTT: effectiveSecondarySTTModel, llm: nil)
    }

    func selectAndLoadSecondarySTT(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        config.secondarySTTModel = trimmed
        saveConfig()
        if config.dualEarEnabled && trimmed != config.selectedSTTModel {
            loadSelectedModels(stt: nil, secondarySTT: trimmed, llm: nil)
        }
    }

    func setDualEarEnabled(_ enabled: Bool) {
        config.dualEarEnabled = enabled
        saveConfig()
        if enabled, let sec = effectiveSecondarySTTModel, !isSTTModelLoaded(sec) {
            loadSelectedModels(stt: nil, secondarySTT: sec, llm: nil)
        }
    }

    func selectAndLoadLLM(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        config.selectedLLMModel = trimmed
        saveConfig()
        loadSelectedModels(stt: nil, secondarySTT: nil, llm: trimmed)
    }

    func loadSelectedModels(stt: String?, secondarySTT: String? = nil, llm: String?) {
        Task {
            isLoadingModel = true
            let label = stt ?? secondarySTT ?? llm ?? ""
            engineStatusText = "Pobieram / ładuję: \(friendlyModelName(for: label))..."
            do {
                let res = try await engineClient.loadModels(stt: stt, secondarySTT: secondarySTT, llm: llm)
                if let s = res.loadedSTT { loadedSTT = s }
                if let list = res.loadedSTTModels { loadedSTTModels = list }
                if let l = res.loadedLLM { loadedLLM = l }
                engineStatusText = "Gotowy w pamięci RAM"
                isLoadingModel = false
                await refreshCatalog()
            } catch {
                isLoadingModel = false
                engineStatusText = "Błąd ładowania: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Dyktowanie

    func startRecording() {
        guard phase == .idle || isToastPhase(phase) else { return }
        toastHideTask?.cancel()

        if !AudioRecorder.hasPermission {
            AudioRecorder.requestPermission { [weak self] granted in
                Task { @MainActor in
                    guard let self = self else { return }
                    self.hasMicPermission = granted
                    if granted {
                        self.startRecording()
                    } else {
                        self.hotkeyManager.resetToIdle()
                        self.showErrorToast("Brak dostępu do mikrofonu - włącz go w Ustawieniach systemu.")
                    }
                }
            }
            return
        }

        let filename = "rec-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).wav"
        let fileURL = Self.recordingsDir.appendingPathComponent(filename)

        waveformBars = Array(repeating: 0.08, count: 40)
        activeRecordingURL = fileURL
        setPhase(.recording)
        if config.playSounds {
            SoundFeedback.playStart()
        }

        // Start nagrywania w tle (AudioQueue) - zero blokowania głównego wątku przy kliknięciu ⌥ + Spacja!
        audioRecorder.startRecording(
            to: fileURL,
            preferredDeviceUID: config.selectedMicrophoneUID
        ) { [weak self] error in
            Task { @MainActor in
                guard let self = self else { return }
                self.activeRecordingURL = nil
                self.hotkeyManager.resetToIdle()
                self.showErrorToast("Nie udało się uruchomić mikrofonu: \(error.localizedDescription)")
            }
        }
    }

    func stopRecording() {
        guard phase == .recording else { return }

        if config.playSounds {
            SoundFeedback.playStop()
        }

        let mode = activeMode
        let sttId = effectiveSTTModel
        let secSTTId = effectiveSecondarySTTModel
        let llmId = effectiveLLMModel
        let lang = config.language
        let smartLang = config.smartLanguageFromPrimary
        let vocab = vocabularyList

        hotkeyManager.setProcessingActive(true)
        let processingLabel: String
        if llmId == "none" {
            processingLabel = secSTTId != nil ? "Rozpoznaję mowę (podwójne ucho)..." : "Rozpoznaję mowę..."
        } else {
            processingLabel = secSTTId != nil ? "Przetwarzam (podwójne ucho)..." : "Przetwarzam dyktowanie..."
        }
        setPhase(.processing(processingLabel))

        audioRecorder.stopRecording { [weak self] audioURL in
            Task { @MainActor in
                guard let self = self else { return }
                guard let audioURL = audioURL else {
                    self.hotkeyManager.setProcessingActive(false)
                    self.hotkeyManager.resetToIdle()
                    self.setPhase(.idle)
                    return
                }
                self.activeRecordingURL = nil
                self.startProcessingTask(
                    audioURL: audioURL,
                    mode: mode,
                    sttId: sttId,
                    secSTTId: secSTTId,
                    llmId: llmId,
                    lang: lang,
                    smartLang: smartLang,
                    vocab: vocab
                )
            }
        }
    }

    private func startProcessingTask(
        audioURL: URL,
        mode: DictationMode,
        sttId: String,
        secSTTId: String?,
        llmId: String,
        lang: String,
        smartLang: Bool,
        vocab: [String]
    ) {
        currentTask?.cancel()
        currentTask = Task {
            do {
                let result = try await engineClient.processAudioPath(
                    audioPath: audioURL.path,
                    sttModel: sttId,
                    secondarySTTModel: secSTTId,
                    llmModel: llmId,
                    language: lang,
                    smartLanguage: smartLang,
                    systemPrompt: mode.prompt,
                    vocabulary: vocab
                )

                if Task.isCancelled { return }

                hotkeyManager.setProcessingActive(false)
                hotkeyManager.resetToIdle()

                let finalText = result.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !finalText.isEmpty else {
                    showErrorToast("Nie usłyszałem żadnego tekstu.")
                    try? FileManager.default.removeItem(at: audioURL)
                    return
                }

                let didPaste = PasteService.copyAndPasteIfPossible(
                    finalText,
                    smartCursorDetection: config.smartCursorDetection
                )

                let item = HistoryItem(
                    createdAt: Date(),
                    modeName: mode.name,
                    audioPath: audioURL.path,
                    rawText: result.rawText,
                    secondaryRawText: result.secondaryRawText,
                    finalText: finalText,
                    sttModel: result.sttModel,
                    secondarySTTModel: result.secondarySTTModel,
                    llmModel: result.llmModel,
                    sttMs: result.sttMs,
                    primarySTTMs: result.primarySTTMs,
                    secondarySTTMs: result.secondarySTTMs,
                    llmMs: result.llmMs,
                    totalMs: result.totalMs,
                    pasted: didPaste
                )
                appendHistory(item)
                loadedSTT = result.sttModel
                if !loadedSTTModels.contains(result.sttModel) {
                    loadedSTTModels.append(result.sttModel)
                }
                if let secModel = result.secondarySTTModel, !loadedSTTModels.contains(secModel) {
                    loadedSTTModels.append(secModel)
                }
                loadedLLM = result.llmModel

                if didPaste {
                    setPhase(.idle)
                } else {
                    showCopiedToast("Skopiowano do schowka")
                }
            } catch {
                if Task.isCancelled { return }
                hotkeyManager.setProcessingActive(false)
                hotkeyManager.resetToIdle()
                showErrorToast("Błąd przetwarzania: \(error.localizedDescription)")
            }
        }
    }

    func cancelDictation() {
        currentTask?.cancel()
        currentTask = nil
        audioRecorder.cancelRecording()
        activeRecordingURL = nil
        hotkeyManager.setProcessingActive(false)
        hotkeyManager.resetToIdle()
        if config.playSounds {
            SoundFeedback.playCancel()
        }
        setPhase(.idle)
    }

    private func setPhase(_ newPhase: DictationPhase) {
        phase = newPhase
        onOverlayPhaseChange?(newPhase)
    }

    private func isToastPhase(_ phase: DictationPhase) -> Bool {
        switch phase {
        case .copiedToast, .errorToast: return true
        default: return false
        }
    }

    private func showCopiedToast(_ text: String) {
        setPhase(.copiedToast(text))
        toastHideTask?.cancel()
        toastHideTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled {
                setPhase(.idle)
            }
        }
    }

    private func showErrorToast(_ message: String) {
        setPhase(.errorToast(message))
        toastHideTask?.cancel()
        toastHideTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled {
                setPhase(.idle)
            }
        }
    }

    private func pushAudioLevel(_ level: CGFloat) {
        guard phase == .recording else { return }
        var bars = waveformBars
        let count = bars.count
        for i in 0..<(count - 1) {
            bars[i] = bars[i + 1]
        }
        let jitter = CGFloat.random(in: 0.85...1.15)
        let shaped = max(0.08, min(1.0, level * jitter))
        bars[count - 1] = shaped
        waveformBars = bars
    }

    // MARK: - Tryby i konfiguracja

    func setActiveMode(_ id: String) {
        guard config.modes.contains(where: { $0.id == id }) else { return }
        config.activeModeId = id
        saveConfig()
    }

    func cycleMode() {
        guard !config.modes.isEmpty else { return }
        if let idx = config.modes.firstIndex(where: { $0.id == config.activeModeId }) {
            let nextIdx = (idx + 1) % config.modes.count
            setActiveMode(config.modes[nextIdx].id)
        } else {
            setActiveMode(config.modes[0].id)
        }
    }

    func updateMode(_ updated: DictationMode) {
        if let idx = config.modes.firstIndex(where: { $0.id == updated.id }) {
            config.modes[idx] = updated
            saveConfig()
        }
    }

    func resetBuiltInMode(_ id: String) {
        guard let idx = config.modes.firstIndex(where: { $0.id == id }),
              let def = config.modes[idx].defaultPrompt else { return }
        config.modes[idx].prompt = def
        config.modes[idx].useLLM = true
        config.modes[idx].overrideSTTModel = nil
        config.modes[idx].overrideLLMModel = nil
        saveConfig()
    }

    @discardableResult
    func addCustomMode(name: String, prompt: String, useLLM: Bool = true) -> DictationMode {
        let newMode = DictationMode(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: name.isEmpty ? "Nowy tryb" : name,
            icon: "sparkles",
            isBuiltIn: false,
            useLLM: useLLM,
            prompt: prompt,
            defaultPrompt: nil,
            overrideSTTModel: nil,
            overrideLLMModel: nil
        )
        config.modes.append(newMode)
        saveConfig()
        return newMode
    }

    @discardableResult
    func duplicateMode(_ source: DictationMode) -> DictationMode {
        return addCustomMode(
            name: "\(source.name) (kopia)",
            prompt: source.prompt,
            useLLM: source.useLLM
        )
    }

    func deleteMode(_ id: String) {
        guard let mode = config.modes.first(where: { $0.id == id }), !mode.isBuiltIn else { return }
        config.modes.removeAll(where: { $0.id == id })
        if config.activeModeId == id {
            config.activeModeId = config.modes.first?.id ?? "default"
        }
        saveConfig()
    }

    func saveConfig() {
        do {
            try FileManager.default.createDirectory(at: Self.appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: Self.configURL, options: .atomic)
        } catch {
            // Ignoruj drobny błąd zapisu
        }
    }

    // MARK: - Historia i Laboratorium porównawcze

    private func appendHistory(_ item: HistoryItem) {
        history.insert(item, at: 0)
        if history.count > 30 {
            let removed = history.suffix(from: 30)
            for old in removed {
                try? FileManager.default.removeItem(atPath: old.audioPath)
            }
            history = Array(history.prefix(30))
        }
        saveHistory()
    }

    func deleteHistoryItem(_ id: UUID) {
        if let item = history.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(atPath: item.audioPath)
        }
        history.removeAll(where: { $0.id == id })
        saveHistory()
    }

    func runComparison(
        itemId: UUID,
        sttModel: String,
        secondarySTTModel: String?,
        llmModel: String,
        mode: DictationMode
    ) async throws {
        guard let idx = history.firstIndex(where: { $0.id == itemId }) else { return }
        let audioPath = history[idx].audioPath
        runningComparisonForItem = itemId
        defer { runningComparisonForItem = nil }

        let targetLLM = mode.useLLM ? llmModel : "none"
        let res = try await engineClient.processAudioPath(
            audioPath: audioPath,
            sttModel: sttModel,
            secondarySTTModel: secondarySTTModel,
            llmModel: targetLLM,
            language: config.language,
            smartLanguage: config.smartLanguageFromPrimary,
            systemPrompt: mode.prompt,
            vocabulary: vocabularyList
        )

        let comp = ModelComparison(
            createdAt: Date(),
            modeName: mode.name,
            sttModel: res.sttModel,
            secondarySTTModel: res.secondarySTTModel,
            llmModel: res.llmModel,
            rawText: res.rawText,
            secondaryRawText: res.secondaryRawText,
            finalText: res.finalText,
            sttMs: res.sttMs,
            primarySTTMs: res.primarySTTMs,
            secondarySTTMs: res.secondarySTTMs,
            llmMs: res.llmMs,
            totalMs: res.totalMs
        )
        if let updatedIdx = history.firstIndex(where: { $0.id == itemId }) {
            history[updatedIdx].comparisons.insert(comp, at: 0)
            saveHistory()
        }
        loadedSTT = res.sttModel
        loadedLLM = res.llmModel
        await refreshEngineState()
        await refreshCatalog()
    }

    func togglePlayAudio(path: String) {
        if playingAudioPath == path {
            audioPlayer?.stop()
            audioPlayer = nil
            playingAudioPath = nil
            return
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            audioPlayer = player
            playingAudioPath = path
            let duration = player.duration
            Task {
                try? await Task.sleep(nanoseconds: UInt64((duration + 0.15) * 1_000_000_000))
                if playingAudioPath == path {
                    playingAudioPath = nil
                }
            }
        } catch {
            playingAudioPath = nil
        }
    }

    private func saveHistory() {
        do {
            try FileManager.default.createDirectory(at: Self.appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(history)
            try data.write(to: Self.historyURL, options: .atomic)
        } catch {
            // Ignoruj drobny błąd zapisu
        }
    }

    private static func loadConfig() -> MamrotConfig {
        guard let data = try? Data(contentsOf: configURL),
              let decoded = try? JSONDecoder().decode(MamrotConfig.self, from: data) else {
            return MamrotConfig()
        }
        return decoded
    }

    private static func loadHistory() -> [HistoryItem] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryItem].self, from: data)) ?? []
    }

    @discardableResult
    private static func ensureBuiltInModesAndMigrate(in config: inout MamrotConfig) -> Bool {
        var changed = false
        for def in DictationMode.builtInDefaults {
            if let idx = config.modes.firstIndex(where: { $0.id == def.id }) {
                // Aktualizujemy defaultPrompt dla gotowych trybów; jeśli użytkownik nie edytował starego domyślnego trybu Zwykły, podnosimy go do nowego „Chirurga”
                if def.id == "default" {
                    let current = config.modes[idx].prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let legacy = DictationMode.legacyDefaultModePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if current == legacy {
                        config.modes[idx].prompt = def.prompt
                        changed = true
                    }
                }
                if config.modes[idx].defaultPrompt != def.defaultPrompt {
                    config.modes[idx].defaultPrompt = def.defaultPrompt
                    changed = true
                }
            } else {
                config.modes.append(def)
                changed = true
            }
        }
        return changed
    }
}
