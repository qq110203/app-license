import SwiftUI

/// 激活页。接到 App 入口即可，未激活时整片功能都被挡住。
struct ActivationView: View {
    @ObservedObject var manager: LicenseManager
    @State private var input = ""
    @FocusState private var focused: Bool

    private var formatted: String {
        let raw = input.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(20)
        return stride(from: 0, to: raw.count, by: 5).map {
            let s = raw.index(raw.startIndex, offsetBy: $0)
            let e = raw.index(s, offsetBy: min(5, raw.distance(from: s, to: raw.endIndex)))
            return String(raw[s..<e])
        }.joined(separator: "-")
    }

    private var reasonText: String? {
        if case let .needsActivation(reason) = manager.state {
            switch reason {
            case .deviceMismatch: return "这个注册码已绑定其他设备。换过手机可点下方「换机解绑」。"
            case .clockRollback: return "检测到系统时间被调整，请恢复自动时间后重试。"
            case .compromised: return "当前运行环境异常（越狱或调试状态），已清除本地授权，请重新激活。"
            case .invalid: return "本地授权文件校验失败，请重新激活。"
            default: return nil
            }
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.tint)

            Text("输入注册码激活")
                .font(.title2.bold())
            Text("注册码共 20 位，分为 4 组")
                .font(.footnote)
                .foregroundStyle(.secondary)

            TextField("XXXXX-XXXXX-XXXXX-XXXXX", text: $input)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .multilineTextAlignment(.center)
                .font(.system(.title3, design: .monospaced))
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                .focused($focused)
                .onChange(of: input) { newValue in
                    input = newValue.uppercased().filter { $0.isLetter || $0.isNumber }
                }

            if let msg = manager.errorMessage {
                Text(msg).font(.footnote).foregroundStyle(.red)
            } else if let reason = reasonText {
                Text(reason).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }

            Button {
                focused = false
                Task { await manager.activate(code: formatted) }
            } label: {
                HStack {
                    if manager.isWorking { ProgressView().tint(.white) }
                    Text("激活").bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            // 20 位纯数字/字母才放行（不要用带横线的 formatted 长度判断，会差 3 个短横线）
            .disabled(manager.isWorking || input.count != 20)
            .padding(.horizontal, 24)

            if case .needsActivation(.deviceMismatch) = manager.state {
                Button("换机解绑") { Task { await manager.requestTransfer() } }
                    .font(.footnote)
                    .disabled(manager.isWorking)
            }

            Spacer()
            Text("激活需要联网，之后可离线使用 \(7) 天")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 12)
        }
        .padding()
        .onAppear { focused = true }
    }
}

/// 包一层门禁：未解锁时把业务界面替换成激活页，而不是弹窗了事。
struct LicenseGate<Content: View>: View {
    @ObservedObject var manager: LicenseManager
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            switch manager.state {
            case .checking:
                ProgressView("正在校验授权…")
            case .activated(let exp):
                // 双保险：状态说已激活，还要再比一次到期时间，过期一律不放行
                if exp > Date() { content() } else { expiredScreen }
            case .grace(let exp):
                // 宽限期也只给到头后 7 天，超出就锁死
                if Date() < exp.addingTimeInterval(7 * 86400) { content() } else { expiredScreen }
            case .expired:
                expiredScreen
            case .revoked:
                VStack(spacing: 16) {
                    Image(systemName: "xmark.seal").font(.largeTitle).foregroundStyle(.red)
                    Text("授权已失效").font(.title3.bold())
                    Text("该注册码已被停用，请联系客服").foregroundStyle(.secondary)
                }
            case .needsActivation:
                ActivationView(manager: manager)
            }
        }
        .overlay(alignment: .bottom) {
            Text(appBuildStamp)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
        }
        .task { if case .checking = manager.state { manager.start() } }
    }

    private var expiredScreen: some View {
        VStack(spacing: 16) {
            Image(systemName: "clock.badge.exclamationmark").font(.largeTitle)
            Text("授权已到期").font(.title3.bold())
            Text("请续费后重新激活").foregroundStyle(.secondary)
            Button("我已续费，重新校验") { manager.start() }
                .buttonStyle(.borderedProminent)
        }
    }
}

// 用法示例（放在 App 根视图）：
//
// @main
// struct MyApp: App {
//     @StateObject private var license = LicenseManager()
//     var body: some Scene {
//         WindowGroup {
//             LicenseGate(manager: license) { ContentView() }
//         }
//     }
// }
