import Foundation

/// One index file, version 1 (spec rules/certificate-names.md). Its bytes came over the internet, so every count and
/// length is checked before it is used.
struct IndexFile: Sendable {
    let path: String
    let unpack: CertificateNames.Unpack
    let read: CertificateNames.Read

    private static let header = 28
    /// Names in a block, and blocks in a page.
    private static let full = 1024
    /// Holds the start of most files, and all of a small one's pages.
    private static let firstRead = 65_536
    /// The most a block or a page can unpack to: a key and its lengths, a five-byte issuer, a two-byte day and a
    /// three-byte lifetime for each name.
    private static let partLimit = full * (Key.most + 2 + 5 + 2 + 3)
    private static let tableLimit = 16 << 20
    /// 1,024 blocks of names that don't compress come to a third of this.
    private static let readLimit = 1 << 30

    /// A page or a block: the shortest key that comes after everything before it, and where it is.
    private struct Place {
        var separator: Key
        var bytes: Range<Int>
    }

    func search(_ domain: Key, most: Int) async throws -> Part {
        var start = try await bytes(0..<Self.firstRead, whole: false)
        guard start.count >= Self.header, start.starts(with: Array("CTNI".utf8)), number(start, 4, 2) == 1, number(start, 6, 2) == Self.full else { throw CertificateNames.Fault.damaged }
        let names = number(start, 8, 8), blocks = number(start, 16, 4), issuerBytes = number(start, 20, 4), rootBytes = number(start, 24, 4)
        guard names >= 0, blocks == names / Self.full + (names % Self.full == 0 ? 0 : 1), issuerBytes <= Self.tableLimit, rootBytes <= Self.tableLimit else {
            throw CertificateNames.Fault.damaged
        }
        let rootStart = Self.header + issuerBytes, end = rootStart + rootBytes
        if end > start.count { start = try await bytes(0..<end) }

        var root = Reader(try unpack(start[rootStart..<end], Self.tableLimit))
        var pages: [Place] = [], pageBlocks: [Range<Int>] = []
        var at = end, block = 0, separator = Key(bytes: [])
        for _ in 0..<(blocks + Self.full - 1) / Self.full {
            try root.key(&separator)
            let bytes = try root.length(from: at)
            pages.append(Place(separator: separator, bytes: bytes))
            at = bytes.upperBound
            pageBlocks.append(try root.length(from: block))
            block = pageBlocks[pageBlocks.count - 1].upperBound
        }
        try root.finish()
        // Those are counted from the first block, which follows the last page.
        guard !block.addingReportingOverflow(at).overflow else { throw CertificateNames.Fault.damaged }

        // Two pages hold more blocks than are read, and a domain can start at the end of the first.
        let near = Self.covering(pages, domain)
        guard let first = near.first else { return Part() }
        var places: [Place] = []
        for page in near.prefix(2 + most / Self.full) {
            let range = pages[page].bytes
            let packed = range.upperBound <= start.count ? start[range] : try await bytes(range)[...]
            var table = Reader(try unpack(packed, Self.partLimit))
            var separator = Key(bytes: []), from = at + pageBlocks[page].lowerBound
            for _ in 0..<min(blocks - page * Self.full, Self.full) {
                try table.key(&separator)
                let bytes = try table.length(from: from)
                places.append(Place(separator: separator, bytes: bytes))
                from = bytes.upperBound
            }
            try table.finish()
            // The next page's blocks start where the root says these end.
            guard from == at + pageBlocks[page].upperBound else { throw CertificateNames.Fault.damaged }
        }

        let all = Self.covering(places, domain), chosen = all.prefix(most)
        guard let from = chosen.first, let last = chosen.last else { return Part() }
        var part = Part(cut: chosen.count < all.count ? places[chosen.upperBound].separator : nil)
        let offset = places[from].bytes.lowerBound
        let packed = try await bytes(offset..<places[last].bytes.upperBound)
        let issuers = try unpack(start[Self.header..<rootStart], Self.tableLimit).split(separator: 0x0A, omittingEmptySubsequences: false)
        for i in chosen {
            let range = places[i].bytes
            let raw = try unpack(packed[(range.lowerBound - offset)..<(range.upperBound - offset)], Self.partLimit)
            let count = min(names - (first * Self.full + i) * Self.full, Self.full)
            try Self.names(raw, count: count, of: domain, issuers: issuers, into: &part)
        }
        return part
    }

