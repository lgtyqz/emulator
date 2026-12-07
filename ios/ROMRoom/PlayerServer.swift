import Foundation
import Network

struct PlayerLaunch: Identifiable {
    let id = UUID()
    let game: Game
    let system: GameSystem
    let rom: URL
    let bios: URL?
}

// A stable loopback origin gives WebKit persistent storage and permits isolated WASM workers.
final class PlayerServer {
    static let shared = PlayerServer()

    private static let playerPolicy = "default-src 'none'; script-src 'self' https://cdn.emulatorjs.org blob: 'wasm-unsafe-eval'; style-src 'self' https://cdn.emulatorjs.org 'unsafe-inline'; connect-src 'self' https://cdn.emulatorjs.org blob:; worker-src 'self' blob:; img-src 'self' data: blob:; font-src data:; media-src blob:; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"
    private static let archiveWorkerPolicy = "default-src 'none'; script-src https://cdn.emulatorjs.org/4.2.3/data/compression/ 'unsafe-eval'"

    private let origin = URL(string: "http://127.0.0.1:41237")!
    private let queue = DispatchQueue(label: "com.romroom.ios.player")
    private var listener: NWListener?
    private var isReady = false
    private var waiters: [(Result<Void, Error>) -> Void] = []
    private var sessions: [UUID: [String: Resource]] = [:]

    private enum Resource {
        case file(URL, String)
        case json(Data)
    }

    func open(_ launch: PlayerLaunch, restartingListener: Bool = false) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if restartingListener && self.isReady {
                    self.stopListening()
                }
                self.start { result in
                    continuation.resume(with: result.flatMap { Result { try self.register(launch) } })
                }
            }
        }
    }

    func close(_ id: UUID) {
        queue.async {
            self.sessions.removeValue(forKey: id)
            if self.sessions.isEmpty && self.waiters.isEmpty {
                self.stopListening()
            }
        }
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
        isReady = false
    }

    private func start(_ completion: @escaping (Result<Void, Error>) -> Void) {
        if isReady {
            completion(.success(()))
            return
        }
        waiters.append(completion)
        guard listener == nil else { return }

        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 41237)
            parameters.requiredInterfaceType = .loopback
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.isReady = true
                    self.finishStarting(.success(()))
                case .waiting(let error), .failed(let error):
                    self.stopListening()
                    self.finishStarting(.failure(error))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        } catch {
            finishStarting(.failure(error))
        }
    }

    private func finishStarting(_ result: Result<Void, Error>) {
        let completions = waiters
        waiters.removeAll()
        for completion in completions { completion(result) }
    }

    private func register(_ launch: PlayerLaunch) throws -> URL {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Player") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let token = launch.id.uuidString
        var resources: [String: Resource] = [
            "index.html": .file(folder.appendingPathComponent("index.html"), "text/html; charset=utf-8"),
            "player.js": .file(folder.appendingPathComponent("player.js"), "text/javascript; charset=utf-8"),
            "player.css": .file(folder.appendingPathComponent("player.css"), "text/css; charset=utf-8"),
            "archive-worker.js": .file(folder.appendingPathComponent("archive-worker.js"), "text/javascript; charset=utf-8")
        ]
        let romPath = "rom/\(launch.game.romFileName)"
        resources[romPath] = .file(launch.rom, "application/octet-stream")

        var config = [
            "system": launch.system.id,
            "gameID": launch.game.id.uuidString,
            "rom": romPath,
            "bios": "",
            "threads": launch.system.needsThreads ? "true" : "false"
        ]
        if let bios = launch.bios, let name = launch.game.bios?.name {
            let path = "bios/\(name)"
            resources[path] = .file(bios, "application/octet-stream")
            config["bios"] = URLComponents.pathEncoding(path)
        }
        config["rom"] = URLComponents.pathEncoding(romPath)
        resources["session.json"] = .json(try JSONEncoder().encode(config))
        sessions[launch.id] = resources
        return origin.appendingPathComponent(token).appendingPathComponent("index.html")
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        // A connection serves a single request. Bound the lifetime of clients that stall.
        queue.asyncAfter(deadline: .now() + 60) { [weak connection] in connection?.cancel() }
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, complete, error in
            var request = buffer
            if let data { request.append(data) }
            if let end = request.range(of: Data("\r\n\r\n".utf8))?.lowerBound {
                self.respond(to: String(decoding: request[..<end], as: UTF8.self), on: connection)
            } else if request.count >= 16_384 || complete || error != nil {
                connection.cancel()
            } else {
                self.receiveRequest(on: connection, buffer: request)
            }
        }
    }

    private func respond(to request: String, on connection: NWConnection) {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }
        guard parts.count == 3, parts[2] == "HTTP/1.1",
              host?.dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:41237",
              parts[0] == "GET" || parts[0] == "HEAD" else {
            sendHeader("400 Bad Request", length: 0, mime: "text/plain", on: connection) { connection.cancel() }
            return
        }
        let path = parts[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let components = path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard components.count == 3, components[0].isEmpty,
              let token = UUID(uuidString: String(components[1])),
              let route = components[2].removingPercentEncoding,
              let resource = sessions[token]?[route] else {
            sendHeader("404 Not Found", length: 0, mime: "text/plain", on: connection) { connection.cancel() }
            return
        }

        let head = parts[0] == "HEAD"
        switch resource {
        case .json(let data):
            sendHeader("200 OK", length: UInt64(data.count), mime: "application/json", on: connection) {
                if head { connection.cancel(); return }
                connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
            }
        case .file(let url, let mime):
            do {
                let file = try FileHandle(forReadingFrom: url)
                let length = try file.seekToEnd()
                try file.seek(toOffset: 0)
                let policy = route == "archive-worker.js" ? Self.archiveWorkerPolicy : Self.playerPolicy
                sendHeader("200 OK", length: length, mime: mime, policy: policy, on: connection) {
                    if head { try? file.close(); connection.cancel(); return }
                    self.sendFile(file, on: connection)
                }
            } catch {
                sendHeader("404 Not Found", length: 0, mime: "text/plain", on: connection) { connection.cancel() }
            }
        }
    }

    private func sendHeader(_ status: String, length: UInt64, mime: String,
                            policy: String = PlayerServer.playerPolicy, on connection: NWConnection,
                            completion: @escaping () -> Void) {
        let lines = [
            "HTTP/1.1 \(status)", "Content-Type: \(mime)", "Content-Length: \(length)", "Connection: close",
            "Cache-Control: no-store", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer",
            "Cross-Origin-Opener-Policy: same-origin", "Cross-Origin-Embedder-Policy: require-corp",
            "Cross-Origin-Resource-Policy: same-origin",
            "Content-Security-Policy: \(policy)",
            "", ""
        ]
        connection.send(content: Data(lines.joined(separator: "\r\n").utf8), completion: .contentProcessed { error in
            if error == nil { completion() } else { connection.cancel() }
        })
    }

    private func sendFile(_ file: FileHandle, on connection: NWConnection) {
        guard let chunk = try? file.read(upToCount: 256 * 1024), !chunk.isEmpty else {
            try? file.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { error in
            if error == nil {
                self.sendFile(file, on: connection)
            } else {
                try? file.close()
                connection.cancel()
            }
        })
    }
}

private extension URLComponents {
    static func pathEncoding(_ path: String) -> String {
        var components = URLComponents()
        components.path = path
        return components.percentEncodedPath
    }
}
