import CommonCrypto
import Foundation

/// Classic VNC authentication (security type 2): DES-encrypt a 16 byte challenge.
public enum VNCAuthentication {
    /// Computes the response to `challenge` for `password`.
    public static func response(challenge: [UInt8], password: String) throws -> [UInt8] {
        guard challenge.count == 16 else {
            throw RFBError.protocolViolation("VNC challenge must be 16 bytes")
        }
        // Only the first 8 bytes of the password are used, each bit-reversed (a quirk of the original implementation).
        var key = [UInt8](repeating: 0, count: kCCKeySizeDES)
        for (index, byte) in password.utf8.prefix(8).enumerated() {
            key[index] = reverseBits(byte)
        }
        var output = [UInt8](repeating: 0, count: 16)
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
            key, key.count, nil, challenge, challenge.count, &output, output.count, &moved
        )
        guard status == kCCSuccess, moved == 16 else {
            throw RFBError.authenticationFailed("DES failure (\(status))")
        }
        return output
    }

    static func reverseBits(_ byte: UInt8) -> UInt8 {
        var b = byte
        var result: UInt8 = 0
        for _ in 0..<8 {
            result = (result << 1) | (b & 1)
            b >>= 1
        }
        return result
    }
}
