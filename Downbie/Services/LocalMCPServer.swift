import Foundation
import Network
import Observation

@MainActor
@Observable
final class LocalMCPServer {
    static let shared = LocalMCPServer()

    var isRunning = false
    var activePort: UInt16 = 41920
    var lastError: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.leno.Downbie.mcp", qos: .userInitiated)

    private init() {}

    var endpointURLString: String {
        "http://127.0.0.1:\(activePort)/mcp"
    }

    func start(port: UInt16) {
        stop()
        lastError = nil

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            lastError = "無效的連接埠：\(port)"
            return
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.activePort = port
                        self.lastError = nil
                    case .failed(let error):
                        self.isRunning = false
                        self.lastError = error.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            self.lastError = error.localizedDescription
            self.isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, accumulated: Data())
    }

    private nonisolated func receiveHTTPRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            var buffer = accumulated
            if let data {
                buffer.append(data)
            }

            if let parsed = Self.parseHTTPRequest(from: buffer) {
                Task {
                    let responseData = await self.routeHTTPRequest(parsed)
                    self.sendAndClose(connection: connection, data: responseData)
                }
                return
            }

            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receiveHTTPRequest(on: connection, accumulated: buffer)
            }
        }
    }

    private nonisolated func sendAndClose(connection: NWConnection, data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private struct HTTPRequest: Sendable {
        let method: String
        let path: String
        let body: Data
    }

    private nonisolated static func parseHTTPRequest(from data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEndRange = data.range(of: separator) else { return nil }

        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0])
        let path = String(parts[1])

        var contentLength = 0
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                contentLength = Int(value) ?? 0
            }
        }

        let bodyStart = headerEndRange.upperBound
        let availableBodyCount = data.count - bodyStart
        guard availableBodyCount >= contentLength else { return nil }

        let body = Data(data[bodyStart..<(bodyStart + contentLength)])
        return HTTPRequest(method: method, path: path, body: body)
    }

    private nonisolated static func makeHTTPResponse(
        status: String,
        contentType: String = "application/json; charset=utf-8",
        body: Data = Data()
    ) -> Data {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Access-Control-Allow-Origin: *\r
        Connection: close\r
        \r\n
        """
        var response = Data(header.utf8)
        response.append(body)
        return response
    }

    private func routeHTTPRequest(_ request: HTTPRequest) async -> Data {
        if request.method == "GET" && request.path == "/health" {
            let payload = Data("{\"status\":\"ok\",\"server\":\"downbie-mcp\"}".utf8)
            return Self.makeHTTPResponse(status: "200 OK", body: payload)
        }

        guard request.method == "POST" && (request.path == "/mcp" || request.path == "/") else {
            let payload = Data("{\"error\":\"Not Found\"}".utf8)
            return Self.makeHTTPResponse(status: "404 Not Found", body: payload)
        }

        guard let json = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let method = json["method"] as? String else {
            let err = makeJSONRPCError(id: nil, code: -32700, message: "Invalid JSON-RPC request")
            return Self.makeHTTPResponse(status: "400 Bad Request", body: err)
        }

        let requestID = json["id"]
        let params = (json["params"] as? [String: Any]) ?? [:]

        // Notifications do not require a JSON-RPC response body
        if requestID == nil {
            return Self.makeHTTPResponse(status: "202 Accepted")
        }

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "capabilities": [
                    "tools": [:]
                ],
                "serverInfo": [
                    "name": "downbie",
                    "version": "1.0.0"
                ]
            ]
            return Self.makeHTTPResponse(status: "200 OK", body: makeJSONRPCResult(id: requestID, result: result))

        case "tools/list":
            let result: [String: Any] = ["tools": Self.toolDefinitions()]
            return Self.makeHTTPResponse(status: "200 OK", body: makeJSONRPCResult(id: requestID, result: result))

        case "tools/call":
            let toolName = (params["name"] as? String) ?? ""
            let arguments = (params["arguments"] as? [String: Any]) ?? [:]
            let toolResult = await executeTool(name: toolName, arguments: arguments)
            return Self.makeHTTPResponse(status: "200 OK", body: makeJSONRPCResult(id: requestID, result: toolResult))

        default:
            let err = makeJSONRPCError(id: requestID, code: -32601, message: "Method not found: \(method)")
            return Self.makeHTTPResponse(status: "200 OK", body: err)
        }
    }

    private func executeTool(name: String, arguments: [String: Any]) async -> [String: Any] {
        let manager = DownloadManager.shared

        switch name {
        case "downbie_check_url":
            guard let urlString = arguments["url"] as? String, !urlString.isEmpty else {
                return makeToolText("Missing required argument: url", isError: true)
            }
            if !manager.toolStatus.isReadyForDownload {
                await manager.refreshTools()
            }
            guard let ytDlpPath = manager.toolStatus.ytDlp.path else {
                return makeToolText("yt-dlp is not installed on this Mac.", isError: true)
            }
            let info = await VideoSearchService.inspectURL(urlString, ytDlpPath: ytDlpPath)
            var dict: [String: Any] = ["supported": info.supported]
            if let title = info.title { dict["title"] = title }
            if let uploader = info.uploader { dict["uploader"] = uploader }
            if let extractor = info.extractor { dict["extractor"] = extractor }
            if let duration = info.durationSeconds { dict["duration_seconds"] = duration }
            if let maxHeight = info.maxHeight { dict["max_height"] = maxHeight }
            if let err = info.errorMessage { dict["error"] = err }
            return makeToolJSON(dict, isError: !info.supported)

        case "downbie_add_download":
            guard let urlString = arguments["url"] as? String,
                  let url = URL(string: urlString) else {
                return makeToolText("Invalid or missing url argument.", isError: true)
            }
            var options = manager.settings.makeCurrentOptions()
            if let q = arguments["quality"] as? String, let preset = QualityPreset(rawValue: q) {
                options.quality = preset
            }
            if let audio = arguments["audio_format"] as? String, let fmt = AudioFormat(rawValue: audio) {
                options.audioFormat = fmt
            }
            if let sub = arguments["subtitle_mode"] as? String, let subMode = SubtitleMode(rawValue: sub) {
                options.subtitleMode = subMode
            }
            let added = manager.enqueue(urls: [url], customOptions: options)
            return makeToolJSON([
                "queued": added > 0,
                "url": url.absoluteString,
                "quality": options.quality.rawValue
            ])

        case "downbie_list_downloads":
            let rows: [[String: Any]] = manager.items.map { item in
                var entry: [String: Any] = [
                    "id": item.id.uuidString,
                    "title": item.title,
                    "url": item.sourceURL.absoluteString,
                    "page_url": (item.pageURL ?? item.sourceURL).absoluteString,
                    "media_url": (item.mediaURL ?? item.sourceURL).absoluteString,
                    "status": item.status.displayLabel,
                    "progress_percent": Int(item.progress * 100)
                ]
                if !item.speedText.isEmpty { entry["speed"] = item.speedText }
                if !item.etaText.isEmpty { entry["eta"] = item.etaText }
                if let outputPath = item.outputFileURL?.path { entry["output_path"] = outputPath }
                return entry
            }
            return makeToolJSON(["active_count": manager.activeCount, "items": rows])

        case "downbie_list_history":
            let limit = (arguments["limit"] as? Int) ?? 20
            let rows: [[String: Any]] = manager.history.records.prefix(max(1, min(limit, 100))).map { rec in
                var entry: [String: Any] = [
                    "title": rec.title,
                    "url": rec.sourceURL.absoluteString,
                    "page_url": rec.effectivePageURL.absoluteString,
                    "media_url": rec.effectiveMediaURL.absoluteString,
                    "quality": rec.qualityLabel,
                    "completed_at": ISO8601DateFormatter().string(from: rec.completedAt)
                ]
                if let path = rec.outputFilePath { entry["output_path"] = path }
                return entry
            }
            return makeToolJSON(["count": rows.count, "records": rows])

        default:
            return makeToolText("Unknown tool: \(name)", isError: true)
        }
    }

    private func makeToolText(_ text: String, isError: Bool = false) -> [String: Any] {
        [
            "content": [["type": "text", "text": text]],
            "isError": isError
        ]
    }

    private func makeToolJSON(_ object: Any, isError: Bool = false) -> [String: Any] {
        let text: String
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            text = str
        } else {
            text = "{}"
        }
        return makeToolText(text, isError: isError)
    }

    private func makeJSONRPCResult(id: Any?, result: Any) -> Data {
        var payload: [String: Any] = ["jsonrpc": "2.0", "result": result]
        if let id { payload["id"] = id }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
    }

    private func makeJSONRPCError(id: Any?, code: Int, message: String) -> Data {
        var payload: [String: Any] = [
            "jsonrpc": "2.0",
            "error": ["code": code, "message": message]
        ]
        if let id { payload["id"] = id }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "downbie_check_url",
                "description": "Check if a video URL is supported by Downbie and return its title, uploader, duration, and maximum available resolution.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "The webpage or video URL to inspect."]
                    ],
                    "required": ["url"]
                ]
            ],
            [
                "name": "downbie_add_download",
                "description": "Add a video or audio URL to Downbie's download queue.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "The video URL to download."],
                        "quality": [
                            "type": "string",
                            "enum": ["best", "2160", "1080", "720", "audio"],
                            "description": "Optional quality preset."
                        ],
                        "audio_format": [
                            "type": "string",
                            "enum": ["mp3", "m4a", "flac"],
                            "description": "Optional audio format when quality is 'audio'."
                        ],
                        "subtitle_mode": [
                            "type": "string",
                            "enum": ["none", "separateSRT", "embed"],
                            "description": "Optional subtitle download mode."
                        ]
                    ],
                    "required": ["url"]
                ]
            ],
            [
                "name": "downbie_list_downloads",
                "description": "List all active and recent download tasks currently in Downbie's queue.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:]
                ]
            ],
            [
                "name": "downbie_list_history",
                "description": "List previously completed downloads from Downbie's history.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "limit": ["type": "integer", "description": "Maximum number of history records to return (default 20)."]
                    ]
                ]
            ]
        ]
    }
}
