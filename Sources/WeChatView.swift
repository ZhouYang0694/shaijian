import SwiftUI
private typealias ConnectionState<Value> = SwiftUI.State<Value>

struct WeChatView: View {
    @ObservedObject var connection: WeChatConnection
    @ConnectionState private var confirmingDisconnect = false
    @FocusState private var pinFocused: Bool
    @Environment(\.colorScheme) private var scheme
    static let size = CGSize(width: 438, height: 488)

    private var accent: Color {
        scheme == .dark ? Color(red: 0.38, green: 0.88, blue: 0.70) : Color(red: 0.08, green: 0.46, blue: 0.34)
    }
    private var title: String {
        switch connection.phase {
        case .idle: return "从微信挂一张便签"
        case .requesting: return "正在获取二维码"
        case .scan: return "用手机微信扫一扫"
        case .scanned: return "请在手机上确认连接"
        case .pin: return "填写微信显示的 PIN"
        case .saving: return "正在打开钥匙串"
        case .online: return "微信已连接"
        case .retrying: return "正在恢复收件"
        case .failed, .disconnectedPendingRemoval: return "微信收件已暂停"
        case .disconnecting: return "正在断开连接"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 21, weight: .semibold)).padding(.top, 22)
            Text(hint).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 7)
            ZStack(alignment: .top) {
                Path { p in
                    p.move(to: .init(x: 0, y: 6))
                    p.addQuadCurve(to: .init(x: Self.size.width, y: 6),
                                   control: .init(x: Self.size.width / 2, y: 40))
                }.stroke(.secondary.opacity(0.6), lineWidth: 1)
                sheet
                    .frame(width: 258, height: 252)
                    .background(connection.phase == .scan ? Color.white : Color(nsColor: .controlBackgroundColor),
                                in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.08)))
                    .shadow(color: .black.opacity(0.09), radius: 8, y: 4)
                    .padding(.top, 29)
                Clothespin(open: 0).padding(.top, 10)
            }
            .frame(width: Self.size.width, height: 289).padding(.top, 12)
            Text(connection.detail.isEmpty ? footnote : connection.detail)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineLimit(3)
                .frame(width: 388, height: 54)
            HStack(spacing: 12) { actions }.controlSize(.large)
            Spacer(minLength: 12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: connection.phase) { _, phase in pinFocused = phase == .pin }
        .alert("断开微信连接？", isPresented: $confirmingDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive) { connection.disconnect() }
        } message: {
            Text("将清除这台 Mac 的连接凭证和收件进度。已保存的便签会保留。如需解除微信端的绑定，请在手机上的 ClawBot 设置里操作。")
        }
    }

    private var hint: String {
        switch connection.phase {
        case .idle: return "给微信 ClawBot 发一条文字，绳子上就多一张。"
        case .scan, .requesting: return "请使用自己的微信，扫码后在手机上确认。"
        case .scanned: return "正在等待微信确认，请保留这个窗口。"
        case .pin: return "只在此窗口输入数字，无需发给任何人。"
        case .online: return "直接给 ClawBot 发文字试试，换行和标签都会保留。"
        case .failed, .disconnectedPendingRemoval: return "已保存的便签仍然保留在这台 Mac 上。"
        default: return "晒笺 · 微信 ClawBot"
        }
    }

    private var footnote: String {
        switch connection.phase {
        case .online: return "关掉这个窗口也能收件，请保持晒笺运行、Mac 在线。"
        case .idle: return "凭证保存在本机钥匙串。已有其他 ClawBot 连接时，\n扫码可能替换原来的绑定。"
        case .scan, .scanned, .pin, .requesting: return "请勿分享二维码或 PIN。关闭窗口可取消本次连接。"
        default: return ""
        }
    }

    @ViewBuilder private var sheet: some View {
        switch connection.phase {
        case .scan:
            if let qr = connection.qr {
                Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 230, height: 230).padding(.top, 5)
                    .accessibilityLabel("微信 ClawBot 连接二维码")
            }
        case .idle, .online:
            VStack(spacing: 16) {
                let active = connection.phase == .online
                Image(systemName: active ? "checkmark.bubble.fill" : "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 38, weight: .regular)).foregroundStyle(accent)
                if active {
                    Text("正在接收文字").font(.headline)
                    if let last = connection.lastReceived {
                        Text("最近收件  " + last.formatted(date: .abbreviated, time: .shortened))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("等待下一条便签…").foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 13) {
                        Label("仅接收你发给它的文字", systemImage: "text.alignleft")
                        Label("直接存到本机便签本", systemImage: "internaldrive")
                        Label("不自动回复，不调用 AI", systemImage: "lock")
                    }.font(.system(size: 13)).labelStyle(.titleAndIcon)
                }
            }
        case .pin:
            VStack(spacing: 18) {
                Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(accent)
                SecureField("手机上的 PIN", text: $connection.pin)
                    .textFieldStyle(.roundedBorder).frame(width: 170)
                    .focused($pinFocused).onSubmit { connection.confirmPIN() }
            }
        case .failed, .disconnectedPendingRemoval:
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.bubble").font(.largeTitle).foregroundStyle(.orange)
                Text("暂时无法收件").font(.headline)
            }
        default:
            ProgressView().controlSize(.regular)
        }
    }

    @ViewBuilder private var actions: some View {
        if connection.isPairing {
            Button("取消") { connection.cancelPairing() }.keyboardShortcut(.cancelAction)
            if connection.phase == .scan {
                Button("换一个码") { connection.connect() }
            } else if connection.phase == .pin {
                Button("确认连接") { connection.confirmPIN() }
                    .disabled(!connection.pinValid).keyboardShortcut(.defaultAction)
            }
        } else if connection.phase == .disconnectedPendingRemoval {
            Button("清除本机凭证") { connection.disconnect() }
        } else if connection.enabled && connection.phase != .disconnecting {
            Button("断开连接") { confirmingDisconnect = true }
            if connection.needsPairing {
                Button("重新扫码") { connection.disconnect(reconnect: true) }.keyboardShortcut(.defaultAction)
            } else if connection.phase == .retrying || connection.phase == .failed {
                Button("重试") { connection.resume() }.keyboardShortcut(.defaultAction)
            }
        } else if connection.phase == .idle || connection.phase == .failed {
            Button {
                connection.connect()
            } label: {
                Label("连接微信", systemImage: "qrcode.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .padding(.horizontal, 20).frame(height: 34)
                    .background(accent, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction)
        }
    }
}
