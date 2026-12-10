import CommonCrypto
import CryptoKit
import Foundation

/// Apple Remote Desktop authentication (security type 30), used by macOS Screen Sharing.
///
/// The server sends Diffie-Hellman parameters; the client derives a shared secret, hashes it
/// with MD5 into an AES-128 key and sends its encrypted user name and password.
public enum AppleRemoteDesktopAuthentication {
    public struct Parameters: Sendable, Equatable {
        public var generator: [UInt8]
        public var prime: [UInt8]
        public var serverPublicKey: [UInt8]

        public init(generator: [UInt8], prime: [UInt8], serverPublicKey: [UInt8]) {
            self.generator = generator
            self.prime = prime
            self.serverPublicKey = serverPublicKey
        }
    }

    public struct Response: Sendable, Equatable {
        public var encryptedCredentials: [UInt8]
        public var clientPublicKey: [UInt8]
    }

    /// Computes the client's response. `privateKey` is random unless provided (for tests).
    public static func response(
        to parameters: Parameters,
        username: String,
        password: String,
        privateKey: [UInt8]? = nil
    ) throws -> Response {
        let keyLength = parameters.prime.count
        guard keyLength > 0, keyLength <= maximumKeyLength, parameters.serverPublicKey.count == keyLength else {
            throw RFBError.protocolViolation("invalid ARD key parameters")
        }
        // A 256-bit exponent is plenty for DH and keeps the exponentiation cheap for large primes.
        let secret = privateKey ?? randomBytes(privateKeyLength)
        let pair = try keyPair(generator: parameters.generator, prime: parameters.prime, privateKey: secret)
        let key = try sharedKey(peerPublicKey: parameters.serverPublicKey, prime: parameters.prime, privateKey: secret)
        var credentials = randomBytes(128)
        write(username, into: &credentials, at: 0)
        write(password, into: &credentials, at: 64)
        let encrypted = try aes128ECB(credentials, key: key, operation: CCOperation(kCCEncrypt))
        return Response(encryptedCredentials: encrypted, clientPublicKey: pair.publicKey)
    }

    /// Largest prime accepted from a server (4096 bits).
    public static let maximumKeyLength = 512
    static let privateKeyLength = 32

    /// Diffie-Hellman public key `g^x mod p`, padded to the prime's length.
    public static func keyPair(generator: [UInt8], prime: [UInt8], privateKey: [UInt8]) throws -> (publicKey: [UInt8], privateKey: [UInt8]) {
        let p = BigUInt(bigEndian: prime)
        guard p.bitWidth > 1 else { throw RFBError.protocolViolation("invalid ARD prime") }
        let publicKey = BigUInt(bigEndian: generator).power(BigUInt(bigEndian: privateKey), modulus: p)
        return (publicKey.bigEndianBytes(count: prime.count), privateKey)
    }

    /// AES key derived from the shared secret: `MD5(peer^x mod p)`.
    public static func sharedKey(peerPublicKey: [UInt8], prime: [UInt8], privateKey: [UInt8]) throws -> [UInt8] {
        let p = BigUInt(bigEndian: prime)
        guard p.bitWidth > 1 else { throw RFBError.protocolViolation("invalid ARD prime") }
        let shared = BigUInt(bigEndian: peerPublicKey).power(BigUInt(bigEndian: privateKey), modulus: p)
        return Array(Insecure.MD5.hash(data: shared.bigEndianBytes(count: prime.count)))
    }

    /// Decrypts credentials (used by the demo server).
    public static func decrypt(_ ciphertext: [UInt8], key: [UInt8]) throws -> [UInt8] {
        try aes128ECB(ciphertext, key: key, operation: CCOperation(kCCDecrypt))
    }

    /// Writes a NUL-terminated UTF-8 string (at most 63 bytes, cut on a character boundary) into a 64 byte field.
    static func write(_ string: String, into buffer: inout [UInt8], at offset: Int) {
        var bytes: [UInt8] = []
        for character in string {
            let utf8 = Array(String(character).utf8)
            guard bytes.count + utf8.count <= 63 else { break }
            bytes += utf8
        }
        buffer.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        buffer[offset + bytes.count] = 0
    }

    static func aes128ECB(_ input: [UInt8], key: [UInt8], operation: CCOperation) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        let status = CCCrypt(
            operation, CCAlgorithm(kCCAlgorithmAES128), CCOptions(kCCOptionECBMode),
            key, key.count, nil, input, input.count, &output, output.count, &moved
        )
        guard status == kCCSuccess, moved == input.count else {
            throw RFBError.authenticationFailed("AES failure (\(status))")
        }
        return output
    }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }
}
