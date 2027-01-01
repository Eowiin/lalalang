import Foundation

/// L'app de prod (« lalalang », compilée depuis `main`) ou l'app β (« lalalang β »,
/// configuration Beta, `AssimilES-beta.xcconfig`), côte à côte sur l'iPhone. Leurs données
/// ne se croisent pas : chacune a son bundle id, donc son bac à sable. Ce qui change dans
/// le code tient ici.
enum AppVariant {

    #if BETA
    nonisolated static let isBeta = true
    #else
    nonisolated static let isBeta = false
    #endif

    /// Le port HTTPS du serveur quand l'adresse saisie n'en donne pas. La β parle au serveur
    /// dev du PC, que Tailscale sert sur 8443 (`tailscale serve --bg --https=8443 6158`) ;
    /// la prod, au port HTTPS ordinaire. « pc.ts.net:443 » ou un autre port restent possibles.
    nonisolated static let defaultServerPort: Int? = isBeta ? 8443 : nil

    /// La β apprend par les leçons des unités : l'ancienne séance du jour ne s'y montre plus
    /// et ne s'y prépare plus.
    static var learnsByLessons: Bool { isBeta || AppEnvironment.lessonHome }

    /// Le lanceur du PC ne pilote que le serveur de prod : la β ne l'allume ni ne l'éteint.
    nonisolated static let controlsServerPower = !isBeta

    nonisolated static let manualServerHint =
        "Le serveur dev se lance à la main sur le PC : server/scripts/dev.sh, dans ~/projects/lalalang-dev."
}
