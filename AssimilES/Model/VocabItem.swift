import Foundation

/// Un mot ou une expression à apprendre, désigné par sa forme de base :
/// « lexique-es:V:estar », « lexique-es:V:qué tal ».
///
/// Il écrit et lit le chemin de son identifiant, et seule la forme canonique passe : minuscules, Unicode composé
/// (NFC), sans « : » ni « # » — ils séparent le paquet et l'angle dans les clés de
/// carte —, les mots d'une expression séparés par une seule espace. Sans cela,
/// `Estar` et `estar`, ou `qué  tal` et `qué tal`, feraient deux cartes.
struct VocabItem: Hashable {
    let lemma: String

    var path: String { "V:\(lemma)" }

    func itemID(pack: String = VocabStudy.lexiconPack) -> ItemID {
        ItemID(pack: pack, path: path)
    }

    /// Nil si la forme n'est pas canonique.
    init?(lemma: String) {
        guard Self.isCanonical(lemma) else { return nil }
        self.lemma = lemma
    }

    init?(_ id: ItemID) {
        guard id.path.hasPrefix("V:") else { return nil }
        self.init(lemma: String(id.path.dropFirst(2)))
    }

    /// La forme canonique d'un mot ou d'une expression quelconque, ou nil s'il n'en
    /// reste rien.
    static func canonical(_ word: String) -> String? {
        let cleaned = word.lowercased().precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return isCanonical(cleaned) ? cleaned : nil
    }

    var isExpression: Bool { lemma.contains(" ") }

    static func isCanonical(_ lemma: String) -> Bool {
        !lemma.isEmpty
            && lemma == lemma.lowercased()
            // Par scalaires : `==` sur des `String` tient « á » et « a + ◌́ » pour égaux,
            // alors que les clés de carte, elles, diffèrent octet par octet.
            && lemma.unicodeScalars.elementsEqual(lemma.precomposedStringWithCanonicalMapping.unicodeScalars)
            && !lemma.contains(where: { $0 == ":" || $0 == "#" || ($0.isWhitespace && $0 != " ") })
            && !lemma.hasPrefix(" ") && !lemma.hasSuffix(" ") && !lemma.contains("  ")
    }
}
