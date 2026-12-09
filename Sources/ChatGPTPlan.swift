import AppKit
import SwiftUI

enum ChatGPTPlanError: LocalizedError {
    case callback, expired, declined, identity, permission, reconnect, quota, models, network, secureConnection, response

    var errorDescription: String? {
        switch self {
        case .callback: "没能接收浏览器的授权结果，请回到划译重试。"
        case .expired: "登录请求已过期，请重新打开授权页。"
        case .declined: "你取消了 ChatGPT 授权。"
        case .identity: "没能验证 ChatGPT 账号，请重新登录。"
        case .permission: "这个账号尚未授权划译使用订阅额度。请在 ChatGPT 中确认权限和套餐资格。"
        case .reconnect: "ChatGPT 连接已失效，请打开联网设置重新登录。"
        case .quota: "划译的 ChatGPT 用量已达限额，请在 ChatGPT 用量设置中查看。"
        case .models: "这个 ChatGPT 账号暂时没有提供可用于划译的模型。"
        case .network: "暂时连不上 OpenAI，请检查网络后重试。"
        case .secureConnection: "当前网络无法和 OpenAI 建立安全连接。可以先使用免登录翻译。"
        case .response: "ChatGPT 没有返回完整译文，请重试。"
        }
    }
}

@MainActor
final class ChatGPTPlan: ObservableObject {
    static let shared = ChatGPTPlan()
    static let usageURL = URL(string: "https://chatgpt.com/settings/usage")!

    private static let account = "chatgpt-plan-session"
    private static let usageScope = "chatgpt.tokens.use.direct"
    private static let resource = "https://api.openai.com/v1"
    private static let issuer = "https://auth.openai.com"
    private static let registration = "dynamic_agent_client"

    private struct Connection: Codable {
        let clientID: String
        let subject: String
        let email: String?
        var session: Session?
    }

    private struct Session: Codable {
        let accessToken: String
        let refreshToken: String
        let idToken: String
        let scopes: Set<String>
        let expiresAt: Date
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String?
        let idToken: String?
        let tokenType: String
        let scope: String?
        let expiresIn: Double
    }

