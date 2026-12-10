import Foundation

/// Minimal arbitrary-precision unsigned integer, sufficient for Diffie-Hellman key agreement.
struct BigUInt: Equatable, Comparable, CustomStringConvertible {
    /// Little-endian 32-bit limbs without trailing zero limbs.
    private(set) var limbs: [UInt32]

    init(_ value: UInt64 = 0) {
        limbs = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
        normalize()
    }

    init(limbs: [UInt32]) {
        self.limbs = limbs
        normalize()
    }

    init(bigEndian bytes: some Collection<UInt8>) {
        var result = [UInt32]()
        result.reserveCapacity(bytes.count / 4 + 1)
        var limb: UInt32 = 0
        var shift: UInt32 = 0
        for byte in bytes.reversed() {
            limb |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                result.append(limb)
                limb = 0
                shift = 0
            }
        }
        if shift > 0 { result.append(limb) }
        self.init(limbs: result)
    }

    init?(hex: String) {
        let digits = hex.filter { !$0.isWhitespace }
        var bytes = [UInt8]()
        var chars = Array(digits)
        if chars.count % 2 == 1 { chars.insert("0", at: 0) }
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        self.init(bigEndian: bytes)
    }

    var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int {
        guard let last = limbs.last else { return 0 }
        return limbs.count * 32 - last.leadingZeroBitCount
    }

    func bit(_ index: Int) -> Bool {
        let limb = index / 32
        guard limb < limbs.count else { return false }
        return limbs[limb] >> UInt32(index % 32) & 1 == 1
    }

    /// Big-endian bytes, left-padded (or truncated from the left) to `count`.
    func bigEndianBytes(count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let limb = i / 4
            guard limb < limbs.count else { break }
            bytes[count - 1 - i] = UInt8(truncatingIfNeeded: limbs[limb] >> UInt32((i % 4) * 8))
        }
        return bytes
    }

    var description: String {
        guard !isZero else { return "0" }
        return bigEndianBytes(count: limbs.count * 4).map { String(format: "%02x", $0) }.joined()
            .replacingOccurrences(of: "^0+", with: "", options: .regularExpression)
    }

    private mutating func normalize() {
        while let last = limbs.last, last == 0 { limbs.removeLast() }
    }

    static func < (lhs: BigUInt, rhs: BigUInt) -> Bool {
        if lhs.limbs.count != rhs.limbs.count { return lhs.limbs.count < rhs.limbs.count }
        for i in stride(from: lhs.limbs.count - 1, through: 0, by: -1) where lhs.limbs[i] != rhs.limbs[i] {
            return lhs.limbs[i] < rhs.limbs[i]
        }
        return false
    }

    static func * (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        guard !lhs.isZero, !rhs.isZero else { return BigUInt() }
        var result = [UInt32](repeating: 0, count: lhs.limbs.count + rhs.limbs.count)
        for i in 0..<lhs.limbs.count {
            var carry: UInt64 = 0
            let a = UInt64(lhs.limbs[i])
            for j in 0..<rhs.limbs.count {
                let t = a * UInt64(rhs.limbs[j]) + UInt64(result[i + j]) + carry
                result[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            result[i + rhs.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: result)
    }

    static func % (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        divide(lhs, by: rhs).remainder
    }

    /// Knuth's Algorithm D (as in Hacker's Delight `divmnu`).
    static func divide(_ u: BigUInt, by v: BigUInt) -> (quotient: BigUInt, remainder: BigUInt) {
        precondition(!v.isZero, "division by zero")
        if u < v { return (BigUInt(), u) }
        let n = v.limbs.count
        let m = u.limbs.count - n
        if n == 1 {
            let d = UInt64(v.limbs[0])
            var q = [UInt32](repeating: 0, count: u.limbs.count)
            var r: UInt64 = 0
            for i in stride(from: u.limbs.count - 1, through: 0, by: -1) {
                let cur = r << 32 | UInt64(u.limbs[i])
                q[i] = UInt32(cur / d)
                r = cur % d
            }
            return (BigUInt(limbs: q), BigUInt(r))
        }
        let b: UInt64 = 1 << 32
        let s = UInt32(v.limbs[n - 1].leadingZeroBitCount)
        var vn = [UInt32](repeating: 0, count: n)
        for i in stride(from: n - 1, to: 0, by: -1) {
            vn[i] = s == 0 ? v.limbs[i] : (v.limbs[i] << s) | (v.limbs[i - 1] >> (32 - s))
        }
        vn[0] = v.limbs[0] << s
        var un = [UInt32](repeating: 0, count: u.limbs.count + 1)
        un[u.limbs.count] = s == 0 ? 0 : u.limbs[u.limbs.count - 1] >> (32 - s)
        for i in stride(from: u.limbs.count - 1, to: 0, by: -1) {
            un[i] = s == 0 ? u.limbs[i] : (u.limbs[i] << s) | (u.limbs[i - 1] >> (32 - s))
        }
        un[0] = u.limbs[0] << s

        var q = [UInt32](repeating: 0, count: m + 1)
        for j in stride(from: m, through: 0, by: -1) {
            let numerator = UInt64(un[j + n]) << 32 | UInt64(un[j + n - 1])
            var qhat = numerator / UInt64(vn[n - 1])
            var rhat = numerator % UInt64(vn[n - 1])
            while qhat >= b || qhat * UInt64(vn[n - 2]) > (rhat << 32 | UInt64(un[j + n - 2])) {
                qhat -= 1
                rhat += UInt64(vn[n - 1])
                if rhat >= b { break }
            }
            var k: Int64 = 0
            for i in 0..<n {
                let p = qhat * UInt64(vn[i])
                let t = Int64(un[i + j]) - k - Int64(p & 0xFFFF_FFFF)
                un[i + j] = UInt32(truncatingIfNeeded: t)
                k = Int64(p >> 32) - (t >> 32)
            }
            let t = Int64(un[j + n]) - k
            un[j + n] = UInt32(truncatingIfNeeded: t)
            q[j] = UInt32(truncatingIfNeeded: qhat)
            if t < 0 {
                q[j] = q[j] &- 1
                var carry: UInt64 = 0
                for i in 0..<n {
                    let sum = UInt64(un[i + j]) + UInt64(vn[i]) + carry
                    un[i + j] = UInt32(truncatingIfNeeded: sum)
                    carry = sum >> 32
                }
                un[j + n] = un[j + n] &+ UInt32(truncatingIfNeeded: carry)
            }
        }
        var r = [UInt32](repeating: 0, count: n)
        for i in 0..<n {
            r[i] = s == 0 ? un[i] : (un[i] >> s) | (un[i + 1] << (32 - s))
        }
        return (BigUInt(limbs: q), BigUInt(limbs: r))
    }

    /// `self ^ exponent mod modulus` by left-to-right square-and-multiply.
    func power(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero)
        var result = BigUInt(1) % modulus
        let base = self % modulus
        for i in stride(from: exponent.bitWidth - 1, through: 0, by: -1) {
            result = (result * result) % modulus
            if exponent.bit(i) { result = (result * base) % modulus }
        }
        return result
    }
}
