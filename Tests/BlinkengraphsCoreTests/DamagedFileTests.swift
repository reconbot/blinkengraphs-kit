import Foundation
import Testing
@testable import BlinkengraphsCore

// Files on disk as a crash, a failing disk or a wrong clock might leave them, and Themes from strangers.

private let t0 = 1_800_000_000
private let key = HistoryKey(link: Link(interface: "en0", gateway: "192.168.1.1"), probe: probe("icmp://1.1.1.1"))
private let levels: [History.Level] = [.init(step: 300, rows: 288), .init(step: 3600, rows: 168), .init(step: 86_400, rows: 365)]

/// The same numbers every run.
private struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// All a launch does with what was on disk, then all a graph reads.
private func use(_ records: [HistoryRecord], now: Int = t0) {
    var history = History(levels: levels, rawSeconds: 7200, g: 2)
    history.replay(records)
    _ = history.newestAt
    _ = history.archiveRecords
    history.advance(now: now)
    history.record(key, RawResult(at: now, rttMs: 9))
    history.advance(now: now + 700)
    for (_, archive) in history.archives.flatMap({ $0 }) {
        for row in archive.rows.values {
            for aggregate in Aggregate.allCases { _ = row.value(aggregate) }
            _ = row.sketch.encoded
        }
        _ = archive.merged(into: 86_400)
    }
    #expect(history.archives[0][key]?.rows.values.contains { $0.max >= 9 } == true)
}

private func measured() -> [HistoryRecord] {
    var history = History(levels: levels, rawSeconds: 7200, g: 2)
    for i in 0..<4000 { history.record(key, RawResult(at: t0 - 12_000 + i * 3, rttMs: i % 9 == 0 ? nil : Double(i % 50))) }
    history.add(Pause(begin: Double(t0) - 5000, end: Double(t0) - 4000))
    history.route(at: t0 - 9000, link: key.link)
    history.advance(now: t0)
    return history.takeUnsaved()
}

@Test func historyIsReadWhateverItsBytes() {
    var writer = HistoryCodec.Writer(), random = Random(state: 1)
    let records = measured()
    let good = [UInt8](writer.encode(records.filter(\.isArchive) + records.filter { !$0.isArchive }.prefix(300)))
    #expect(HistoryCodec.decode(Data(good)).count > 300)
    let odd: [UInt8] = [0, 1, 0x7F, 0x80, 0xFF]
    for _ in 0..<400 {
        var bytes = good
        for _ in 0..<Int.random(in: 1...6, using: &random) {
            let i = Int.random(in: 0..<bytes.count, using: &random)
            switch Int.random(in: 0..<4, using: &random) {
            case 0: bytes[i] = odd.randomElement(using: &random)!
            case 1: bytes.replaceSubrange(i..<min(bytes.count, i + 8), with: repeatElement(odd.randomElement(using: &random)!, count: 8))
            case 2: bytes.removeSubrange(i..<min(bytes.count, i + 3))
            default: bytes[i] = .random(in: .min ... .max, using: &random)
            }
        }
        use(HistoryCodec.decode(Data(bytes)))
    }
}

