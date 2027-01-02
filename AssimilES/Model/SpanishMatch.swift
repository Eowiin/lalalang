import Foundation

/// Le texte espagnol replié sur ses lettres et ses chiffres — minuscules, sans accents,
/// sans ponctuation **et sans espaces** —, et découpé en mots : ce qui relie une phrase
/// affichée aux mots que le juge de prononciation a entendus.
enum SpanishMatch {

    /// Le texte réduit à ses lettres et ses chiffres, avec la position d'origine
    /// de chaque caractère conservée en regard — c'est elle qui permet de
    /// remonter du diff au mot qu'il désigne.
    static func fold(_ text: String) -> (folded: [Character], origin: [String.Index]) {
        var folded: [Character] = []
        var origin: [String.Index] = []

        var i = text.startIndex
        while i < text.endIndex {
            let decomposed = String(text[i]).lowercased().decomposedStringWithCanonicalMapping
            for scalar in decomposed.unicodeScalars {
                // Les accents partent avec les marques combinantes : « está » et
                // « esta » sont le même mot pour qui écoute.
                guard scalar.properties.generalCategory != .nonspacingMark,
                      CharacterSet.alphanumerics.contains(scalar)
                else { continue }
                folded.append(Character(scalar))
                origin.append(i)
            }
            i = text.index(after: i)
        }
        return (folded, origin)
    }

    /// La place de chaque mot, ponctuation collée comprise.
    static func words(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isWhitespace {
                if let s = start { ranges.append(s..<i); start = nil }
            } else if start == nil {
                start = i
            }
            i = text.index(after: i)
        }
        if let s = start { ranges.append(s..<text.endIndex) }
        return ranges
    }
}
