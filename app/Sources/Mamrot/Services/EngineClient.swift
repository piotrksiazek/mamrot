import Foundation

final class EngineClient {
    let baseURL: URL
    private var process: Process?
    private let session: URLSession

    init(port: Int = 18765) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    func startIfNeeded(preloadSTT: String, preloadSecondarySTT: String?, preloadLLM: String) async throws {
        if let _ = try? await health() {
            return
        }

        guard let engineDir = locateEngineDirectory() else {
            throw NSError(
                domain: "Mamrot.Engine",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Nie znaleziono katalogu silnika AI (engine/.venv). Upewnij się, że projekt Mamrot jest zbudowany poprawnie."
                ]
            )
        }

        let pythonURL = engineDir.appendingPathComponent(".venv/bin/python")
        let proc = Process()
        proc.executableURL = pythonURL
        proc.currentDirectoryURL = engineDir
        proc.qualityOfService = .utility
        var args = [
            "-m", "mamrot_engine.server",
            "--host", "127.0.0.1",
            "--port", "18765",
            "--preload-stt", preloadSTT,
            "--preload-llm", preloadLLM
        ]
        if let sec = preloadSecondarySTT, !sec.isEmpty, sec != "none", sec != preloadSTT {
            args.append(contentsOf: ["--preload-stt-secondary", sec])
        }
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        proc.environment = env

        let logURL = Self.engineLogURL()
        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            proc.standardOutput = handle
            proc.standardError = handle
        }

        try proc.run()
        self.process = proc

        for _ in 0..<60 {
            if let _ = try? await health() {
                return
            }
            if !proc.isRunning {
                throw NSError(
                    domain: "Mamrot.Engine",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Silnik AI zakończył działanie przed startem. Sprawdź log: \(logURL.path)"
                    ]
                )
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }

        throw NSError(
            domain: "Mamrot.Engine",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Silnik AI nie odpowiedział na czas."]
        )
    }

    func stop() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
    }

    func health() async throws -> EngineHealth {
        let url = baseURL.appendingPathComponent("health")
        let (data, response) = try await session.data(from: url)
        try validate(response: response, data: data)
        return try JSONDecoder().decode(EngineHealth.self, from: data)
    }

    func fetchCatalog() async throws -> ModelCatalogResponse {
        let url = baseURL.appendingPathComponent("models")
        let (data, response) = try await session.data(from: url)
        try validate(response: response, data: data)
        return try JSONDecoder().decode(ModelCatalogResponse.self, from: data)
    }

    func loadModels(stt: String?, secondarySTT: String? = nil, llm: String?) async throws -> LoadModelsResponse {
        let url = baseURL.appendingPathComponent("models/load")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: String] = [:]
        if let stt = stt { body["stt_model"] = stt }
        if let sec = secondarySTT { body["secondary_stt_model"] = sec }
        if let llm = llm { body["llm_model"] = llm }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        try validate(response: response, data: data)
        return try JSONDecoder().decode(LoadModelsResponse.self, from: data)
    }

    func processAudioPath(
        audioPath: String,
        sttModel: String,
        secondarySTTModel: String?,
        llmModel: String,
        language: String,
        smartLanguage: Bool,
        systemPrompt: String,
        vocabulary: [String]
    ) async throws -> ProcessResponse {
        let url = baseURL.appendingPathComponent("process_path")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "audio_path": audioPath,
            "stt_model": sttModel,
            "llm_model": llmModel,
            "language": language,
            "smart_language": smartLanguage,
            "system_prompt": systemPrompt,
            "vocabulary": vocabulary
        ]
        if let sec = secondarySTTModel, !sec.isEmpty, sec != "none", sec != sttModel {
            payload["secondary_stt_model"] = sec
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: req)
        try validate(response: response, data: data)
        return try JSONDecoder().decode(ProcessResponse.self, from: data)
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Błąd HTTP \(http.statusCode)"
            throw NSError(
                domain: "Mamrot.Engine.HTTP",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: msg]
            )
        }
    }

    private func locateEngineDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let envDir = ProcessInfo.processInfo.environment["MAMROT_ENGINE_DIR"] {
            candidates.append(URL(fileURLWithPath: envDir))
        }
        if let infoPath = Bundle.main.object(forInfoDictionaryKey: "MamrotEngineDir") as? String {
            candidates.append(URL(fileURLWithPath: infoPath))
        }

        // Szukaj w górę od lokalizacji pliku wykonywalnego (np. build/Mamrot.app/Contents/MacOS/Mamrot)
        var current = Bundle.main.bundleURL
        for _ in 0..<5 {
            candidates.append(current.appendingPathComponent("engine"))
            current = current.deletingLastPathComponent()
        }

        for dir in candidates {
            let py = dir.appendingPathComponent(".venv/bin/python")
            if fm.isExecutableFile(atPath: py.path) {
                return dir
            }
        }
        return nil
    }

    static func engineLogURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Mamrot/engine.log")
    }
}
