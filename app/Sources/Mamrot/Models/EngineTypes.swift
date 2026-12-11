import Foundation

struct EngineHealth: Codable {
    let ok: Bool
    let status: String
    let message: String
    let loadingModel: String?
    let loadedSTT: String?
    let loadedLLM: String?

    enum CodingKeys: String, CodingKey {
        case ok, status, message
        case loadingModel = "loading_model"
        case loadedSTT = "loaded_stt"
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
    let finalText: String
    let sttModel: String
    let llmModel: String
    let sttMs: Int
    let llmMs: Int
    let totalMs: Int

    enum CodingKeys: String, CodingKey {
        case rawText = "raw_text"
        case finalText = "final_text"
        case sttModel = "stt_model"
        case llmModel = "llm_model"
        case sttMs = "stt_ms"
        case llmMs = "llm_ms"
        case totalMs = "total_ms"
    }
}

struct LoadModelsResponse: Codable {
    let ok: Bool
    let sttLoadMs: Int?
    let llmLoadMs: Int?
    let loadedSTT: String?
    let loadedLLM: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case sttLoadMs = "stt_load_ms"
        case llmLoadMs = "llm_load_ms"
        case loadedSTT = "loaded_stt"
        case loadedLLM = "loaded_llm"
    }
}

struct MamrotConfig: Codable {
    var selectedSTTModel: String = "mlx-community/parakeet-tdt-0.6b-v3"
    var selectedLLMModel: String = "speakleash/Bielik-4.5B-v3.0-Instruct-MLX-4bit"
    var activeModeId: String = "default"
    var language: String = "pl"
    var vocabularyText: String = "Superwhisper, Wispr Flow, macOS"
    var playSounds: Bool = true
    var smartCursorDetection: Bool = true
    var modes: [DictationMode] = DictationMode.builtInDefaults
}
