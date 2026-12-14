import Foundation
import Darwin
import MachO
import UIKit

/// 运行环境自检。
/// 命中任意一项就认为环境不可信：清本地 license、要求重新激活。
/// 注意：这只能抬高门槛，不能当成绝对防护；真正的防线在服务端和签名。
enum SecurityCheck {

    private static let jailbreakPaths = [
        "/Applications/Cydia.app",
        "/Applications/Sileo.app",
        "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib",
        "/usr/sbin/sshd",
        "/usr/bin/ssh",
        "/private/var/lib/apt",
        "/private/var/lib/cydia",
        "/var/jb",
        "/var/lib/dpkg/status"
    ]

    private static let suspiciousImages = [
        "Substrate", "Substitute", "ElleKit", "libhooker", "TweakInject",
        "FridaGadget", "frida", "cycript", "SSLKillSwitch", "Liberty"
    ]

    static func isCompromised() -> Bool {
        return isJailbroken()
            || hasInjectedLibrary()
            || isDebuggerAttached()
            || isSignatureBroken()
    }

    // MARK: - 越狱痕迹

    static func isJailbroken() -> Bool {
        if jailbreakPaths.contains(where: { FileManager.default.fileExists(atPath: $0) }) { return true }

        // 沙盒外可写：越狱后常见特征
        let probe = "/private/jb_probe_\(UUID().uuidString)"
        do {
            try "x".write(toFile: probe, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(atPath: probe)
            return true
        } catch { /* 正常情况写不进去 */ }

        // Cydia 的 URL scheme
        if let url = URL(string: "cydia://package/com.example.package"),
           UIApplication.shared.canOpenURL(url) { return true }

        return false
    }

    // MARK: - 动态库注入（重签打补丁最常见的形态）

    static func hasInjectedLibrary() -> Bool {
        if let env = getenv("DYLD_INSERT_LIBRARIES"), String(cString: env).isEmpty == false {
            return true
        }
        let count = _dyld_image_count()
        for i in 0..<count {
            guard let cName = _dyld_get_image_name(i) else { continue }
            let name = String(cString: cName)
            if suspiciousImages.contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                return true
            }
        }
        return false
    }

    // MARK: - 调试器附着

    static func isDebuggerAttached() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let ok = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard ok == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }

    // MARK: - 包体完整性

    /// 重签/改包后 _CodeSignature 往往缺失或被破坏
    static func isSignatureBroken() -> Bool {
        let bundle = Bundle.main.bundleURL
        let resources = bundle.appendingPathComponent("_CodeSignature/CodeResources")
        let provision = bundle.appendingPathComponent("embedded.mobileprovision")
        let hasResources = FileManager.default.fileExists(atPath: resources.path)
        // macOS 或模拟器上可能没有 mobileprovision，这里只做弱判断
        #if targetEnvironment(simulator)
        return false
        #else
        if !hasResources { return true }
        if !FileManager.default.fileExists(atPath: provision.path) { return true }
        return false
        #endif
    }
}
