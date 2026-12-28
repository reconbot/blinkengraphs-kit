// spec tokens/README.md, "Themes": a named set of colors, in a dark Appearance, a light one or
// both, and a Style for how graphs and cards are drawn.
import Foundation

public struct Theme: Sendable, Identifiable, Equatable {
    /// Which of a Theme's color sets is drawn.
    public enum ColorSet: String, Sendable { case light, dark }
    public enum Stroke: String, Sendable { case solid, dashed, dotted }

    /// Applies in both Appearances. Lengths are in points.
    public struct Style: Sendable, Equatable {
        public var lineWidth: Double
        public var fillOpacity: Double
        public var glow: Double
        public var textGlow: Double
        /// How strongly to draw as a picture tube, 0 to 1.
        public var crt: Double
        public var cornerRadius: Double
        public var borderWidth: Double
        public var monospace: Bool
        private var strokes: [String: Stroke]

        /// A Section's graph line: `cpu`, `memory`, `disk`, `network`, `upload` or `latency`.
        public func stroke(_ section: String) -> Stroke { strokes[section] ?? .solid }

        /// Values outside the spec's ranges are clamped to them.
        init(_ t: Tokens) {
            func n(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
                min(max(t.number("style.\(key)") ?? fallback, range.lowerBound), range.upperBound)
            }
            lineWidth = n("line-width", 0.5...4, 1.5)
            fillOpacity = n("fill-opacity", 0...1, 0.18)
            glow = n("glow", 0...12, 0)
            textGlow = n("text-glow", 0...12, 0)
            crt = n("crt", 0...1, 0)
            cornerRadius = n("corner-radius", 0...16, 6)
            borderWidth = n("border-width", 0...3, 1)
            monospace = t.string("style.font") == "monospace"
            strokes = [:]
            for section in ["cpu", "memory", "disk", "network", "upload", "latency"] {
                strokes[section] = t.string("style.stroke.\(section)").flatMap(Stroke.init)
            }
        }
    }

    public enum Refusal: Error, Equatable {
        /// Not a Theme file, or a `format` this version doesn't know.
        case format
        /// Neither a `dark` nor a `light` color set.
        case noColors
        /// A user's Theme whose `id` a shipped one has: refused, not merged.
        case shippedID(String)
    }

    /// The built-in Theme: `blinkengraphs.tokens.json` and its light file.
    public static let builtIn = "blinkengraphs"
    public static let format = 2

    public let id: String
    public let name: String
    public let author: String?
    public let source: String?
    public let license: String?
    public let style: Style
    private let dark: Tokens?
    private let light: Tokens?

    public var appearances: [ColorSet] { [light.map { _ in .light }, dark.map { _ in .dark }].compactMap { $0 } }
    public func has(_ set: ColorSet) -> Bool { appearances.contains(set) }

    /// The colors drawn for `set`. A Theme lacking it draws its only one: a dark-only Theme
    /// stays dark under Light.
    public func colors(_ set: ColorSet) -> Tokens {
        (set == .light ? light ?? dark : dark ?? light) ?? Tokens([:])
    }

    /// The color set actually drawn when `set` is asked for.
    public func drawn(_ set: ColorSet) -> ColorSet { has(set) ? set : (set == .light ? .dark : .light) }

    /// The blinkengraphs Theme. A path the light file lacks keeps its base value.
    public static func blinkengraphs(tokens: Data, light: Data) throws -> Theme {
        let base = try Tokens.decode(tokens)
        return Theme(id: builtIn, name: "blinkengraphs", author: nil, source: nil, license: nil,
                     style: Style(base), dark: base, light: try Tokens.decode(light).over(base))
    }

    /// The largest file read; the shipped ones are a few KB.
    static let maxBytes = 1 << 20

    /// A name from someone else's file, as a menu can show it: one short line that nothing in it reorders.
    private static func shown(_ text: String) -> String? {
        let line = String(String.UnicodeScalarView(text.unicodeScalars.lazy.map { HopName.prints($0) ? $0 : " " }.prefix(200)))
            .split(separator: " ").joined(separator: " ")
        return line.isEmpty || line.pilesAccents ? nil : String(line.unicodeScalars.prefix(60).map(Character.init))
    }

    /// A Theme file. A color or style path it lacks takes the blinkengraphs value; format 1 is
    /// format 2 without `style` and `surface.accent`, which do the same.
    public static func decode(_ data: Data, over base: Theme) throws -> Theme {
        guard data.count <= maxBytes, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = (root["$extensions"] as? [String: Any])?["app.blinkengraphs.theme"] as? [String: Any],
              let format = meta["format"] as? Int, (1...Self.format).contains(format),
              let id = meta["id"] as? String, !id.isEmpty else { throw Refusal.format }
        func colors(_ key: String, _ set: ColorSet) -> Tokens? {
            (root[key] as? [String: Any]).map { Tokens($0).over(base.colors(set)) }
        }
        let dark = colors("dark", .dark), light = colors("light", .light)
        guard dark != nil || light != nil else { throw Refusal.noColors }
        let style = Tokens(["style": root["style"] as? [String: Any] ?? [:]]).over(base.colors(.dark))
        return Theme(id: id, name: (meta["name"] as? String).flatMap(shown) ?? shown(id) ?? "Unnamed", author: meta["author"] as? String,
                     source: meta["source"] as? String, license: meta["license"] as? String,
                     style: Style(style), dark: dark, light: light)
    }
}

/// The Themes on offer: blinkengraphs, the shipped ones, and any the user added.
public struct ThemeCatalog: Sendable {
    public private(set) var themes: [Theme]
    private var shipped: Set<String>

    /// `shipped` are the files of `tokens/themes/`; one that can't be read is left out.
    public init(base: Theme, shipped files: [Data]) {
        themes = [base] + files.compactMap { try? Theme.decode($0, over: base) }.sorted { $0.name < $1.name }
        shipped = Set(themes.map(\.id))
    }

    public var base: Theme { themes[0] }

    /// Adds a user's Theme file, replacing an earlier one of theirs with the same `id`.
    @discardableResult
    public mutating func add(_ file: Data) throws -> Theme {
        let theme = try Theme.decode(file, over: base)
        guard !shipped.contains(theme.id) else { throw Theme.Refusal.shippedID(theme.id) }
        themes.removeAll { $0.id == theme.id }
        themes.append(theme)
        return theme
    }

    /// Settings offers as Light Themes only those with a light Appearance, and likewise Dark. An app that
    /// can't draw a CRT leaves out the shipped Themes that have one, which would look like another there.
    public func offered(_ set: Theme.ColorSet, drawsCRT: Bool = false) -> [Theme] {
        themes.filter { $0.has(set) && (drawsCRT || $0.style.crt == 0 || !shipped.contains($0.id)) }
    }

    /// A setting naming a Theme that no longer ships draws blinkengraphs.
    public func theme(_ id: String) -> Theme { themes.first { $0.id == id } ?? base }

    /// The Theme and color set to draw: the Light Theme in the light Appearance, the Dark Theme
    /// in the dark one. `systemDark` is what the OS shows, for `system`.
    public func drawn(_ choice: Defaults.ThemeChoice, appearance: Appearance, systemDark: Bool) -> (theme: Theme, set: Theme.ColorSet) {
        let set: Theme.ColorSet = appearance == .system ? (systemDark ? .dark : .light) : (appearance == .dark ? .dark : .light)
        let theme = theme(set == .light ? choice.light : choice.dark)
        return (theme, theme.drawn(set))
    }
}
