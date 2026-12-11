import Foundation

struct ModelComparison: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var modeName: String
    var sttModel: String
    var llmModel: String
    var rawText: String
    var finalText: String
    var sttMs: Int
    var llmMs: Int
    var totalMs: Int
}

struct HistoryItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var modeName: String
    var audioPath: String
    var rawText: String
    var finalText: String
    var sttModel: String
    var llmModel: String
    var sttMs: Int
    var llmMs: Int
    var totalMs: Int
    var pasted: Bool
    var comparisons: [ModelComparison] = []
}
