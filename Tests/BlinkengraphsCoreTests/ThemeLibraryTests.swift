import BlinkengraphsCore
import Foundation
import Testing

private func file(_ id: String, name: String = "Mine") -> Data {
    Data("""
        {"$extensions": {"app.blinkengraphs.theme": {"format": 2, "id": "\(id)", "name": "\(name)"}}, "dark": {}}
        """.utf8)
}

/// A library in a new directory, which `body` may open again.
private func withLibrary(_ body: (() throws -> ThemeLibrary, URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("themes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let base = try Theme.blinkengraphs(tokens: Spec.file("tokens/blinkengraphs.tokens.json"),
                                       light: Spec.file("tokens/blinkengraphs.light.tokens.json"))
    let shipped = [try Spec.file("tokens/themes/gruvbox.tokens.json")]
    try body({ ThemeLibrary(base: base, shipped: shipped, directory: dir) }, dir)
}

@Test func anAddedThemeIsThereAtTheNextLaunchUntilRemoved() throws {
    try withLibrary { open, _ in
        var library = try open()
        #expect(library.added.isEmpty)
        try library.add(file("mine"))
        #expect(library.added == ["mine"])
        var next = try open()
        #expect(next.added == ["mine"])
        #expect(next.catalog.theme("mine").name == "Mine")
        next.remove("mine")
        #expect(next.added.isEmpty)
        #expect(next.catalog.theme("mine").id == Theme.builtIn)
        #expect(try open().added.isEmpty)
    }
}

@Test func addingTheSameIDReplacesIt() throws {
    try withLibrary { open, _ in
        var library = try open()
        try library.add(file("mine"))
        try library.add(file("mine", name: "Newer"))
        #expect(library.added == ["mine"])
        #expect(library.catalog.theme("mine").name == "Newer")
    }
}

@Test func aRefusedThemeChangesNothing() throws {
    try withLibrary { open, dir in
        var library = try open()
        let before = library.catalog.themes
        #expect(throws: Theme.Refusal.format) { try library.add(file("../escape")) }
        #expect(throws: Theme.Refusal.shippedID("gruvbox")) { try library.add(file("gruvbox")) }
        #expect(library.catalog.themes == before)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }
}

@Test func aFileThatIsntAThemeIsLeftOut() throws {
    try withLibrary { open, dir in
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("nonsense".utf8).write(to: dir.appendingPathComponent("a.tokens.json"))
        try file("mine").write(to: dir.appendingPathComponent("b.tokens.json"))
        #expect(try open().added == ["mine"])
    }
}

@Test func aShippedThemeCantBeRemoved() throws {
    try withLibrary { open, _ in
        var library = try open()
        library.remove("gruvbox")
        #expect(library.catalog.theme("gruvbox").id == "gruvbox")
    }
}
