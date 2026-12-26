import SwiftUI
import CoreImage

// Serializing writes also orders disconnect after any in-flight checkpoint.
// Security APIs may wait for the login keychain to be unlocked.
private actor WeChatVault {
    let store: WeChatCredentialStore
    init(_ store: WeChatCredentialStore) { self.store = store }

    func load() throws -> WeChatLogin? {
        guard let data = try store.read() else { return nil }
        let login = try JSONDecoder().decode(WeChatLogin.self, from: data)
        guard !login.owner.isEmpty, !login.token.isEmpty else { throw WeChatError.expired }
        _ = try WeChatClient.trustedOrigin(login.origin)
        return login
    }

    func save(_ login: WeChatLogin) throws {
        try Task.checkCancellation()
        try store.save(JSONEncoder().encode(login))
    }

    func remove() throws { try store.remove() }
}

@MainActor
final class WeChatConnection: ObservableObject {
    enum Phase: Equatable {
        case idle, requesting, scan, scanned, pin, saving, online, retrying, failed, disconnectedPendingRemoval, disconnecting
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var qr: CGImage?
    @Published private(set) var detail = ""
    @Published private(set) var lastReceived: Date?
    @Published private(set) var enabled: Bool
    @Published var pin = ""
    var onLetter: ((WeChatLetter) throws -> Bool)?
    @Published private(set) var needsPairing = false
    private static let removingKey = "wechatRemovalPending"
    private let defaults: UserDefaults
    private static let enabledKey = "wechatReceiveEnabled"
    private let channel: WeChatChannel
    private let vault: WeChatVault
    private var task: Task<Void, Never>?
    private var submittedPIN: String?

    init(defaults: UserDefaults, channel: WeChatChannel = WeChatClient(),
         credentials: WeChatCredentialStore = WeChatKeychain()) {
        self.defaults = defaults
        self.channel = channel
        vault = WeChatVault(credentials)
        let pending = defaults.bool(forKey: Self.removingKey)
        enabled = !pending && defaults.bool(forKey: Self.enabledKey)
        if pending { showPendingRemoval() }
    }

    var isPairing: Bool { [.requesting, .scan, .scanned, .pin].contains(phase) }
    var pinValid: Bool { (1...16).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber } }

    func confirmPIN() {
        guard phase == .pin, pinValid else { return }
        submittedPIN = pin
        pin = ""
        detail = ""
        phase = .scanned
    }

    private func clearPrompt() {
        qr = nil
        pin = ""
        submittedPIN = nil
        detail = ""
    }

    private func stop() {
        task?.cancel()
        task = nil
        clearPrompt()
    }

    func cancelPairing() {
        guard isPairing else { return }
        stop()
        phase = .idle
    }

    // Cancelling an unfinished QR never signs out a completed connection.
    func connect() {
        guard !enabled, phase == .idle || phase == .failed || isPairing else { return }
        stop()
        needsPairing = false
        phase = .requesting
        task = Task {
            do {
                let login = try await pair()
                try Task.checkCancellation()
                clearPrompt()
                phase = .saving
                try await vault.save(login)
                try Task.checkCancellation()
                setEnabled(true)
                try await listen(login)
            } catch { fail(error) }
        }
    }

    func resume() {
        guard enabled, phase != .disconnecting, phase != .saving else { return }
        stop()
        phase = .saving
        task = Task {
            do {
                let saved = try await vault.load()
                try Task.checkCancellation()
                guard let saved else {
                    setEnabled(false)
                    throw WeChatError.expired
                }
                try await listen(saved)
            } catch { fail(error) }
        }
    }

    func didWake() {
        if phase == .online || phase == .retrying { resume() }
    }

    private func showPendingRemoval() {
        detail = "收件已停止。请允许访问钥匙串，再次清除本机凭证。"
        phase = .disconnectedPendingRemoval
    }

    func disconnect(reconnect: Bool = false) {
        guard (enabled || phase == .disconnectedPendingRemoval), phase != .disconnecting else { return }
        stop()
        lastReceived = nil
        phase = .disconnecting
        // Even if keychain access is denied, do not reconnect on next launch.
        defaults.set(true, forKey: Self.removingKey)
        setEnabled(false)
        task = Task {
            do {
                try await vault.remove()
                defaults.removeObject(forKey: Self.removingKey)
                phase = .idle
                if reconnect { connect() }
            } catch { showPendingRemoval() }
        }
    }

