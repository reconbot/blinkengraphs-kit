import Foundation

/// The Themes on offer, with the user's own kept as files in a directory of the app's.
public struct ThemeLibrary: Sendable {
    public private(set) var catalog: ThemeCatalog
    /// The user's own Themes, by id.
    public private(set) var added: [String] = []
    /// blinkengraphs and the shipped Themes, without the user's.
    private let shipped: ThemeCatalog
    private let directory: URL

    /// Reads the user's Themes from `directory`, which needn't exist; a file that can't be read is
    /// left out. `shipped` are the files of the spec's `tokens/themes/`.
    public init(base: Theme, shipped files: [Data], directory: URL) {
        shipped = ThemeCatalog(base: base, shipped: files)
        catalog = shipped
        self.directory = directory
        reload()
    }

    /// Keeps a Theme file the user picked, replacing theirs with the same id. One the spec's rules
    /// refuse throws `Theme.Refusal`; whatever it throws, nothing changes.
    @discardableResult
    public mutating func add(_ file: Data) throws -> Theme {
        var checked = catalog
        let theme = try checked.add(file)
        // The id names the file, so it must be a plain file name.
        guard theme.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw Theme.Refusal.format }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try file.write(to: url(theme.id), options: .atomic)
        reload()
        return theme
    }

    /// A setting still naming the removed Theme draws blinkengraphs.
    public mutating func remove(_ id: String) {
        guard added.contains(id) else { return }
        try? FileManager.default.removeItem(at: url(id))
        reload()
    }

    private func url(_ id: String) -> URL { directory.appendingPathComponent("\(id).tokens.json") }

    private mutating func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        catalog = shipped
        added = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Theme.maxBytes else { return nil }
            return (try? Data(contentsOf: url)).flatMap { try? catalog.add($0) }?.id
        }
    }
}
