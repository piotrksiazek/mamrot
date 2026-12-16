import Foundation

struct EngineHealth: Codable {
    let ok: Bool
    let status: String
    let message: String
    let loadingModel: String?
    let loadedSTT: String?
    let loadedSTTModels: [String]?
    let loadedLLM: String?

    enum CodingKeys: String, CodingKey {
        case ok, status, message
        case loadingModel = "loading_model"
        case loadedSTT = "loaded_stt"
        case loadedSTTModels = "loaded_stt_models"
        case loadedLLM = "loaded_llm"
    }
}

struct ModelSpecInfo: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let kind: String
    let engine: String
    let sizeLabel: String
    let description: String
    let recommended: Bool
    let downloaded: Bool
    let loaded: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, kind, engine, description, recommended, downloaded, loaded
        case sizeLabel = "size_label"
    }
}

struct ModelCatalogResponse: Codable {
    let stt: [ModelSpecInfo]
    let llm: [ModelSpecInfo]
    let freeDiskGB: Double

    enum CodingKeys: String, CodingKey {
        case stt, llm
        case freeDiskGB = "free_disk_gb"
    }
}

struct ProcessResponse: Codable {
    let rawText: String
    let secondaryRawText: String?
    let finalText: String
    let sttModel: String
    let secondarySTTModel: String?
    let llmModel: String
    let detectedLanguage: String?
    let usedDualInput: Bool?
    let sttMs: Int
    let primarySTTMs: Int?
    let secondarySTTMs: Int?
    let llmMs: Int
    let totalMs: Int

    enum CodingKeys: String, CodingKey {
        case rawText = "raw_text"
        case secondaryRawText = "secondary_raw_text"
        case finalText = "final_text"
        case sttModel = "stt_model"
        case secondarySTTModel = "secondary_stt_model"
        case llmModel = "llm_model"
        case detectedLanguage = "detected_language"
        case usedDualInput = "used_dual_input"
        case sttMs = "stt_ms"
        case primarySTTMs = "primary_stt_ms"
        case secondarySTTMs = "secondary_stt_ms"
        case llmMs = "llm_ms"
        case totalMs = "total_ms"
    }
}

struct LoadModelsResponse: Codable {
    let ok: Bool
    let sttLoadMs: Int?
    let secondarySTTLoadMs: Int?
    let llmLoadMs: Int?
    let loadedSTT: String?
    let loadedSTTModels: [String]?
    let loadedLLM: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case sttLoadMs = "stt_load_ms"
        case secondarySTTLoadMs = "secondary_stt_load_ms"
        case llmLoadMs = "llm_load_ms"
        case loadedSTT = "loaded_stt"
        case loadedSTTModels = "loaded_stt_models"
        case loadedLLM = "loaded_llm"
    }
}

struct MamrotConfig: Codable {
    var selectedSTTModel: String = "mlx-community/parakeet-tdt-0.6b-v3"
    var dualEarEnabled: Bool = true
    var secondarySTTModel: String = "mlx-community/whisper-large-v3-turbo"
    var smartLanguageFromPrimary: Bool = true
    var selectedLLMModel: String = "speakleash/Bielik-4.5B-v3.0-Instruct-MLX-4bit"
    var activeModeId: String = "default"
    var language: String = "pl"
    var vocabularyText: String = "Superwhisper, Wispr Flow, macOS"
    var selectedMicrophoneUID: String = MicrophonePreference.autoNoBluetooth
    var playSounds: Bool = true
    var smartCursorDetection: Bool = true
    var modes: [DictationMode] = DictationMode.builtInDefaults

    init() {}

    enum CodingKeys: String, CodingKey {
        case selectedSTTModel, dualEarEnabled, secondarySTTModel, smartLanguageFromPrimary
        case selectedLLMModel, activeModeId, language, vocabularyText, selectedMicrophoneUID
        case playSounds, smartCursorDetection, modes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedSTTModel = try c.decodeIfPresent(String.self, forKey: .selectedSTTModel) ?? "mlx-community/parakeet-tdt-0.6b-v3"
        dualEarEnabled = try c.decodeIfPresent(Bool.self, forKey: .dualEarEnabled) ?? true
        secondarySTTModel = try c.decodeIfPresent(String.self, forKey: .secondarySTTModel) ?? "mlx-community/whisper-large-v3-turbo"
        smartLanguageFromPrimary = try c.decodeIfPresent(Bool.self, forKey: .smartLanguageFromPrimary) ?? true
        selectedLLMModel = try c.decodeIfPresent(String.self, forKey: .selectedLLMModel) ?? "speakleash/Bielik-4.5B-v3.0-Instruct-MLX-4bit"
        activeModeId = try c.decodeIfPresent(String.self, forKey: .activeModeId) ?? "default"
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "pl"
        vocabularyText = try c.decodeIfPresent(String.self, forKey: .vocabularyText) ?? "Superwhisper, Wispr Flow, macOS"
        selectedMicrophoneUID = try c.decodeIfPresent(String.self, forKey: .selectedMicrophoneUID) ?? MicrophonePreference.autoNoBluetooth
        playSounds = try c.decodeIfPresent(Bool.self, forKey: .playSounds) ?? true
        smartCursorDetection = try c.decodeIfPresent(Bool.self, forKey: .smartCursorDetection) ?? true
        modes = try c.decodeIfPresent([DictationMode].self, forKey: .modes) ?? DictationMode.builtInDefaults
    }
}
