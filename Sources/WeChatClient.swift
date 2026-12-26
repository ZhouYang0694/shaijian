// Receive-only client for the documented iLink wire format.
// https://github.com/Tencent/openclaw-weixin/blob/main/docs/protocol_zh_CN.md
import Foundation
import CryptoKit

struct WeChatLogin: Codable {
    let origin: String
    let owner: String
    let token: String
    let since: Date
    var cursor = ""
}

struct WeChatLetter {
    let text: String
    let receipt: String
}

struct WeChatBatch {
    let letters: [WeChatLetter]
    let cursor: String
}

struct WeChatCode {
    let key: String
    let content: String
}

enum WeChatAuthorization {
    case waiting, scanned, pin, expired, redirect(String)
    case connected(WeChatLogin)
}

protocol WeChatChannel {
    func requestCode() async throws -> WeChatCode
    func check(_ key: String, at origin: String, pin: String?, since: Date) async throws -> WeChatAuthorization
    func next(_ login: WeChatLogin) async throws -> WeChatBatch
}

enum WeChatError: Error {
    case invalidResponse, invalidHost, expired, alreadyBound, pinBlocked
    case server(Int), http(Int)

    var description: String {
        switch self {
        case .invalidResponse: return "微信返回的数据无法识别，请稍后再试。"
        case .invalidHost: return "微信服务地址无法确认，已停止连接。"
        case .expired: return "微信授权已失效，请重新扫码。"
        case .alreadyBound: return "请先在手机微信的 ClawBot 设置里解除旧连接，再重新扫码。"
        case .pinBlocked: return "微信已暂停验证，请稍后重新连接。"
        case .server(let code): return "微信暂时无法处理请求（\(code)）。"
        case .http(let code): return "微信服务返回 HTTP \(code)，请稍后再试。"
        }
    }
}

