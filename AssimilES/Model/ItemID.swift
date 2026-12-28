import Foundation

/// L'identifiant global d'un élément de contenu : « lexique-es:V:casa ».
///
/// C'est par lui que l'état de l'apprenant (cartes, journal) désigne le contenu,
/// qui reste dans les paquets. Deux règles :
///
/// - **Pas de version.** Un paquet corrigé ou réimporté garde ses identifiants :
///   sinon chaque mise à jour du contenu orphelinerait l'historique.
/// - **Une seule écriture par élément.** L'identifiant sert de clé unique en
///   chaîne ; « Casa » et « casa » feraient deux cartes pour un même mot. Seule
///   la forme canonique est acceptée à l'analyse.
///
/// Le chemin après le paquet appartient au paquet : ce type ne le lit pas. Pour
/// un mot, c'est `VocabItem` qui le construit et l'analyse.
struct ItemID: Hashable, Comparable, CustomStringConvertible {
    let pack: String
    let path: String

    init(pack: String, path: String) {
        self.pack = pack
        self.path = path
    }

    /// Le paquet va jusqu'au premier « : ». Il ne contient que des minuscules, des
    /// chiffres et des tirets : c'est un nom de dossier, et il préfixe toutes les
    /// clés.
    init?(_ raw: String) {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let pack = String(raw[..<colon])
        let path = String(raw[raw.index(after: colon)...])
        guard Self.isValidPack(pack), !path.isEmpty else { return nil }
        self.init(pack: pack, path: path)
    }

    var rawValue: String { "\(pack):\(path)" }
    var description: String { rawValue }

    static func < (a: ItemID, b: ItemID) -> Bool { a.rawValue < b.rawValue }

    static func isValidPack(_ pack: String) -> Bool {
        !pack.isEmpty && pack.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
    }
}
