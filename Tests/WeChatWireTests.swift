import Foundation

/// Offline fixtures only. No client instance, credential store, or network connection.
@main
struct WeChatWireTests {
    private typealias Object = WeChatClient.Object
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)
    private static let login = WeChatLogin(origin: WeChatClient.primary, owner: "test-owner",
                                           token: "unused", since: start, cursor: "previous")
    private static let text = "  夹一张便签 🧺\n#灵感  "

    private struct Failure: Error {
        let line: Int
        init(_ line: Int = #line) { self.line = line }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, line: Int = #line) throws {
        guard try condition() else { throw Failure(line) }
    }

    private static func authorization(_ status: String, _ fields: Object = [:]) throws -> WeChatAuthorization {
        var state = fields
        state["status"] = status
        return try WeChatClient.decodeAuthorization(state, origin: login.origin, since: login.since)
    }

    private static func verifyAuthorization() throws {
        guard case .waiting = try authorization("wait"),
              case .scanned = try authorization("scaned"),
              case .scanned = try authorization("scanned"),
              case .pin = try authorization("need_verifycode"),
              case .pin = try authorization("confirmed_but_need_verifycode"),
              case .expired = try authorization("expired") else { throw Failure() }
        do { _ = try authorization("verify_code_blocked"); throw Failure() } catch WeChatError.pinBlocked {}
        do { _ = try authorization("binded_redirect"); throw Failure() } catch WeChatError.alreadyBound {}
        do { _ = try authorization("unknown"); throw Failure() } catch WeChatError.invalidResponse {}

        let targetHost = "fixture.weixin.qq.com"
        let target = "https://" + targetHost
        guard case .redirect(let origin) = try authorization("scaned_but_redirect", ["redirect_host": targetHost])
            else { throw Failure() }
        try check(origin == target)
        try check(WeChatClient.trustedOrigin("https://FIXTURE.weixin.qq.com:443/") == target)

        let fields = ["ilink_user_id": login.owner, "bot_token": login.token]
        var confirmed = fields
        confirmed["baseurl"] = target + "/"
        guard case .connected(let bound) = try authorization("confirmed", confirmed),
              case .connected(let fallback) = try authorization("confirmed", fields) else { throw Failure() }
        try check(bound.origin == target && bound.owner == login.owner && bound.token == login.token)
        try check(bound.since == start && bound.cursor.isEmpty && fallback.origin == login.origin)
        for missing in fields.keys {
            var incomplete = fields
            incomplete[missing] = nil
            do { _ = try authorization("confirmed", incomplete); throw Failure() } catch WeChatError.invalidResponse {}
        }

        for raw in ["http://" + targetHost, "https://example.invalid", target + ".example.invalid",
                    target + ":8080", target + "/other", target + "?query=1", target + "#fragment",
                    "https://user@" + targetHost] {
            do { _ = try WeChatClient.trustedOrigin(raw); throw Failure() } catch WeChatError.invalidHost {}
            confirmed["baseurl"] = raw
            do { _ = try authorization("confirmed", confirmed); throw Failure() } catch WeChatError.invalidHost {}
        }
        for host in ["example.invalid", targetHost + ".example.invalid", targetHost + "/other"] {
            do {
                _ = try authorization("scaned_but_redirect", ["redirect_host": host])
                throw Failure()
            } catch WeChatError.invalidHost {}
        }
    }

    private static func block(_ content: String) -> Object {
        ["type": 1, "text_item": ["text": content]]
    }

    private static func message(_ fields: Object = [:]) -> Object {
        var msg: Object = ["from_user_id": login.owner, "message_type": 1, "message_state": 2,
                           "create_time_ms": 1_700_000_001_000, "item_list": [block(text)]]
        msg.merge(fields) { _, updated in updated }
        return msg
    }

    private static func decode(_ messages: [Object], as account: WeChatLogin = login) throws -> WeChatBatch {
        // Parse the fixture through Foundation to exercise the wire number and null types.
        let payload: Object = ["msgs": messages, "get_updates_buf": "next"]
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { throw Failure() }
        return try WeChatClient.decodeBatch(object, login: account)
    }

    private static func verifyFiltering() throws {
        let ignored = [
            message(["from_user_id": "another-owner"]), message(["from_user_id": NSNull()]),
            message(["message_type": 2]), message(["message_state": "1"]),
            message(["create_time_ms": "1699999994000"]), message(["item_list": [block(" \n\t")]]),
            message(["item_list": [["type": 2], ["type": 3], ["type": 4]]])
        ]
        let parts: [Object] = [block("第一行"), ["type": 2], block("第二行")]
        let batch = try decode(ignored + [
            message(["message_id": "note-1", "message_type": "1"]),
            message(["message_id": "note-2", "create_time_ms": 1_699_999_996_000, "item_list": parts])
        ])
        try check(batch.letters.map(\.text) == [text, "第一行\n第二行"])
        try check(batch.cursor == "next" && login.cursor == "previous")
        try check(decode(ignored).cursor == "next")
        for empty: Object in [[:], ["msgs": NSNull()], ["msgs": [Object](), "get_updates_buf": ""]] {
            let response = try WeChatClient.decodeBatch(empty, login: login)
            try check(response.letters.isEmpty && response.cursor == login.cursor)
        }
        do {
            _ = try WeChatClient.decodeBatch(["msgs": "malformed", "get_updates_buf": "bad"], login: login)
            throw Failure()
        } catch WeChatError.invalidResponse {}
    }

    private static func verifyReceipts() throws {
        let messages = [
            message(["message_id": 9_007_199_254_740_993]),
            message(["message_id": "9007199254740994"]),
            message(["message_id": "0", "client_id": "9007199254740993"]),
            message(["message_id": 0, "client_id": "", "seq": "9007199254740993"]),
            message(), message(), message(["create_time_ms": 1_700_000_002_000])
        ]
        let ids = try decode(messages).letters.map(\.receipt)
        try check(Set(ids).count == messages.count)
        try check(decode(messages).letters.map(\.receipt) == ids)

        var resumed = login
        resumed.cursor = "after-restart"
        try check(decode(messages, as: resumed).letters.map(\.receipt) == ids)
        let replay = message(["message_id": "9007199254740993", "client_id": "extra", "seq": "17"])
        try check(decode([replay]).letters.first?.receipt == ids.first)
        let other = WeChatLogin(origin: login.origin, owner: "other-owner", token: "unused", since: start)
        let sameID = message(["from_user_id": other.owner, "message_id": "9007199254740993"])
        let received = try decode([sameID], as: other).letters
        try check(received.count == 1 && received[0].receipt != ids.first)

        let undated = message(["create_time_ms": NSNull()])
        let prior = try decode([undated]).letters.first?.receipt
        try check(prior != nil && decode([undated]).letters.first?.receipt == prior)
        try check(decode([undated], as: resumed).letters.first?.receipt != prior)
    }

    static func main() throws {
        do {
            try WeChatClient.validateResponse(["ret": -1, "errcode": -14])
            throw Failure()
        } catch WeChatError.expired {}
        do {
            _ = try decode([message(["item_list": [["type": 1]]])])
            throw Failure()
        } catch WeChatError.invalidResponse {}
        try verifyAuthorization()
        try verifyFiltering()
        try verifyReceipts()
        print("WeChatWireTests passed — QR states, origins, owner, text, replay, fallback and cursor")
    }
}