    /// Reads one block, and keeps the names in `domain`.
    private static func names(_ raw: [UInt8], count: Int, of domain: Key, issuers: [ArraySlice<UInt8>], into part: inout Part) throws {
        var reader = Reader(raw), key = Key(bytes: []), keys: [Key] = []
        for _ in 0..<count {
            try reader.key(&key)
            keys.append(key)
        }
        let lines = try (0..<count).map { _ in try reader.varint() }
        let low = try reader.take(count), high = try reader.take(count)
        for i in 0..<count {
            let lasts = try reader.varint()
            guard keys[i].isIn(domain) else { continue }
            guard lines[i] < issuers.count, lasts <= UInt32.max else { throw CertificateNames.Fault.damaged }
            let issuer = issuers[lines[i]].split(separator: 9, maxSplits: 1, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            let created = Int(low[low.startIndex + i]) | Int(high[high.startIndex + i]) << 8
            part.names.append((keys[i], .init(name: keys[i].name, organization: issuer.first ?? "", issuer: issuer.count > 1 ? issuer[1] : "", created: created, expires: created + lasts)))
        }
        try reader.finish()
    }

    /// The places that can hold `domain` or a name under it.
    private static func covering(_ places: [Place], _ domain: Key) -> Range<Int> {
        let past = Key(bytes: domain.bytes + [2])
        let from = max(0, places.count { $0.separator <= domain } - 1)
        return from..<max(from, places.count { $0.separator < past })
    }

    private func bytes(_ range: Range<Int>, whole: Bool = true) async throws -> [UInt8] {
        guard range.count <= Self.readLimit else { throw CertificateNames.Fault.damaged }
        let data = [UInt8](try await read(path, range))
        guard data.count <= range.count, !whole || data.count == range.count else { throw CertificateNames.Fault.damaged }
        return data
    }

    /// Little-endian. Eight bytes with the top bit set come out negative.
    private func number(_ bytes: [UInt8], _ at: Int, _ size: Int) -> Int {
        bytes[at..<at + size].reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}

/// Reads what a part unpacked to, from front to back.
private struct Reader {
    private let bytes: [UInt8]
    private var at = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count <= bytes.count - at else { throw CertificateNames.Fault.damaged }
        defer { at += count }
        return bytes[at..<at + count]
    }

    /// Seven bits a byte, the low ones first.
    mutating func varint() throws -> Int {
        var n = 0
        for shift in stride(from: 0, to: 56, by: 7) {
            guard at < bytes.count else { break }
            let byte = bytes[at]
            at += 1
            n |= Int(byte & 127) << shift
            if byte < 128 { return n }
        }
        throw CertificateNames.Fault.damaged
    }

    /// Turns `key` from the one before into the next: how many bytes to keep, how many follow, and those.
    mutating func key(_ key: inout Key) throws {
        let lengths = try take(2), kept = Int(lengths[lengths.startIndex]), rest = Int(lengths[lengths.startIndex + 1])
        guard kept <= key.bytes.count, kept + rest <= Key.most else { throw CertificateNames.Fault.damaged }
        key.bytes.removeSubrange(kept...)
        key.bytes += try take(rest)
    }

    mutating func length(from: Int) throws -> Range<Int> {
        let (to, over) = from.addingReportingOverflow(try varint())
        guard !over else { throw CertificateNames.Fault.damaged }
        return from..<to
    }

    func finish() throws {
        guard at == bytes.count else { throw CertificateNames.Fault.damaged }
    }
}
