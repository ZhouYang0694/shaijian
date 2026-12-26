import AppKit
import CoreImage

// No login or network traffic. Exercise the real controller with a synthetic
// QR, two identical messages, a repeated delivery and a stale in-flight poll.
final class MemoryCredentials: WeChatCredentialStore {
    private let lock = NSLock()
    private var data: Data?
    private var denyOnce = true
    func read() throws -> Data? { lock.withLock { data } }
    func save(_ data: Data) throws { lock.withLock { self.data = data } }
    func remove() throws {
        try lock.withLock {
            if denyOnce {
                denyOnce = false
                throw URLError(.noPermissionsToReadFile)
            }
            data = nil
        }
    }
    var cursor: String? {
        guard let data = try? read() else { return nil }
        return try? JSONDecoder().decode(WeChatLogin.self, from: data).cursor
    }
}

actor FixtureChannel: WeChatChannel {
    static let payload = "https://example.invalid/shaijian-offline-fixture"
    static let sample = "明天烤一盘肉桂卷\n#周末"
    private var requests = 0
    private var failed = false

    func requestCode() async throws -> WeChatCode {
        requests += 1
        return WeChatCode(key: String(requests), content: Self.payload)
    }

    func check(_ key: String, at origin: String, pin: String?, since: Date) async throws -> WeChatAuthorization {
        if key == "1" {
            // Simulate a response from an old pairing after the window closes.
            try? await Task.sleep(for: .milliseconds(600))
        } else if pin == nil {
            try await Task.sleep(for: .milliseconds(850))
            return .pin
        } else { precondition(pin == "1234") }
        return .connected(WeChatLogin(origin: origin, owner: "fixture", token: "unused", since: since))
    }

    func next(_ login: WeChatLogin) async throws -> WeChatBatch {
        if login.cursor.isEmpty {
            let first = WeChatLetter(text: Self.sample, receipt: "test-receipt-one")
            let second = WeChatLetter(text: Self.sample, receipt: "test-receipt-two")
            return WeChatBatch(letters: [first, first, second], cursor: "first-batch")
        }
        if login.cursor == "first-batch" {
            if !failed {
                failed = true
                throw URLError(.networkConnectionLost)
            }
            return WeChatBatch(letters: [.init(text: "再加一点肉桂", receipt: "test-receipt-three")],
                               cursor: "second-batch")
        }
        precondition(login.cursor == "second-batch")
        try? await Task.sleep(for: .seconds(30))
        return WeChatBatch(letters: [.init(text: "late reply", receipt: "never-insert")], cursor: "too-late")
    }
}

extension Check {
    @MainActor static func checkWeChat(_ app: AppDelegate, _ credentials: MemoryCredentials,
                                      _ defaults: UserDefaults) throws {
        func wait(_ label: String, for condition: () -> Bool) {
            let limit = Date().addingTimeInterval(6)
            while !condition() && Date() < limit { pause(0.04) }
            precondition(condition(), "Timed out: " + label)
        }
        let client = app.weChat
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let item = menu.item(withTitle: "微信连接…")
        precondition(item != nil && item?.state == .off && !client.enabled && client.phase == .idle)
        let count = app.history.notes.count
        precondition(!app.line.revealed)
        app.openWeChat()
        pause(0.42)
        guard let window = app.weChatWindow, let view = window.contentView else { preconditionFailure() }
        try dumpView(view, "wechat-idle")
        client.connect()
        wait("scan", for: { client.phase == .scan })
        precondition(client.qr != nil)
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(),
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let result = detector?.features(in: CIImage(cgImage: client.qr!)).first as? CIQRCodeFeature
        precondition(result?.messageString == FixtureChannel.payload, "QR cannot be read")
        try dumpView(view, "wechat-qr-fixture")
        window.close()
        pause(0.72)
        precondition(client.phase == .idle && client.qr == nil && !client.enabled)
        precondition(credentials.cursor == nil && app.history.notes.count == count)

        app.openWeChat()
        client.connect()
        wait("local PIN", for: { client.phase == .pin })
        client.pin = "----"
        client.confirmPIN()
        precondition(client.phase == .pin)
        client.pin = "1234"
        client.confirmPIN()
        precondition(client.pin.isEmpty)
        wait("saved and advanced", for: { credentials.cursor == "first-batch" })
        precondition(client.enabled && app.history.notes.count == count + 2)
        let added = app.history.notes.prefix(2)
        precondition(added.allSatisfy { $0.text == FixtureChannel.sample && $0.tags == ["周末"] })
        precondition(added.first?.id != added.last?.id && !app.line.revealed)
        window.close()
        wait("connectivity loss", for: { client.phase == .retrying })
        wait("background retry", for: { credentials.cursor == "second-batch" })
        precondition(app.history.notes.count == count + 3 && !app.line.revealed && !window.isVisible)
        precondition(app.line.memos.contains(where: { $0.text == "再加一点肉桂" }))
        app.openWeChat()
        pause(0.55)
        try dumpView(view, "wechat-connected")
        app.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: "微信连接…")?.state == .on)
        client.didWake()
        wait("wake", for: { client.phase == .online })
        pause(0.16)
        precondition(app.history.notes.count == count + 3)
        client.disconnect()
        wait("blocked keychain", for: { client.phase == .disconnectedPendingRemoval })
        let restored = WeChatConnection(defaults: defaults, channel: FixtureChannel(), credentials: credentials)
        restored.resume()
        precondition(!restored.enabled && restored.phase == .disconnectedPendingRemoval)
        restored.disconnect()
        wait("credential removal", for: { restored.phase == .idle })
        precondition(credentials.cursor == nil)
        let saved = try app.store.all()
        precondition(saved.count == count + 3 && !saved.contains(where: { $0.text == "late reply" }))
        window.close()
        print("PASS WeChat menu, QR, cancel, PIN, one note per text, hidden line, retry, wake and disconnect")
    }
}

private struct RecoveryChannel: WeChatChannel {
    func requestCode() async throws -> WeChatCode { preconditionFailure("No interactive pairing on restart") }
    func check(_ key: String, at origin: String, pin: String?, since: Date) async throws -> WeChatAuthorization {
        preconditionFailure("No interactive pairing on restart")
    }
    func next(_ login: WeChatLogin) async throws -> WeChatBatch {
        guard login.cursor == "before" else { throw WeChatError.expired }
        return WeChatBatch(letters: [.init(text: "待重试", receipt: "replay")], cursor: "after")
    }
}

extension Check {
    @MainActor static func checkRecovery() throws {
        let suite = "test.Recovery." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = MemoryCredentials()
        let login = WeChatLogin(origin: WeChatClient.primary, owner: "fixture", token: "unused",
                                since: .now, cursor: "before")
        try keys.save(JSONEncoder().encode(login))
        defaults.set(true, forKey: "wechatReceiveEnabled")
        let client = WeChatConnection(defaults: defaults, channel: RecoveryChannel(), credentials: keys)
        client.onLetter = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        client.resume()
        let deadline = Date().addingTimeInterval(4)
        while client.phase != .failed && Date() < deadline { pause(0.03) }
        precondition(client.phase == .failed && !client.needsPairing && keys.cursor == "before")
        var received: [String] = []
        client.onLetter = { received.append($0.text); return true }
        client.resume()
        while client.phase != .failed && Date() < deadline { pause(0.03) }
        precondition(received == ["待重试"] && keys.cursor == "after")
        precondition(client.needsPairing && client.phase == .failed)
        print("PASS restore, failed writes keep cursor, retry and expired authorization")
    }
}
