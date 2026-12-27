import Foundation

/// An HTTP/1.1 reply (RFC 9112) as it arrives, for the `http` and `https` Probes. Anyone on the way can write a
/// plain-HTTP reply, so nothing in one is trusted: not its lengths, and not that it ever ends.
public struct HTTPReply: Equatable, Sendable {
    /// The most kept, headers and all. A portal's page can be large; whether there is one is enough.
    public static let limit = 65_536
    private static let blankLine = Data("\r\n\r\n".utf8), lineEnd = Data("\r\n".utf8)

    /// Whether the headers are all in.
    public private(set) var hasHeaders = false
    /// Nil before the headers are in, or when they don't start with an HTTP status line.
    public private(set) var status: Int?
    private var chunked = false
    private var length: Int?
    private var received = Data()
    private var body = Data()

    public init() {}

    public var isFull: Bool { received.count + body.count >= Self.limit }

    public mutating func append(_ chunk: Data) {
        let chunk = chunk.prefix(Self.limit - received.count - body.count)
        guard !hasHeaders else { return body.append(chunk) }
        // The blank line may straddle two chunks; what came before was searched already.
        let from = max(0, received.count - Self.blankLine.count + 1)
        received.append(chunk)
        guard let end = received.range(of: Self.blankLine, in: from..<received.count) else { return }
        body = Data(received[end.upperBound...])
        received = Data(received[..<end.lowerBound])
        hasHeaders = true
        // "\r\n" is one Character.
        let lines = String(decoding: received, as: UTF8.self).lowercased().split(separator: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        if parts.count > 1, parts[0].hasPrefix("http/") { status = Int(parts[1]) }
        func header(_ name: String) -> String? {
            lines.dropFirst().first { $0.hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        chunked = header("transfer-encoding")?.contains("chunked") == true
        length = header("content-length").flatMap { Int($0) }
    }

    /// Whether the whole body has arrived; without a length, the server closing says so.
    public var isComplete: Bool {
        guard hasHeaders else { return false }
        guard let status else { return true }
        if status == 204 || status == 304 || status < 200 { return true }
        if chunked { return body.suffix(5) == Data("0\r\n\r\n".utf8) }
        return length.map { body.count >= $0 } ?? false
    }

    /// How much of the body arrived, without chunk framing.
    public var bodyBytes: Int {
        guard chunked else { return body.count }
        var total = 0, rest = body[...]
        while let line = rest.range(of: Self.lineEnd) {
            let digits = String(decoding: rest[..<line.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
            guard let size = Int(digits.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let left = rest.endIndex - line.upperBound
            total += min(size, left)
            // Subtracted, since the size may be as large as an Int goes.
            guard size <= left - Self.lineEnd.count else { break }
            rest = rest[(line.upperBound + size + Self.lineEnd.count)...]
        }
        return total
    }
}
