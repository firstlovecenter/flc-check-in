import Foundation

enum SupabaseRealtimeClient {
    /// Subscribes to Supabase Realtime `postgres_changes` for the lifetime of the returned Task.
    /// Bursts of database changes are debounced by `debounceMs` before firing `onChange` on MainActor.
    static func subscribe(
        topicSuffix: String,
        postgresChanges: [[String: String]],
        debounceMs: UInt64 = 800,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) -> Task<Void, Never> {
        #if canImport(Darwin)
        return Task.detached(priority: .utility) {
            await runLoop(
                topicSuffix: topicSuffix,
                postgresChanges: postgresChanges,
                debounceMs: debounceMs,
                onChange: onChange
            )
        }
        #else
        return Task {}
        #endif
    }

    #if canImport(Darwin)
    private static func runLoop(
        topicSuffix: String,
        postgresChanges: [[String: String]],
        debounceMs: UInt64,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) async {
        guard AppConfig.isSupabaseConfigured,
              let wsURL = websocketURL()
        else { return }

        var backoffNs: UInt64 = 3_000_000_000
        let topic = "realtime:\(topicSuffix)"
        var debounceTask: Task<Void, Never>?

        defer { debounceTask?.cancel() }

        while !Task.isCancelled {
            let socket = URLSession.shared.webSocketTask(with: wsURL)
            socket.resume()

            var ref = 1
            let joinPayload: [String: Any] = [
                "topic": topic,
                "event": "phx_join",
                "payload": [
                    "config": [
                        "broadcast": ["self": false],
                        "presence": ["key": ""],
                        "postgres_changes": postgresChanges,
                    ],
                ],
                "ref": "\(ref)",
            ]
            ref += 1

            if let data = try? JSONSerialization.data(withJSONObject: joinPayload),
               let text = String(data: data, encoding: .utf8) {
                try? await socket.send(.string(text))
            }

            let heartbeatTask = Task.detached(priority: .utility) {
                var hbRef = 100
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    guard !Task.isCancelled else { break }
                    let hb: [String: Any] = [
                        "topic": "phoenix",
                        "event": "heartbeat",
                        "payload": [String: String](),
                        "ref": "\(hbRef)",
                    ]
                    hbRef += 1
                    if let d = try? JSONSerialization.data(withJSONObject: hb),
                       let t = String(data: d, encoding: .utf8) {
                        do {
                            try await socket.send(.string(t))
                        } catch {
                            break
                        }
                    }
                }
            }

            var connected = true
            while !Task.isCancelled && connected {
                do {
                    let message = try await socket.receive()
                    backoffNs = 3_000_000_000
                    let text: String?
                    switch message {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    guard let text,
                          let rawData = text.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
                          let eventName = obj["event"] as? String
                    else { continue }

                    if eventName == "postgres_changes" {
                        debounceTask?.cancel()
                        debounceTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                            guard !Task.isCancelled else { return }
                            onChange()
                        }
                    }
                } catch {
                    connected = false
                }
            }

            heartbeatTask.cancel()
            socket.cancel(with: .normalClosure, reason: nil)

            if !Task.isCancelled {
                try? await Task.sleep(nanoseconds: backoffNs)
                backoffNs = min(10_000_000_000, backoffNs * 2)
            }
        }
    }

    private static func websocketURL() -> URL? {
        guard var comps = URLComponents(string: AppConfig.supabaseURL) else { return nil }
        comps.scheme = comps.scheme == "http" ? "ws" : "wss"
        comps.path = "/realtime/v1/websocket"
        comps.queryItems = [
            URLQueryItem(name: "apikey", value: AppConfig.supabasePublishableKey),
            URLQueryItem(name: "vsn", value: "1.0.0"),
        ]
        return comps.url
    }
    #endif
}
