import Foundation

/// The hostnames at and under a domain that public certificates name, each with its newest certificate
/// (spec rules/certificate-names.md).
public struct CertificateNames: Equatable, Sendable {
    public struct Name: Equatable, Sendable {
        public var name: String
        /// Empty where the issuer gives none.
        public var organization: String
        public var issuer: String
        /// Days since 1970-01-01 UTC.
        public var created: Int
        public var expires: Int

        /// The day it was seen, where nothing else is known of its certificate. It hasn't expired.
        public var seen: Int? { created == 0 ? expires : nil }

        public init(name: String, organization: String, issuer: String, created: Int, expires: Int) {
            (self.name, self.organization, self.issuer, self.created, self.expires) = (name, organization, issuer, created, expires)
        }
    }

    /// In the order of their labels from the right, so a name comes before those under it.
    public var names: [Name]
    /// There are names after the last one here.
    public var more: Bool

    public init(names: [Name], more: Bool) {
        (self.names, self.more) = (names, more)
    }

    public enum Fault: Error, Equatable {
        case notADomain
        /// Cut short, altered, or of a version this can't read.
        case damaged
    }

    /// Reads a file of the index: the bytes in `range`, or as many of them as there are; all of it without one.
    public typealias Read = @Sendable (_ path: String, _ range: Range<Int>?) async throws -> Data
    /// Unpacks Brotli, and throws when that makes more bytes than the number given.
    public typealias Unpack = @Sendable (_ bytes: ArraySlice<UInt8>, _ most: Int) throws -> [UInt8]

    /// `blocks` is the most to open in one file: up to 1,024 names in each.
    public static func search(_ domain: String, blocks: Int, unpack: @escaping Unpack = brotli, read: @escaping Read) async throws -> CertificateNames {
        guard let domain = Key(domain) else { throw Fault.notADomain }
        let list = try await read("current.json", nil)
        guard list.count <= listLimit, let current = try? JSONDecoder().decode(Current.self, from: list), current.indexes.count <= fileLimit else { throw Fault.damaged }
        let parts = try await withThrowingTaskGroup(of: Part.self) { group in
            for file in current.indexes {
                group.addTask { try await IndexFile(path: file.path, unpack: unpack, read: read).search(domain, most: max(1, blocks)) }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        // A name past where one file was cut could have a newer certificate in what wasn't read.
        let cut = parts.compactMap(\.cut).min()
        var newest: [Key: Name] = [:]
        for (key, name) in parts.flatMap(\.names) where cut.map({ key < $0 }) ?? true {
            if let old = newest[key], (old.created, old.expires) >= (name.created, name.expires) { continue }
            newest[key] = name
        }
        return CertificateNames(names: newest.sorted { $0.key < $1.key }.map(\.value), more: cut != nil)
    }

    /// Which files to search: every one of them.
    private struct Current: Decodable {
        struct File: Decodable { var path: String }
        var indexes: [File]
    }

    private static let listLimit = 65_536
    private static let fileLimit = 16
}

/// What one file has.
struct Part: Sendable {
    var names: [(Key, CertificateNames.Name)] = []
    /// Where reading stopped short.
    var cut: Key?
}

/// A hostname in lower case with its labels reversed and byte 1 between them, which sorts below every byte of a
/// name: a domain and all under it are one run.
struct Key: Hashable, Comparable, Sendable {
    var bytes: [UInt8]

    init(bytes: [UInt8]) { self.bytes = bytes }

    init?(_ name: String) {
        let name = name.hasSuffix(".") ? name.dropLast() : name[...]
        let labels = name.utf8.split(separator: 0x2E, omittingEmptySubsequences: false)
        guard labels.count > 1, name.utf8.count <= Self.most else { return nil }
        for (i, label) in labels.enumerated() {
            let plain = label.allSatisfy { 0x30...0x39 ~= $0 || 0x41...0x5A ~= $0 || 0x61...0x7A ~= $0 || $0 == 0x2D || $0 == 0x5F }
            guard 1...63 ~= label.count, plain || i == 0 && label.elementsEqual([0x2A]) else { return nil }
        }
        bytes = Array(labels.reversed().joined(separator: [1])).map { 0x41...0x5A ~= $0 ? $0 | 0x20 : $0 }
    }

    static let most = 253

    var name: String { bytes.split(separator: 1, omittingEmptySubsequences: false).reversed().map { String(decoding: $0, as: UTF8.self) }.joined(separator: ".") }

    /// Whether this is `domain` or a name under it.
    func isIn(_ domain: Key) -> Bool {
        bytes.starts(with: domain.bytes) && (bytes.count == domain.bytes.count || bytes[domain.bytes.count] == 1)
    }

    static func < (a: Key, b: Key) -> Bool { a.bytes.lexicographicallyPrecedes(b.bytes) }
}
