import Foundation

extension RFBClient {
    /// Ensures at least `count` unread bytes are buffered.
    func fill(_ count: Int) async throws {
        while buffer.count - cursor < count {
            compactBuffer()
            let chunk = try await transport.receive()
            buffer.append(contentsOf: chunk)
        }
    }

    private func compactBuffer() {
        if cursor == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            cursor = 0
        } else if cursor > 1 << 20 {
            buffer.removeFirst(cursor)
            cursor = 0
        }
    }

    func readU8() async throws -> UInt8 {
        try await fill(1)
        defer { cursor += 1 }
        return buffer[cursor]
    }

    func readU16() async throws -> UInt16 {
        try await fill(2)
        defer { cursor += 2 }
        return UInt16(buffer[cursor]) << 8 | UInt16(buffer[cursor + 1])
    }

    func readU32() async throws -> UInt32 {
        try await fill(4)
        defer { cursor += 4 }
        return UInt32(buffer[cursor]) << 24 | UInt32(buffer[cursor + 1]) << 16
            | UInt32(buffer[cursor + 2]) << 8 | UInt32(buffer[cursor + 3])
    }

    func readS32() async throws -> Int32 {
        Int32(bitPattern: try await readU32())
    }

    func readBytes(_ count: Int) async throws -> [UInt8] {
        guard count > 0 else { return [] }
        try await fill(count)
        defer { cursor += count }
        return Array(buffer[cursor..<(cursor + count)])
    }

    /// Consumes `count` bytes without accumulating them in the buffer.
    func discard(_ count: Int) async throws {
        var remaining = count
        while remaining > 0 {
            if cursor == buffer.count {
                compactBuffer()
                buffer.append(contentsOf: try await transport.receive())
            }
            let available = min(remaining, buffer.count - cursor)
            cursor += available
            remaining -= available
        }
    }

    func skip(_ count: Int) async throws {
        guard count > 0 else { return }
        try await fill(count)
        cursor += count
    }
}
