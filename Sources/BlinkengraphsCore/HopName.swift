/// A Hop's reverse-DNS name (spec rules/hop-trace.md, "Hop names"). Whoever owns the address writes it, and apps
/// print it in tables and terminals, so a name that could rearrange either counts as no name.
public enum HopName {
    /// The most addresses looked up in one session. A path has tens; replies can come from as many addresses as
    /// someone cares to forge.
    public static let maxLookups = 1024

    /// Nil for a name longer than DNS allows (RFC 1035 section 2.3.4), or with characters that don't print or
    /// would cover the lines around it.
    public static func shown(_ name: String) -> String? {
        guard !name.isEmpty, name.utf8.count <= 255 else { return nil }
        return name.unicodeScalars.allSatisfy(prints) && !name.pilesAccents ? name : nil
    }

    static func prints(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        // Format covers the bidirectional overrides and zero-width characters.
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
        default: true
        }
    }
}

extension String {
    /// More accents on one letter than any language stacks, which reach over the lines above and below.
    var pilesAccents: Bool {
        var marks = 0
        for scalar in unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark: marks += 1
            default: marks = 0
            }
            if marks > 4 { return true }
        }
        return false
    }
}
