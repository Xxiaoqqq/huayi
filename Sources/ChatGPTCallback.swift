import Foundation
import Network

@MainActor
final class ChatGPTCallback {
    private let listener: NWListener
    private let state: String
    private var ready: CheckedContinuation<UInt16, Error>?
    private var callback: CheckedContinuation<Callback, Error>?
    private var result: Result<Callback, Error>?
    private var timeout: Task<Void, Never>?

    struct Callback {
        let code: String
        let clientID: String?
    }

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            listener.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in self?.listenerChanged(status) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self, self.result == nil else { connection.cancel(); return }
                    connection.start(queue: .main)
                    self.read(connection, buffer: Data())
                }
            }
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(ChatGPTPlanError.expired))
            }
            listener.start(queue: .main)
        }
    }

    func authorization() async throws -> Callback {
        try await withCheckedThrowingContinuation { continuation in
            if let result { continuation.resume(with: result) }
            else { callback = continuation }
        }
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func listenerChanged(_ status: NWListener.State) {
        switch status {
        case .ready:
            if let port = listener.port?.rawValue, port != 0 {
                ready?.resume(returning: port)
                ready = nil
            } else {
                finish(.failure(ChatGPTPlanError.callback))
            }
        case .failed, .cancelled:
            finish(.failure(ChatGPTPlanError.callback))
        default: break
        }
    }

    private func finish(_ outcome: Result<Callback, Error>) {
        guard result == nil else { return }
        result = outcome
        timeout?.cancel()
        listener.cancel()
        if let ready {
            if case .failure(let error) = outcome { ready.resume(throwing: error) }
            else { ready.resume(throwing: ChatGPTPlanError.callback) }
            self.ready = nil
        }
        callback?.resume(with: outcome)
        callback = nil
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
            [weak self] chunk, _, ended, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                var data = buffer
                if let chunk { data.append(chunk) }
                if data.count > 16_384 || error != nil || self.result != nil {
                    connection.cancel()
                } else if let boundary = data.range(of: Data("\r\n\r\n".utf8)) {
                    self.handle(connection, header: data.prefix(upTo: boundary.lowerBound))
                } else if ended {
                    connection.cancel()
                } else {
                    self.read(connection, buffer: data)
                }
            }
        }
    }

    private func handle(_ connection: NWConnection, header: Data) {
        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        let expectedHost = "127.0.0.1:\(listener.port?.rawValue ?? 0)"
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }
            .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
        guard request.count == 3, request[0] == "GET", host == expectedHost,
              let parsed = URLComponents(string: String(request[1])), parsed.scheme == nil, parsed.host == nil,
              parsed.path == "/auth/callback", let items = parsed.queryItems else {
            reply(connection, status: "404 Not Found", message: "此页面不适用。")
            return
        }
        func parameter(_ name: String) -> String? {
            let values = items.filter { $0.name == name }
            return values.count == 1 ? values[0].value : nil
        }
        guard parameter("state") == state else {
            reply(connection, status: "400 Bad Request", message: "这个授权链接已失效，请回到划译重试。")
            return
        }
        if let error = parameter("error") {
            reply(connection, status: "200 OK", message: "没有完成授权。请回到划译查看。")
            finish(.failure(error == "access_denied" ? ChatGPTPlanError.declined : ChatGPTPlanError.callback))
        } else if let code = parameter("code"), !code.isEmpty {
            reply(connection, status: "200 OK", message: "可以关闭这个页面，回到划译查看连接结果。")
            finish(.success(.init(code: code, clientID: parameter("client_id"))))
        } else {
            reply(connection, status: "400 Bad Request", message: "授权信息不完整，请回到划译重试。")
            finish(.failure(ChatGPTPlanError.callback))
        }
    }

    private func reply(_ connection: NWConnection, status: String, message: String) {
        let body = Data("<!doctype html><html lang='zh'><meta charset='utf-8'><title>划译</title><p>\(message)</p></html>".utf8)
        var response = Data((
            "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\n" +
            "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        ).utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
