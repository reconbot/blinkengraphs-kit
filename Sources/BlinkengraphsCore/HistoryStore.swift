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
    /// the launch counts as one that crashed while loading (iOS ADR 0018).
    public func load() -> [HistoryRecord] {
        breaker.begin()
        var out = (try? Data(contentsOf: archiveFile)).map(HistoryCodec.decode) ?? []
        for (_, url) in segments() {
            if let data = try? Data(contentsOf: url) { out += HistoryCodec.decode(data) }
        }
        return out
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
            let start = now / Self.segment * Self.segment
            if start != segment {
                // A new file defines its keys again.
                segment = start
                raw = HistoryCodec.Writer()
            }
            write(raw.encode(rawRecords), to: rawDirectory.appendingPathComponent("\(start).bin"))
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
    public func loadEpisodes() -> [Episode] {
        (try? Data(contentsOf: episodeFile)).flatMap { try? JSONDecoder().decode([Episode].self, from: $0) } ?? []
    }

    /// Replaces the stored Episodes. They are few, so the whole list is rewritten.
    public func saveEpisodes(_ episodes: [Episode]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(episodes).write(to: episodeFile, options: .atomic)
    }

    private func segments() -> [(Int, URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: rawDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in Int(url.deletingPathExtension().lastPathComponent).map { ($0, url) } }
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