private final class WeChatRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // Location redirects must never forward a PIN or a bearer token.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class WeChatClient: WeChatChannel {
    typealias Object = [String: Any]
    static let primary = "https://ilinkai.weixin.qq.com"
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForResource = 55
        config.httpAdditionalHeaders = ["User-Agent": "Shaijian/1.4.0"]
        session = URLSession(configuration: config, delegate: WeChatRedirectPolicy(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    static func trustedOrigin(_ raw: String) throws -> String {
        guard let u = URLComponents(string: raw), u.scheme == "https",
              let host = u.host?.lowercased(), host.hasSuffix(".weixin.qq.com"),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              u.user == nil, u.password == nil, u.port == nil || u.port == 443,
              u.query == nil, u.fragment == nil, u.path == "" || u.path == "/" else {
            throw WeChatError.invalidHost
        }
        return "https://" + host
    }

    private enum Endpoint: String {
        case code = "get_bot_qrcode", status = "get_qrcode_status", messages = "getupdates"
    }

    private func call(_ origin: String, _ api: Endpoint, query: [URLQueryItem] = [],
                      body: Object? = nil, token: String? = nil) async throws -> Object {
        let base = try Self.trustedOrigin(origin)
        var parts = URLComponents(string: base + "/ilink/bot/" + api.rawValue)!
        if !query.isEmpty {
            parts.queryItems = query
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw WeChatError.invalidHost }
        var request = URLRequest(url: url, timeoutInterval: api == .code ? 16 : 42)
        request.setValue("bot", forHTTPHeaderField: "iLink-App-Id")
        request.setValue(String(3 << 16), forHTTPHeaderField: "iLink-App-ClientVersion")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("ilink_bot_token", forHTTPHeaderField: "AuthorizationType")
            let uin = Data(String(UInt32.random(in: 0...UInt32.max)).utf8).base64EncodedString()
            request.setValue(uin, forHTTPHeaderField: "X-WECHAT-UIN")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if api == .messages, let token {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw WeChatError.expired }
        guard (200..<300).contains(status) else { throw WeChatError.http(status) }
        guard let result = (try? JSONSerialization.jsonObject(with: data)) as? Object else {
            throw WeChatError.invalidResponse
        }
        try Self.validateResponse(result)
        return result
    }

    static func validateResponse(_ result: Object) throws {
        let errors = ["ret", "errcode"].compactMap { number(result[$0]) }.filter { $0 != 0 }
        if errors.contains(-14) { throw WeChatError.expired }
        if let code = errors.first { throw WeChatError.server(code) }
    }

    func requestCode() async throws -> WeChatCode {
        let result = try await call(Self.primary, .code, query: [.init(name: "bot_type", value: "3")],
                                    body: ["local_token_list": [String]()])
        guard let key = result["qrcode"] as? String, !key.isEmpty,
              let payload = result["qrcode_img_content"] as? String,
              !payload.isEmpty, payload.utf8.count <= 2300 else { throw WeChatError.invalidResponse }
        return WeChatCode(key: key, content: payload)
    }

    func check(_ key: String, at origin: String, pin: String?, since: Date) async throws -> WeChatAuthorization {
        var query: [URLQueryItem] = [.init(name: "qrcode", value: key)]
        if let pin { query.append(.init(name: "verify_code", value: pin)) }
        let state = try await call(origin, .status, query: query)
        return try Self.decodeAuthorization(state, origin: origin, since: since)
    }

    static func decodeAuthorization(_ state: Object, origin: String, since: Date) throws -> WeChatAuthorization {
        switch state["status"] as? String {
        case "wait": return .waiting
        case "scaned", "scanned": return .scanned
        case "need_verifycode", "confirmed_but_need_verifycode": return .pin
        case "scaned_but_redirect":
            guard let host = state["redirect_host"] as? String else { throw WeChatError.invalidHost }
            return .redirect(try trustedOrigin("https://" + host))
        case "verify_code_blocked": throw WeChatError.pinBlocked
        case "binded_redirect": throw WeChatError.alreadyBound
        case "expired": return .expired
        case "confirmed":
            guard let token = state["bot_token"] as? String, !token.isEmpty,
                  let owner = state["ilink_user_id"] as? String, !owner.isEmpty else {
                throw WeChatError.invalidResponse
            }
            let address = (state["baseurl"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? origin
            return .connected(WeChatLogin(origin: try trustedOrigin(address), owner: owner, token: token, since: since))
        default: throw WeChatError.invalidResponse
        }
    }

    func next(_ login: WeChatLogin) async throws -> WeChatBatch {
        let info = ["channel_version": "3.0.0/Shaijian-1.4.0", "bot_agent": "Shaijian/1.4.0"]
        let result = try await call(login.origin, .messages,
                                    body: ["get_updates_buf": login.cursor, "base_info": info], token: login.token)
        return try Self.decodeBatch(result, login: login)
    }

    private static func number(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        return (value as? String).flatMap(Int.init)
    }

    private static func identifier(_ value: Any?) -> String? {
        let id = (value as? String) ?? (value as? NSNumber)?.stringValue
        return id.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
    }

    static func decodeBatch(_ response: Object, login: WeChatLogin) throws -> WeChatBatch {
        var letters: [WeChatLetter] = []
        var occurrences: [String: Int] = [:]
        guard response["msgs"] == nil || response["msgs"] is NSNull || response["msgs"] is [Object] else {
            throw WeChatError.invalidResponse
        }
        for msg in response["msgs"] as? [Object] ?? [] {
            guard number(msg["message_type"]) == 1, number(msg["message_state"]) != 1,
                  msg["from_user_id"] as? String == login.owner, !login.owner.isEmpty else { continue }
            let timestamp = number(msg["create_time_ms"]) ?? 0
            if timestamp > 0 && Double(timestamp) / 1000 < login.since.timeIntervalSince1970 - 5 { continue }
            guard let items = msg["item_list"] as? [Object] else { throw WeChatError.invalidResponse }
            let parts = try items.compactMap { item -> String? in
                guard number(item["type"]) == 1 else { return nil }
                guard let text = (item["text_item"] as? Object)?["text"] as? String else {
                    throw WeChatError.invalidResponse
                }
                return text
            }
            let text = parts.joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            // Scope identities to the account. Only the digest goes into SQLite.
            var key = [login.owner]
            if let id = identifier(msg["message_id"]) { key += ["msg", id] }
            else if let id = identifier(msg["client_id"]) { key += ["client", id] }
            else if let seq = identifier(msg["seq"]) { key += ["seq", seq] }
            else {
                // Keep two identical messages in a single batch distinct even
                // when the server doesn't supply an id or sequence number.
                let stamp = timestamp > 0 ? String(timestamp) : login.cursor
                let group = stamp + "\u{0}" + text
                key += ["fallback", stamp, text, String(occurrences[group, default: 0])]
                occurrences[group, default: 0] += 1
            }
            let hash = SHA256.hash(data: try JSONEncoder().encode(key))
            letters.append(WeChatLetter(text: text, receipt: Data(hash).base64EncodedString()))
        }
        let cursor = (response["get_updates_buf"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return WeChatBatch(letters: letters, cursor: cursor ?? login.cursor)
    }
}
