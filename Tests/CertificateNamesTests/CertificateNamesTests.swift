import CertificateNames
import Foundation
import Testing
#if canImport(Glibc)
import Glibc
#endif

private let vectors: URL = {
    let spec = ProcessInfo.processInfo.environment["BLINKENGRAPHS_SPEC"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("spec")
    return spec.appendingPathComponent("vectors/certificate-names")
}()

#if canImport(Compression)
private let unpack = CertificateNames.brotli
#else
/// The system's own library, which curl brings.
private let unpack: CertificateNames.Unpack = { packed, most in
    typealias Decode = @convention(c) (Int, UnsafePointer<UInt8>?, UnsafeMutablePointer<Int>, UnsafeMutablePointer<UInt8>?) -> Int32
    guard let library = dlopen("libbrotlidec.so.1", RTLD_NOW), let symbol = dlsym(library, "BrotliDecoderDecompress") else { fatalError("needs libbrotli1") }
    var out = [UInt8](repeating: 0, count: most), size = most
    let bytes = Array(packed)
    guard unsafeBitCast(symbol, to: Decode.self)(bytes.count, bytes, &size, &out) == 1 else { throw CertificateNames.Fault.damaged }
    return Array(out[..<size])
}
#endif

/// Reads the vectors' index as a server would, and counts what was asked for.
private actor Files {
    private(set) var ranges: [String: [Range<Int>]] = [:]
    private let changed: [String: Data]
    private let folder: URL

    init(_ changed: [String: Data] = [:], in folder: URL = vectors) { (self.changed, self.folder) = (changed, folder) }

    func read(_ path: String, _ range: Range<Int>?) throws -> Data {
        let data = try changed[path] ?? Data(contentsOf: folder.appendingPathComponent(path))
        guard let range else { return data }
        ranges[path, default: []].append(range)
        return data.subdata(in: min(range.lowerBound, data.count)..<min(range.upperBound, data.count))
    }
}

private struct Cases: Decodable {
    struct Name: Decodable { var name, organization, issuer: String; var created, expires: Int }
    struct Expected: Decodable { var names: [Name]?; var count: Int?; var first, last: Name?; var more: Bool }
    struct Case: Decodable { var name, domain: String; var blocks: Int; var expected: Expected }
    var cases: [Case]
}

private func found(_ n: Cases.Name) -> CertificateNames.Name {
    .init(name: n.name, organization: n.organization, issuer: n.issuer, created: n.created, expires: n.expires)
}

@Test(arguments: ["certificate-names", "certificate-names-seen"]) func searchesFindWhatTheSpecExpects(_ name: String) async throws {
    let folder = vectors.deletingLastPathComponent().appendingPathComponent(name)
    let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: folder.appendingPathComponent("search.json"))).cases
    #expect(!cases.isEmpty)
    for c in cases {
        let files = Files(in: folder)
        let answer = try await CertificateNames.search(c.domain, blocks: c.blocks, unpack: unpack) { try await files.read($0, $1) }
        #expect(answer.more == c.expected.more, "\(c.name)")
        if let names = c.expected.names { #expect(answer.names == names.map(found), "\(c.name)") }
        if let count = c.expected.count { #expect(answer.names.count == count, "\(c.name)") }
        if let first = c.expected.first { #expect(answer.names.first == found(first), "\(c.name)") }
        if let last = c.expected.last { #expect(answer.names.last == found(last), "\(c.name)") }
        for (path, ranges) in await files.ranges { #expect(ranges.count <= 4, "\(c.name): \(path)") }
    }
}

@Test func onlyADomainIsAskedAbout() async {
    for name in ["", "com", ".com", "a..com", "*.*.com", "a b.com", "exa\u{1}mple.com", String(repeating: "a", count: 64) + ".com", String(repeating: "a.", count: 127) + "com"] {
        await #expect(throws: CertificateNames.Fault.notADomain, "\(name)") {
            try await CertificateNames.search(name, blocks: 1, unpack: unpack) { _, _ in throw CancellationError() }
        }
    }
}

@Test func aDamagedFileIsRefusedOrReadButNeverStopsTheApp() async throws {
    struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }
    var random = Random(state: 1)
    let list = Data(#"{"indexes":[{"path":"x"}]}"#.utf8)
    let good = try Data(contentsOf: vectors.appendingPathComponent("indexes/recent.ctn"))
    // Taken as it is instead of unpacked, a changed byte gets past Brotli to the readers behind it.
    let plain: CertificateNames.Unpack = { packed, _ in Array(packed) }
    for i in 0..<3000 {
        var bytes = good
        for _ in 0...Int.random(in: 0..<4, using: &random) {
            // Half of them in the header.
            let at = Int.random(in: 0..<(Bool.random(using: &random) ? 28 : bytes.count), using: &random)
            bytes[at] = [0, 1, 127, 128, 255, UInt8.random(in: 0...255, using: &random)].randomElement(using: &random)!
        }
        if i % 5 == 0 { bytes = bytes.prefix(Int.random(in: 0..<bytes.count, using: &random)) }
        let files = Files(["current.json": list, "x": Data(bytes)])
        _ = try? await CertificateNames.search("wide.test", blocks: 2, unpack: i % 2 == 0 ? unpack : plain) { try await files.read($0, $1) }
    }
}

@Test func plainPartsWithAnyNumbersAreRead() async throws {
    // A file whose parts aren't packed, so that each number in it can be anything.
    func file(root: [UInt8], page: [UInt8], names: UInt64 = 1, blocks: UInt32 = 1) -> Data {
        func little<T: FixedWidthInteger>(_ n: T) -> [UInt8] { withUnsafeBytes(of: n.littleEndian, Array.init) }
        return Data(Array("CTNI".utf8) + little(UInt16(1)) + little(UInt16(1024)) + little(names) + little(blocks) + little(UInt32(4)) + little(UInt32(root.count)) + Array("O\tN\n".utf8) + root + page)
    }
    let huge: [UInt8] = [255, 255, 255, 255, 255, 255, 255, 127]
    let list = Data(#"{"indexes":[{"path":"x"}]}"#.utf8)
    let block: [UInt8] = [0, 5] + Array("a\u{1}com".utf8) + [0, 1, 0, 1]
    func search(_ file: Data) async throws -> CertificateNames {
        let files = Files(["current.json": list, "x": file])
        return try await CertificateNames.search("com.a", blocks: 1, unpack: { packed, _ in Array(packed) }) { try await files.read($0, $1) }
    }
    let good = file(root: [0, 0, 3, UInt8(block.count)], page: [0, 0, UInt8(block.count)] + block)
    #expect(try await search(good).names == [.init(name: "com.a", organization: "O", issuer: "N", created: 1, expires: 2)])
    for bad in [file(root: [0, 0] + huge + huge, page: []), file(root: [0, 0, 11] + huge, page: [0, 0] + huge), file(root: [0, 0, 3, 1], page: [0, 0, 1]),
                file(root: [], page: [], names: .max, blocks: .max), file(root: [], page: [], names: 1 << 42, blocks: .max), file(root: [9, 0, 3, 1], page: []), file(root: [0, 0, 3, UInt8(block.count + 1)], page: [0, 0, UInt8(block.count)] + block)] {
        await #expect(throws: CertificateNames.Fault.damaged) { try await search(bad) }
    }
}

@Test func unpackingStopsAtItsLimit() throws {
    let packed = try Data(contentsOf: vectors.appendingPathComponent("indexes/recent.ctn"))
    let issuers = Int(packed[20]) | Int(packed[21]) << 8
    let part = [UInt8](packed)[28..<28 + issuers]
    let whole = try unpack(part, 10_000)
    #expect(String(decoding: whole, as: UTF8.self).contains("Let's Encrypt\tR13\n"))
    #expect(try unpack(part, whole.count) == whole)
    #expect(throws: CertificateNames.Fault.damaged) { try unpack(part, whole.count - 1) }
    #expect(throws: CertificateNames.Fault.damaged) { try unpack(part.dropLast(3), 10_000) }
}

@Test func aNameWithoutItsCertificateHasOnlyTheDayItWasSeen() {
    let seen = CertificateNames.Name(name: "a.example", organization: "", issuer: "", created: 0, expires: 20_560)
    #expect(seen.seen == 20_560)
    #expect(CertificateNames.Name(name: "a.example", organization: "", issuer: "", created: 20_500, expires: 20_560).seen == nil)
}
