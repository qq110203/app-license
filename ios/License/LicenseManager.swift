import Foundation
import SwiftUI

// ============================================================
// 需要你替换的地方：baseURL
// ============================================================
let licenseBaseURL = "http://192.168.1.3:8787"   // 测试用：跟电脑同一个 Wi-Fi；正式环境换成 https://你的域名

// 构建标记：界面底部会显示，用来确认手机上跑的是哪一版
let appBuildStamp = "B20261214-03"

@MainActor
final class LicenseManager: ObservableObject {

    enum State: Equatable {
        case checking                 // 启动校验中
        case activated(exp: Date)     // 已激活且未过期
        case grace(exp: Date)         // 已过期但离线宽限期内，可只读/受限使用
        case needsActivation(Reason)  // 需要输入注册码
        case expired                  // 服务端确认过期
        case revoked                  // 被吊销

        enum Reason: String { case none, missing, invalid, deviceMismatch, clockRollback, compromised }
    }

    @Published private(set) var state: State = .checking
    @Published private(set) var plan: String = "free"
    @Published private(set) var expireDate: Date?
    @Published var isWorking = false
    @Published var errorMessage: String?

    /// 关闭后所有收费功能是否可用（只认 .activated / .grace）
    var isUnlocked: Bool {
        switch state {
        case .activated, .grace: return true
        default: return false
        }
    }

    /// 启动硬门禁用的同步判定：本地必须有一份「验签通过 + 设备匹配 + 未过期」的授权。
    /// 不依赖网络、不依赖异步状态机，第一帧就能算出来，没授权只能是 false。
    var hasValidLocalLicense: Bool {
        guard let token = KeychainStore.string(forKey: KeychainStore.licenseTokenKey),
              let payload = LicenseToken.verify(token),
              DeviceIdentity.isSameDevice(payload.device) else { return false }
        return Date(timeIntervalSince1970: TimeInterval(payload.exp)) > Date()
    }

    // ---- 策略参数 ----
    private let graceDays = 7          // 离线宽限天数
    private let renewLeadDays = 3      // 到期前多少天开始静默续期
    private let clockTolerance: TimeInterval = 300

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    // MARK: - 启动校验

    func start() {
        Task { await bootstrap() }
    }

    func bootstrap() async {
        state = .checking
        errorMessage = nil

        if SecurityCheck.isCompromised() {
            wipeLocalLicense()
            state = .needsActivation(.compromised)
            return
        }

        guard let token = KeychainStore.string(forKey: KeychainStore.licenseTokenKey) else {
            state = .needsActivation(.missing)
            return
        }

        guard let payload = LicenseToken.verify(token) else {
            // 签名不对 = 被改过，直接清掉
            wipeLocalLicense()
            state = .needsActivation(.invalid)
            return
        }

        // 1) 设备绑定
        guard DeviceIdentity.isSameDevice(payload.device) else {
            state = .needsActivation(.deviceMismatch)
            return
        }

        // 2) 时钟回拨
        if isClockRolledBack() {
            state = .needsActivation(.clockRollback)
            return
        }

        plan = payload.plan
        expireDate = Date(timeIntervalSince1970: TimeInterval(payload.exp))
        let exp = Date(timeIntervalSince1970: TimeInterval(payload.exp))
        let now = Date()

        if now < exp {
            state = .activated(exp: exp)
            // 临近到期或被吊销时，后台静默续期
            if exp.timeIntervalSince(now) < TimeInterval(renewLeadDays * 86400) {
                await renewSilently()
            }
        } else {
            // 已过期：先问服务端，问不到才给宽限
            let result = await renewSilently()
            if result == .networkFailure, now < exp.addingTimeInterval(TimeInterval(graceDays * 86400)) {
                state = .grace(exp: exp)
            }
        }

        markCheckedNow()
    }

    // MARK: - 激活

    func activate(code raw: String) async {
        let code = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard code.count == 20 else {
            errorMessage = "注册码应为 20 位，请检查是否漏字符"
            return
        }

        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            let body: [String: Any] = [
                "code": code,
                "device": DeviceIdentity.fingerprint(),
                "bundle": Bundle.main.bundleIdentifier ?? "",
                "version": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
            ]
            let resp: ActivateResponse = try await post("/v1/activate", body: body)
            guard let token = resp.token else { throw LicenseError.message(resp.error ?? "激活失败") }

            KeychainStore.set(token, forKey: KeychainStore.licenseTokenKey)
            KeychainStore.set(code, forKey: KeychainStore.lastCodeKey)
            markCheckedNow()
            await bootstrap()
        } catch {
            errorMessage = (error as? LicenseError)?.text ?? "网络异常，请稍后重试"
        }
    }

    // MARK: - 换机

    func requestTransfer() async {
        guard let code = KeychainStore.string(forKey: KeychainStore.lastCodeKey) else {
            state = .needsActivation(.deviceMismatch)
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let body: [String: Any] = ["code": code, "device": DeviceIdentity.fingerprint(), "reason": "self-service"]
            let resp: ActivateResponse = try await post("/v1/transfer", body: body)
            guard let token = resp.token else { throw LicenseError.message(resp.error ?? "换机失败") }
            KeychainStore.set(token, forKey: KeychainStore.licenseTokenKey)
            await bootstrap()
        } catch {
            errorMessage = "换机失败：\((error as? LicenseError)?.text ?? "网络异常")"
        }
    }

    // MARK: - 静默续期

    private enum RenewResult { case ok, expired, revoked, networkFailure }

    @discardableResult
    private func renewSilently() async -> RenewResult {
        guard let code = KeychainStore.string(forKey: KeychainStore.lastCodeKey) else { return .networkFailure }
        do {
            let body: [String: Any] = ["code": code, "device": DeviceIdentity.fingerprint()]
            let resp: ActivateResponse = try await post("/v1/renew", body: body)
            if let token = resp.token {
                KeychainStore.set(token, forKey: KeychainStore.licenseTokenKey)
                markCheckedNow()
                plan = resp.plan ?? plan
                let exp = Date(timeIntervalSince1970: TimeInterval(resp.exp ?? 0))
                expireDate = exp
                state = .activated(exp: exp)
                return .ok
            }
            switch resp.error {
            case "expired":
                state = .expired
                return .expired
            case "code_revoked":
                wipeLocalLicense()
                state = .revoked
                return .revoked
            case "device_mismatch":
                state = .needsActivation(.deviceMismatch)
                return .revoked
            default:
                return .networkFailure
            }
        } catch {
            return .networkFailure
        }
    }

    // MARK: - 辅助

    private struct ActivateResponse: Decodable {
        let ok: Bool?
        let token: String?
        let exp: Int?
        let plan: String?
        let error: String?
    }

    private enum LicenseError: Error {
        case message(String)
        var text: String { if case let .message(s) = self { return s }; return "" }
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        guard let url = URL(string: licenseBaseURL + path) else { throw LicenseError.message("地址配置错误") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func isClockRolledBack() -> Bool {
        guard let s = KeychainStore.string(forKey: KeychainStore.lastCheckKey),
              let last = TimeInterval(s) else { return false }
        return Date().timeIntervalSince1970 < last - clockTolerance
    }

    private func markCheckedNow() {
        let now = Date().timeIntervalSince1970
        let last = TimeInterval(KeychainStore.string(forKey: KeychainStore.lastCheckKey) ?? "0") ?? 0
        KeychainStore.set(String(max(now, last)), forKey: KeychainStore.lastCheckKey)
    }

    private func wipeLocalLicense() {
        KeychainStore.remove(KeychainStore.licenseTokenKey)
        plan = "free"
        expireDate = nil
    }
}
