import Foundation
import CryptoKit

/// Chrome extension IDs: the first 16 bytes of SHA-256(public key), each hex digit mapped 0-f to a-p.
public enum ChromeExtensionID {
    /// Derives the ID from the manifest's `key` field (base64 DER public key), or nil when absent.
    public static func fromManifest(at manifestURL: URL) -> String? {
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = json["key"] as? String else { return nil }
        return fromPublicKey(base64: key)
    }

    public static func fromPublicKey(base64: String) -> String? {
        let compact = base64.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let der = Data(base64Encoded: compact), !der.isEmpty else { return nil }
        let a = UInt8(ascii: "a")
        let chars = SHA256.hash(data: der).prefix(16).flatMap { [Character(UnicodeScalar(a + ($0 >> 4))), Character(UnicodeScalar(a + ($0 & 0xF)))] }
        return String(chars)
    }
}