    private func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        clearPrompt()
        // A raw URLSession error can include the pairing secret in its URL.
        if let e = error as? WeChatError {
            if case .expired = e { needsPairing = true }
            detail = e.description
        }
        else if error is URLError { detail = "暂时连不上微信，请检查网络后重试。" }
        else { detail = "无法读取或保存连接，请检查登录钥匙串的访问权限。" }
        phase = .failed
    }

    private func pair() async throws -> WeChatLogin {
        let since = Date()
        for attempt in 1...3 {
            try Task.checkCancellation()
            let code = try await channel.requestCode()
            try Task.checkCancellation()
            qr = try Self.render(code.content)
            detail = attempt == 1 ? "" : "二维码已刷新，请扫描新码"
            phase = .scan
            var origin = WeChatClient.primary
            var verification: String?
            let until = Date().addingTimeInterval(300)
            var failures = 0
            polling: while Date() < until {
                try Task.checkCancellation()
                let state: WeChatAuthorization
                do {
                    state = try await channel.check(code.key, at: origin, pin: verification, since: since)
                } catch let e as URLError where e.code == .timedOut { continue }
                catch is URLError where failures < 3 {
                    failures += 1
                    try await Task.sleep(for: .seconds(2))
                    continue
                }
                try Task.checkCancellation()
                failures = 0
                switch state {
                case .waiting: break
                case .scanned, .redirect:
                    if case let .redirect(address) = state { origin = address }
                    verification = nil
                    clearPrompt()
                    phase = .scanned
                case .pin:
                    qr = nil
                    detail = verification == nil ? "" : "请核对手机上显示的数字"
                    phase = .pin
                    while submittedPIN == nil && Date() < until {
                        try await Task.sleep(for: .milliseconds(120))
                    }
                    verification = submittedPIN
                    submittedPIN = nil
                    continue
                case .expired: break polling
                case .connected(let login): return login
                }
                try await Task.sleep(for: .milliseconds(600))
            }
            clearPrompt()
            phase = .requesting
        }
        throw WeChatError.expired
    }

    private func listen(_ initial: WeChatLogin) async throws {
        var login = initial
        var delay = 2
        var timeouts = 0
        phase = .online
        while !Task.isCancelled {
            let batch: WeChatBatch
            do {
                batch = try await channel.next(login)
            } catch let error as URLError where error.code == .timedOut && timeouts == 0 {
                timeouts += 1
                continue
            } catch {
                try Task.checkCancellation()
                switch error {
                case is URLError, WeChatError.server: break
                case let WeChatError.http(status) where status == 429 || status >= 500: break
                default: throw error
                }
                phase = .retrying
                detail = "网络或微信服务暂不可用，\(delay) 秒后重试。"
                try await Task.sleep(for: .seconds(delay))
                delay = min(60, delay * 2)
                continue
            }
            try Task.checkCancellation()
            delay = 2
            timeouts = 0
            if phase != .online { phase = .online; detail = "" }
            do {
                for letter in batch.letters {
                    guard let onLetter else { throw WeChatError.invalidResponse }
                    if try onLetter(letter) { lastReceived = Date() }
                }
            } catch {
                detail = "便签没有全部保存。请检查本机存储空间，然后重试。"
                phase = .failed
                return
            }
            // Persist the next cursor only after every note has committed.
            // If interrupted in between, SQLite rejects replayed receipts.
            if batch.cursor != login.cursor {
                login.cursor = batch.cursor
                try await vault.save(login)
            }
            try await Task.sleep(for: .milliseconds(350))
        }
    }

    private static func render(_ payload: String) throws -> CGImage {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw WeChatError.invalidResponse }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let result = filter.outputImage else { throw WeChatError.invalidResponse }
        let bounds = result.extent.insetBy(dx: -4, dy: -4)
        let image = result.composited(over: CIImage(color: .white).cropped(to: bounds))
        let scale = max(2, floor(750 / bounds.width))
        let pixels = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(pixels, from: pixels.extent) else {
            throw WeChatError.invalidResponse
        }
        return cg
    }
}
