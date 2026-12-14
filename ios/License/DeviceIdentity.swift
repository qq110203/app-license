import Foundation
import CryptoKit
import UIKit

/// 设备指纹。
///
/// 组成：identifierForVendor + Keychain 里持久化的 UUID。
/// 为什么两个都要：
///   - IDFV 会随“同一 vendor 的 app 全部卸载”而变，单用它可以靠卸载重装白嫖；
///   - Keychain UUID 在删除 app 后仍然保留（除非抹机），补上这个洞。
///
/// 对外只暴露 SHA256 哈希，服务端只存哈希，不回传原始值。
enum DeviceIdentity {

    /// Keychain 里的安装标识
    static func installUUID() -> String {
        if let v = KeychainStore.string(forKey: KeychainStore.installUUIDKey) { return v }
        let v = UUID().uuidString
        KeychainStore.set(v, forKey: KeychainStore.installUUIDKey)
        return v
    }

    /// 传给服务端的 64 位小写十六进制指纹
    static func fingerprint() -> String {
        let idfv = UIDevice.current.identifierForVendor?.uuidString ?? "no-idfv"
        let raw = idfv + "|" + installUUID()
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 抹机/换机后指纹会变，用来区分“同设备重装”和“换了台机器”
    static func isSameDevice(_ hash: String) -> Bool {
        fingerprint() == hash
    }
}
