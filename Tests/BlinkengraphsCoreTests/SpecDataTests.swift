import Foundation
import Testing
import BlinkengraphsCore

@Test func decodesDefaults() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    #expect(d.diagnostics.enabled && d.diagnostics.via == "auto" && d.diagnostics.intervalMs == 1000)
    #expect(d.diagnostics.member(.gateway)?.entry.url.url == "icmp://gateway")
    #expect(d.probeGroups.map(\.name) == ["Default"] && d.probeGroups[0].probes.isEmpty)
    #expect(d.maxTimeoutMs == 1000)
    #expect(d.hopTrace.reverseDns)
    #expect(d.appearance == .system)
    #expect(d.theme == .init(light: "blinkengraphs", dark: "blinkengraphs"))
    #expect(d.graphAggregate == .p95)
    #expect(d.readoutAggregate == .p95)
    #expect(d.history.rawMinutes == 120)
    #expect(d.history.archives.map(\.stepS) == [300, 3600, 86_400])
    #expect(d.systemDNSDomain == "microsoft.com")
    #expect(d.publicAddress.dnsServer == "ns3.cloudflare.com")
    #expect(d.publicAddress.httpsURL(.ipv4) == "https://ipv4.icanhazip.com")
    #expect(d.publicAddress.httpsURL(.ipv6) == "https://ipv6.icanhazip.com")
}

@Test func lightPaletteSharesTheBasePaths() throws {
    let base = try Tokens.decode(Spec.file("tokens/blinkengraphs.tokens.json"))
    let light = try Tokens.decode(Spec.file("tokens/blinkengraphs.light.tokens.json"))
    for path in ["color.surface.background", "color.surface.text", "color.severity.crit", "color.loss"] {
        #expect(base.color(path) != nil && light.color(path) != nil && base.color(path) != light.color(path))
    }
}

@Test func decodesTokens() throws {
    let t = try Tokens.decode(Spec.file("tokens/blinkengraphs.tokens.json"))
    #expect(t.color("color.severity.crit") == RGB(hex: "#ff5a5a"))
    #expect(t.number("threshold.meter-warn").map { abs($0 - 0.6) < 1e-6 } == true)
    #expect(t.string("style.font") == "system-ui")
}

private func base() throws -> Theme {
    try Theme.blinkengraphs(tokens: Spec.file("tokens/blinkengraphs.tokens.json"),
                            light: Spec.file("tokens/blinkengraphs.light.tokens.json"))
}

private func shipped() throws -> [Data] {
    let dir = Spec.root.appendingPathComponent("tokens/themes")
    return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasSuffix(".tokens.json") }.map { try Data(contentsOf: $0) }
}

/// spec tokens/README.md, "Themes".
@Test func everyShippedThemeReads() throws {
    let files = try shipped()
    let catalog = ThemeCatalog(base: try base(), shipped: files)
    #expect(catalog.themes.count == files.count + 1)
    #expect(catalog.themes[0].id == Theme.builtIn)
    for theme in catalog.themes {
        #expect(!theme.appearances.isEmpty, "\(theme.id)")
        for set in theme.appearances {
            for path in ["color.loss", "color.section.cpu", "color.severity.crit", "color.surface.card",
                         "color.surface.accent", "color.surface.accent-text"] {
                #expect(theme.colors(set).color(path) != nil, "\(theme.id) \(set) \(path)")
            }
        }
    }
    #expect(catalog.offered(.light).contains { $0.id == "windows-95" })
    #expect(!catalog.offered(.dark).contains { $0.id == "windows-95" })
    #expect(!catalog.offered(.light).contains { $0.id == "hacker" })
}

@Test func aShippedCRTIsOfferedOnlyWhereItIsDrawn() throws {
    var catalog = ThemeCatalog(base: try base(), shipped: try shipped())
    #expect(catalog.offered(.dark, drawsCRT: true).contains { $0.id == "crt" })
    #expect(!catalog.offered(.dark).contains { $0.id == "crt" })
    let file = String(decoding: try Spec.file("tokens/themes/crt.tokens.json"), as: UTF8.self)
    try catalog.add(Data(file.replacingOccurrences(of: "\"id\": \"crt\"", with: "\"id\": \"mine\"").utf8))
    #expect(catalog.offered(.dark).contains { $0.id == "mine" }, "a user's own stays, drawn flat")
}

@Test func aThemeCarriesItsStyle() throws {
    let catalog = ThemeCatalog(base: try base(), shipped: try shipped())
    let win95 = catalog.theme("windows-95")
    #expect(win95.name == "Windows 95")
    #expect(win95.style.cornerRadius == 0 && win95.style.borderWidth == 2 && win95.style.fillOpacity == 0)
    #expect(win95.colors(.light).color("color.loss") == RGB(hex: "#ff0000"))
    #expect(catalog.theme("hacker").style.monospace)
    #expect(catalog.theme("hacker").style.textGlow > 0 && catalog.theme("synthwave-84").style.textGlow == 0)
    #expect(catalog.theme("crt").style.crt == 1 && catalog.theme("hacker").style.crt == 0)
    #expect(catalog.theme("color-blind").style.stroke("memory") == .dashed)
    #expect(catalog.base.style.lineWidth == 1.5 && catalog.base.style.stroke("cpu") == .solid)
}

@Test func aThemeDrawsItsOnlyAppearanceAndAMissingOneIsBlinkengraphs() throws {
    let catalog = ThemeCatalog(base: try base(), shipped: try shipped())
    // Light-only under Dark stays light.
    let choice = Defaults.ThemeChoice(light: "blinkengraphs", dark: "windows-95")
    let dark = catalog.drawn(choice, appearance: .dark, systemDark: false)
    #expect(dark.theme.id == "windows-95" && dark.set == .light)
    #expect(catalog.drawn(choice, appearance: .system, systemDark: false).theme.id == "blinkengraphs")
    #expect(catalog.drawn(choice, appearance: .system, systemDark: true).theme.id == "windows-95")
    // Removed in 8.0.0.
    #expect(catalog.theme("tokyo-night").id == Theme.builtIn)
}

@Test func aUsersThemeFillsGapsAndCantShadowAShippedOne() throws {
    var catalog = ThemeCatalog(base: try base(), shipped: try shipped())
    func file(_ id: String, format: Int = 1) -> Data {
        Data("""
        {"$extensions": {"app.blinkengraphs.theme": {"format": \(format), "id": "\(id)", "name": "Mine"}},
         "dark": {"color": {"loss": {"$type": "color", "$value": "#010203"}}}}
        """.utf8)
    }
    let mine = try catalog.add(file("mine"))
    #expect(mine.colors(.dark).color("color.loss") == RGB(hex: "#010203"))
    // Format 1 has no style or accent: both take the blinkengraphs values.
    #expect(mine.colors(.dark).color("color.surface.accent") == catalog.base.colors(.dark).color("color.surface.accent"))
    #expect(mine.style == catalog.base.style)
    #expect(catalog.offered(.dark).contains { $0.id == "mine" } && !catalog.offered(.light).contains { $0.id == "mine" })
    #expect(throws: Theme.Refusal.shippedID("gruvbox")) { try catalog.add(file("gruvbox")) }
    #expect(throws: Theme.Refusal.format) { try catalog.add(file("next", format: 3)) }
    #expect(throws: Theme.Refusal.format) { try catalog.add(Data("{}".utf8)) }
}

@Test func dnsRecordTypesByNameAndNumber() {
    #expect(DNSRecord.code("AAAA") == 28)
    #expect(DNSRecord.code("TYPE65") == 65)
    #expect(DNSRecord.code("BOGUS") == nil)
}
