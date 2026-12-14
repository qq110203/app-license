import Foundation
import CryptoKit

// ============================================================
// 需要你替换的地方：publicKeyBase64
// 跑完 server 端 `npm run init-keys` 后，把终端打印的 base64 粘到这里。
// 这是 32 字节裸 Ed25519 公钥，公开无所谓；私钥永远不进客户端。
// ============================================================
let publicKeyBase64 = "b0McC1yo9bgMPjMrjwVOoWtyBTkclYcBq7X4kqX1/+M="

struct LicensePayload: Codable, Equatable {
    let code: String
    let device: String
    let plan: String
    let iat: Int
    let exp: Int
    let ver: Int
}

enum LicenseToken {

    /// token 结构：<base64url(payloadJSON)>.<base64url(signature)>
    /// 签名覆盖的是 payload 段那段 ASCII 字节，所以验签前不能重新序列化 JSON。
    static func verify(_ token: String) -> LicensePayload? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let payloadB64 = String(parts[0])
        let sigB64 = String(parts[1])

        guard let sigData = Data(base64URLEncoded: sigB64),
              let payloadData = Data(base64URLEncoded: payloadB64),
              let keyData = Data(base64Encoded: publicKeyBase64),
              keyData.count == 32,
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else { return nil }

        guard pub.isValidSignature(sigData, for: Data(payloadB64.utf8)) else { return nil }
        return try? JSONDecoder().decode(LicensePayload.self, from: payloadData)
    }

    static func decodeUnsafe(_ token: String) -> LicensePayload? {
        guard let b64 = token.split(separator: ".").first,
              let data = Data(base64URLEncoded: String(b64)) else { return nil }
        return try? JSONDecoder().decode(LicensePayload.self, from: data)
    }
}

extension Data {
    /// base64url（无 padding）解码，服务端 Node 的 toString('base64url') 对应格式
    init?(base64URLEncoded s: String) {
        var str = s.replacingOccurrences(of: "-", with: "+")
                   .replacingOccurrences(of: "_", with: "/")
        while str.count % 4 != 0 { str += "=" }
        guard let d = Data(base64Encoded: str) else { return nil }
        self = d
    }
}