    private struct EndpointError: Decodable { let error: String? }
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            let slug: String
            let visibility: String?
        }
        let models: [Entry]
    }

    @Published private var connection: Connection?
    @Published private(set) var isConnecting = false
    @Published private(set) var isDisconnecting = false

    private var callback: ChatGPTCallback?
    private var refreshTask: Task<Session, Error>?
    private var model: String?

    var isConnected: Bool {
        !isDisconnecting && connection?.session?.scopes.contains(Self.usageScope) == true
    }

    var email: String? { connection?.email }

    private init() {
        connection = OnlineKeyStore.loadData(account: Self.account).flatMap {
            try? JSONDecoder().decode(Connection.self, from: $0)
        }
    }

    func signIn() async throws -> Bool {
        guard !isConnecting, !isDisconnecting else { throw CancellationError() }
        isConnecting = true
        defer {
            isConnecting = false
            callback?.cancel()
            callback = nil
        }

        if let refreshTask { _ = try? await refreshTask.value }
        try Task.checkCancellation()
        let (_, modelEndpoint) = try await requestData(URLRequest(url: URL(string: Self.resource + "/models")!))
        guard [200, 401].contains(modelEndpoint.statusCode) else { throw ChatGPTPlanError.network }

        let state = try ChatGPTIdentity.randomValue()
        let nonce = try ChatGPTIdentity.randomValue()
        let verifier = try ChatGPTIdentity.randomValue()
        let listener = try ChatGPTCallback(state: state)
        callback = listener
        let port = try await listener.start()
        let redirect = "http://127.0.0.1:\(port)/auth/callback"
        let existing = connection
        let hostID = Self.hostID()
        var parameters = [
            URLQueryItem(name: "client_id", value: existing?.clientID ?? Self.registration),
            URLQueryItem(name: "ext_agent_host_id", value: hostID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "scope", value: "openid profile email offline_access resource.invoke \(Self.usageScope)"),
            URLQueryItem(name: "resource", value: Self.resource),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: ChatGPTIdentity.challenge(verifier))
        ]
        if existing == nil { parameters.append(.init(name: "agent_name_hint", value: "划译")) }
        else if let email = existing?.email { parameters.append(.init(name: "login_hint", value: email)) }

        var authorize = URLComponents(string: Self.issuer + "/api/accounts/authorize")!
        authorize.queryItems = parameters
        guard let url = authorize.url, NSWorkspace.shared.open(url) else { throw ChatGPTPlanError.callback }
        let response = try await listener.authorization()

        let client: String
        if let existing {
            guard response.clientID == nil || response.clientID == existing.clientID else {
                throw ChatGPTPlanError.identity
            }
            client = existing.clientID
        } else {
            guard let issued = response.clientID, issued.hasPrefix("oaiapp_"), issued.count <= 256 else {
                throw ChatGPTPlanError.callback
            }
            client = issued
        }

        let tokens = try await exchange([
            "grant_type": "authorization_code", "client_id": client,
            "code": response.code, "code_verifier": verifier, "redirect_uri": redirect,
            "resource": Self.resource
        ])
        guard let idToken = tokens.idToken else { throw ChatGPTPlanError.identity }
        let claims = try await verify(idToken, client: client, nonce: nonce)
        guard existing == nil || existing?.subject == claims.sub else { throw ChatGPTPlanError.identity }
        let session = try makeSession(tokens, previous: nil, idToken: idToken)
        try Task.checkCancellation()
        try save(.init(clientID: client, subject: claims.sub, email: claims.email, session: session))
        model = nil

        let welcomeKey = "didExplainChatGPTPlan"
        let first = !UserDefaults.standard.bool(forKey: welcomeKey)
        UserDefaults.standard.set(true, forKey: welcomeKey)
        return first
    }

    func cancelSignIn() { callback?.cancel() }

    func disconnect() async throws -> Bool {
        guard !isConnecting, !isDisconnecting else { throw CancellationError() }
        guard var current = connection, let session = current.session else { return true }
        isDisconnecting = true
        defer { isDisconnecting = false }

        var token = session.refreshToken
        // Let an already-running refresh publish its rotating token before revocation.
        if let refreshTask, let replacement = try? await refreshTask.value {
            token = replacement.refreshToken
        }

        var revoked = false
        for attempt in 0..<2 {
            do {
                let request = Self.formRequest(path: "/api/accounts/oauth/revoke", parameters: [
                    "token": token, "token_type_hint": "refresh_token", "client_id": current.clientID
                ])
                let (_, reply) = try await OnlineTranslator.network.data(for: request)
                if let http = reply as? HTTPURLResponse {
                    revoked = http.statusCode == 200
                    if http.statusCode < 500 { break }
                }
            } catch {
                if Task.isCancelled { break }
            }
            if attempt == 0 { try? await Task.sleep(for: .milliseconds(600)) }
        }
        current.session = nil
        connection = current
        model = nil
        try save(current)
        return revoked
    }

    func translate(_ passage: Passage, terms: [PassageTerm]) async throws -> OnlineTranslation {
        let session = try await usableSession()
        try Task.checkCancellation()
        let slug = try await translationModel(token: session.accessToken)
        try Task.checkCancellation()
        guard isConnected else { throw ChatGPTPlanError.reconnect }
        do {
            return try await OnlineTranslator().translateUsingPlan(
                passage, terms: terms, token: session.accessToken, model: slug
            )
        } catch ChatGPTPlanError.reconnect {
            model = nil
            throw ChatGPTPlanError.reconnect
        }
    }

    private func usableSession() async throws -> Session {
        guard isConnected, !isConnecting, let current = connection, let session = current.session else {
            throw ChatGPTPlanError.reconnect
        }
        if session.expiresAt.timeIntervalSinceNow > 75 { return session }
        if let refreshTask { return try await refreshTask.value }

        let pending = Task { try await refresh(current, session: session) }
        refreshTask = pending
        return try await pending.value
    }

    private func refresh(_ current: Connection, session: Session) async throws -> Session {
        defer { refreshTask = nil }
        let tokens = try await exchange([
            "grant_type": "refresh_token", "client_id": current.clientID,
            "refresh_token": session.refreshToken, "resource": Self.resource
        ])
        if let idToken = tokens.idToken {
            let claims = try await verify(idToken, client: current.clientID, nonce: nil)
            guard claims.sub == current.subject else { throw ChatGPTPlanError.identity }
        }
        let fresh = try makeSession(tokens, previous: session, idToken: tokens.idToken ?? session.idToken)
        var update = current
        update.session = fresh
        try save(update)
        return fresh
    }

    private func makeSession(_ tokens: TokenResponse, previous: Session?, idToken: String) throws -> Session {
        let scopes = tokens.scope.map { Set($0.split(separator: " ").map(String.init)) } ?? previous?.scopes ?? []
        guard scopes.contains(Self.usageScope) else { throw ChatGPTPlanError.permission }
        guard tokens.tokenType.lowercased() == "bearer", !tokens.accessToken.isEmpty,
              tokens.expiresIn.isFinite, tokens.expiresIn > 0,
              let refresh = tokens.refreshToken ?? previous?.refreshToken, !refresh.isEmpty else {
            throw ChatGPTPlanError.identity
        }
        return .init(accessToken: tokens.accessToken, refreshToken: refresh, idToken: idToken, scopes: scopes,
                     expiresAt: Date().addingTimeInterval(tokens.expiresIn))
    }

    private func save(_ value: Connection) throws {
        try OnlineKeyStore.saveData(JSONEncoder().encode(value), account: Self.account, label: "划译 · ChatGPT 登录")
        connection = value
    }

    private func exchange(_ parameters: [String: String]) async throws -> TokenResponse {
        let request = Self.formRequest(path: "/api/accounts/oauth/token", parameters: parameters)
        let (data, reply) = try await requestData(request)
        if reply.statusCode == 200 {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let tokens = try? decoder.decode(TokenResponse.self, from: data) else {
                throw ChatGPTPlanError.identity
            }
            return tokens
        }
        let code = (try? JSONDecoder().decode(EndpointError.self, from: data))?.error
        if code == "invalid_grant" || reply.statusCode == 401 { throw ChatGPTPlanError.reconnect }
        if reply.statusCode == 403 { throw ChatGPTPlanError.permission }
        throw ChatGPTPlanError.network
    }

    private func verify(_ idToken: String, client: String, nonce: String?) async throws -> ChatGPTIdentity.Claims {
        let url = URL(string: Self.issuer + "/.well-known/jwks.json")!
        let (keys, reply) = try await requestData(URLRequest(url: url))
        guard reply.statusCode == 200 else { throw ChatGPTPlanError.network }
        return try ChatGPTIdentity.validate(idToken, clientID: client, nonce: nonce, keys: keys)
    }

    private func translationModel(token: String) async throws -> String {
        if let model { return model }
        var request = URLRequest(url: URL(string: Self.resource + "/models")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, reply) = try await requestData(request)
        switch reply.statusCode {
        case 200: break
        case 401: throw ChatGPTPlanError.reconnect
        case 403: throw ChatGPTPlanError.permission
        case 429: throw ChatGPTPlanError.quota
        default: throw ChatGPTPlanError.network
        }
        let available = (try? JSONDecoder().decode(Catalog.self, from: data))?.models
            .filter { $0.visibility == "list" }.map(\.slug) ?? []
        let preferred = ["gpt-6.2-sol", "gpt-6-luna", "gpt-6.1-sol", "gpt-5.4-mini"]
        guard let selected = preferred.first(where: { available.contains($0) }) ?? available.first else {
            throw ChatGPTPlanError.models
        }
        model = selected
        return selected
    }

    private func requestData(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, reply) = try await OnlineTranslator.network.data(for: request)
            guard let http = reply as? HTTPURLResponse else { throw ChatGPTPlanError.network }
            return (data, http)
        } catch let error as URLError where error.code == .secureConnectionFailed {
            try Task.checkCancellation()
            throw ChatGPTPlanError.secureConnection
        } catch {
            try Task.checkCancellation()
            throw ChatGPTPlanError.network
        }
    }

    private static func formRequest(path: String, parameters: [String: String]) -> URLRequest {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed)! }
        var request = URLRequest(url: URL(string: issuer + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(parameters.sorted { $0.key < $1.key }.map { key, value in
            "\(encode(key))=\(encode(value))"
        }.joined(separator: "&").utf8)
        return request
    }

    private static func hostID() -> String {
        let key = "chatGPTPlanHostID"
        let defaults = UserDefaults.standard
        if let current = defaults.string(forKey: key) { return current }
        let generated = "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(generated, forKey: key)
        return generated
    }
}