@Test func aRecordNothingCouldHaveMadeIsNotRead() {
    func read(_ record: HistoryRecord) -> [HistoryRecord] {
        var writer = HistoryCodec.Writer()
        return HistoryCodec.decode(writer.encode([record]))
    }
    var sketch = Sketch()
    sketch.add(5)
    let row = { (n: Int, sum: Double, min: Double, max: Double) in
        HistoryRecord.row(level: 0, key: key, m: t0, row: Row(n: n, lost: 0, sum: sum, min: min, max: max, sketch: sketch))
    }
    #expect(read(row(1, 5, 5, 5)).count == 1)
    for bad in [row(2, 5, 5, 5), row(1, .nan, 5, 5), row(1, 5, 9, 5), row(1, 5, 5, .infinity)] { #expect(read(bad).isEmpty) }
    for (begin, end) in [(-1.0, 5.0), (5, 5), (5, 1e300), (.nan, 5)] { #expect(read(.pause(Pause(begin: begin, end: end))).isEmpty) }
    #expect(read(.paused(level: 0, m: t0, seconds: -1)).isEmpty)
    // A count of 2^63, and a gap that long.
    let most = [UInt8](repeating: 0xFF, count: 9) + [1]
    #expect(throws: Sketch.DecodingError.self) { try Sketch(encoded: most) }
    #expect(throws: Sketch.DecodingError.self) { try Sketch(encoded: [0] + most + [1]) }
}

private func withStore(_ body: (URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("damaged-\(UUID().uuidString)/history", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    try await body(dir)
}

@Test func whatAWrongClockWroteIsLeftOut() async throws {
    try await withStore { dir in
        let ahead = t0 + 31_536_000
        await HistoryStore(directory: dir).append([
            .result(key, RawResult(at: t0 - 5, rttMs: 1)), .result(key, RawResult(at: ahead, rttMs: 1)), .mark(at: ahead),
            .written(level: 0, next: ahead),
        ], now: t0)
        #expect(await HistoryStore(directory: dir).load(now: Double(t0)) == [.result(key, RawResult(at: t0 - 5, rttMs: 1))])
        // With the clock at 1970 nothing on disk is to blame.
        #expect(await HistoryStore(directory: dir).load(now: 1000).count == 4)
    }
}

@Test func aPauseSince1970IsWrittenOnlyWhereItIsKept() {
    use([.mark(at: 1000), .result(key, RawResult(at: 1000, rttMs: 1)), .pause(Pause(begin: 1001, end: Double(t0) - 1))])
}

@Test func recordingGoesOnAfterATornFile() async throws {
    try await withStore { dir in
        let first = HistoryRecord.result(key, RawResult(at: t0, rttMs: 1)), second = HistoryRecord.result(key, RawResult(at: t0 + 9, rttMs: 2))
        await HistoryStore(directory: dir).append([first], now: t0)
        let file = dir.appendingPathComponent("raw/\(t0 / 600 * 600).bin")
        try (Data(contentsOf: file) + [3, 0]).write(to: file)
        await HistoryStore(directory: dir).append([second], now: t0 + 9)
        #expect(await HistoryStore(directory: dir).load(now: Double(t0)) == [first, second])
        // A name that isn't a time, or is too long after any.
        try Data().write(to: dir.appendingPathComponent("raw/\(Int.max).bin"))
        await HistoryStore(directory: dir).prune(rawCutoff: 0)
    }
}

@Test func themesFromStrangersAreReadOrRefused() throws {
    let base = try Theme.blinkengraphs(tokens: Spec.file("tokens/blinkengraphs.tokens.json"),
                                       light: Spec.file("tokens/blinkengraphs.light.tokens.json"))
    let good = String(decoding: try Spec.file("tokens/themes/synthwave-84.tokens.json"), as: UTF8.self)
    var random = Random(state: 2), read = 0
    let odd = ["null", "[]", "{}", "-1", "1e400", "1e-400", "99999999999999999999", "true", "\"\"", "\"\\u202e\\u0000\"", "\"#+12345\"",
               "\"\\ud800\"", String(repeating: "[", count: 5000), "\"" + String(repeating: "e\u{301}\u{301}\u{301}", count: 9000) + "\""]
    let lines = good.split(separator: "\n").map(String.init)
    for _ in 0..<1500 {
        var changed = lines
        for _ in 0..<Int.random(in: 1...3, using: &random) {
            let i = Int.random(in: 0..<changed.count, using: &random), new = odd.randomElement(using: &random)!
            if let colon = changed[i].lastIndex(of: ":"), Bool.random(using: &random) {
                changed[i] = String(changed[i][...colon] + new + (changed[i].hasSuffix(",") ? "," : ""))
            } else {
                changed[i] = String(changed[i].map { Int.random(in: 0..<40, using: &random) == 0 ? "\u{FFFD}" : $0 })
            }
        }
        var catalog = ThemeCatalog(base: base, shipped: [])
        guard let theme = try? catalog.add(Data(changed.joined(separator: "\n").utf8)) else { continue }
        read += 1
        #expect(!theme.name.isEmpty && theme.name.unicodeScalars.count <= 60)
        #expect((0.5...4).contains(theme.style.lineWidth) && (0...12).contains(theme.style.glow) && (0...12).contains(theme.style.textGlow) && (0...1).contains(theme.style.crt))
        for set in [Theme.ColorSet.light, .dark] { #expect(theme.colors(set).color("color.severity.crit") != nil) }
    }
    #expect(read > 100)
}

@Test func aThemesNameIsOneShortLine() throws {
    let base = try Theme.blinkengraphs(tokens: Spec.file("tokens/blinkengraphs.tokens.json"),
                                       light: Spec.file("tokens/blinkengraphs.light.tokens.json"))
    func name(_ name: String, id: String = "mine") throws -> String {
        let meta = ["app.blinkengraphs.theme": ["format": 2, "id": id, "name": name] as [String: Any]]
        return try Theme.decode(JSONSerialization.data(withJSONObject: ["$extensions": meta, "dark": [String: Any]()]), over: base).name
    }
    #expect(try name("Solarized Osaka – été") == "Solarized Osaka – été")
    #expect(try name("a\u{202E}b\n\n\tc") == "a b c")
    #expect(try name(String(repeating: "W", count: 5000)).count == 60)
    #expect(try name("Z" + String(repeating: "\u{301}", count: 90)) == "mine")
    #expect(try name("\u{200B}", id: "\u{200B}") == "Unnamed")
    #expect(throws: Theme.Refusal.format) { try Theme.decode(Data(repeating: 0x20, count: 2 << 20), over: base) }
}
