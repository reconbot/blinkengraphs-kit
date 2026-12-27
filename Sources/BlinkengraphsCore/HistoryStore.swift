import Foundation

/// History on disk, in one directory:
/// - `raw/<start>.bin`: results, marks and route changes, one file per 10 minutes, deleted once
///   Raw no longer keeps them.
/// - `archives.bin`: Pauses, Rows, Paused seconds and written steps, rewritten whole at launch.
/// - `episodes.json`: the Episodes kept (spec rules/episodes.md), rewritten with Raw.
/// Appends with no fsync: a killed process loses nothing the kernel already has (DTS,
/// https://developer.apple.com/forums/thread/763058). Moved from the iOS app so the macOS app
/// keeps History the same way.
public actor HistoryStore {
    public static let segment = 600
    private let directory: URL
    private var raw = HistoryCodec.Writer(), segment: Int?
    private var archives = HistoryCodec.Writer()
    private let breaker: LoadBreaker

    public init(directory: URL, breakerLimit: Int = 2) {
        self.directory = directory
        breaker = LoadBreaker(directory: directory, limit: breakerLimit)
    }

    /// `history` under Application Support, as both apps keep it.
    public static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("history", isDirectory: true)
    }

    private var rawDirectory: URL { directory.appendingPathComponent("raw", isDirectory: true) }
    private var archiveFile: URL { directory.appendingPathComponent("archives.bin") }
    private var episodeFile: URL { directory.appendingPathComponent("episodes.json") }

    /// Every record, Archives first, then Raw in the order it was written. Until `finishLoad()`,
    /// the launch counts as one that crashed while loading (iOS ADR 0018). Raw from after `now` is
    /// left out: a clock that was wrong wrote it (ADR 0014).
    public func load(now: Double = Date().timeIntervalSince1970) -> [HistoryRecord] {
        breaker.begin()
        let latest = Self.latest(now)
        var out = (try? Data(contentsOf: archiveFile)).map(HistoryCodec.decode) ?? []
        for (_, url) in segments() {
            if let data = try? Data(contentsOf: url) { out += HistoryCodec.decode(data) }
        }
        return out.filter { record in
            switch record {
            case .result(_, let result): result.at <= latest
            case .mark(let at), .route(let at, _): at <= latest
            case .pause(let pause): pause.end <= Double(latest)
            // An Archive said to be written up to next year would write nothing until then.
            case .written(_, let next): next <= latest
            case .row, .paused: true
            }
        }
    }

    /// The last second a record can be from. A clock from before November 2023 is itself the wrong one, and
    /// says nothing about what is on disk.
    private static func latest(_ now: Double) -> Int {
        (1_700_000_000..<Double(UInt32.max)).contains(now) ? Int(now) + 3600 : Int(UInt32.max)
    }

    /// Loading, replay and the launch's rewrite all finished without crashing.
    public func finishLoad() {
        breaker.end()
    }

    public func append(_ records: [HistoryRecord], now: Int) {
        guard !records.isEmpty else { return }
        let archive = records.filter(\.isArchive), rawRecords = records.filter { !$0.isArchive }
        if !archive.isEmpty { write(archives.encode(archive), to: archiveFile) }
        if !rawRecords.isEmpty {
            let start = now / Self.segment * Self.segment, file = rawDirectory.appendingPathComponent("\(start).bin")
            if start != segment {
                // A new file defines its keys again.
                segment = start
                raw = HistoryCodec.Writer()
                // One from before this launch may end mid-record, and nothing after that would be read.
                if let old = try? Data(contentsOf: file) { try? raw.encode(HistoryCodec.decode(old)).write(to: file, options: .atomic) }
            }
            write(raw.encode(rawRecords), to: file)
        }
    }

    /// Deletes Raw files whose every record is older than `cutoff`.
    public func prune(rawCutoff cutoff: Int) {
        for (start, url) in segments() where start + Self.segment <= cutoff && start != segment {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Replaces the Archive file with what the Archives now hold, dropping what retention removed.
    public func compact(_ records: [HistoryRecord]) {
        archives = HistoryCodec.Writer()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? archives.encode(records).write(to: archiveFile, options: .atomic)
    }

    /// The Episodes stored; none when the file is missing or damaged.
    public func loadEpisodes(now: Double = Date().timeIntervalSince1970) -> [Episode] {
        let stored = (try? Data(contentsOf: episodeFile)).flatMap { try? JSONDecoder().decode([Episode].self, from: $0) } ?? []
        return stored.filter { $0.start >= 0 && $0.start <= $0.end && $0.end <= Self.latest(now) }
    }

    /// Replaces the stored Episodes. They are few, so the whole list is rewritten.
    public func saveEpisodes(_ episodes: [Episode]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(episodes).write(to: episodeFile, options: .atomic)
    }

    private func segments() -> [(Int, URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: rawDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in UInt32(url.deletingPathExtension().lastPathComponent).map { (Int($0), url) } }
            .sorted { $0.0 < $1.0 }
    }

    private func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
