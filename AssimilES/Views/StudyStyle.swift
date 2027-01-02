import SwiftUI
import UIKit

/// Les couleurs de la maquette « Cadence » (docs/design/cadence-maquette.html) :
/// papier chaud, terracotta, filets à la place des cartes.
///
/// Deux terracottas, deux rôles. `accent` pour le texte et les icônes : le bas du
/// bandeau en clair (5,1:1 sur le papier), éclairci en sombre (5,4:1 sur le charbon).
/// `button` pour les fonds d'action sous un libellé blanc, le même dans les deux modes
/// (5,3:1). Le terracotta du haut du bandeau ne tient que 4:1 sous du blanc : il reste
/// au bandeau.
enum StudyStyle {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color { .study(light, dark) }

    /// Fond principal : papier chaud en clair, charbon en sombre.
    static let canvas = dynamic(0xFAF6F0, 0x161311)
    /// Surface douce : le seul bloc teinté d'un écran, les bulles.
    static let surface = dynamic(0xF2EAE0, 0x211C19)
    /// Une pièce posée au-dessus du sol du parcours.
    static let raised = dynamic(0xFFFDF9, 0x2D2621)
    static let ink = dynamic(0x1F1A17, 0xF4EDE4)
    static let secondary = dynamic(0x6E635B, 0xA3968B)
    /// Filet de 1 px qui sépare les lignes.
    static let hairline = dynamic(0xE6DDD3, 0x2F2823)
    static let accent = dynamic(0xB0482B, 0xD96B49)
    static let button = Color(uiColor: UIColor(hex: 0xB0482B))
    /// Acquis, maîtrisé.
    static let sage = dynamic(0x4A7C59, 0x6BA37C)
    /// À affiner. Trop clair pour du texte sur le papier (2,6:1) : traits et pastilles.
    static let ochre = dynamic(0xD48A29, 0xE5A145)
    /// Le dégradé du bandeau, du haut à gauche vers le bas à droite.
    static let heroStart = dynamic(0xC85A3A, 0x8F3B24)
    static let heroEnd = dynamic(0xB0482B, 0x6E2B19)
    static let heroInk = dynamic(0xFFF9F4, 0xF8F1E9)
    /// Le bouton du bandeau : une pilule claire, libellé terracotta sombre.
    static let heroPill = dynamic(0xFAF6F0, 0xF4EDE4)
    static let heroPillInk = dynamic(0x9E3D22, 0x5A2213)

    /// L'ancien nom du fond, gardé le temps que les écrans passent à `canvas`.
    static let paper = canvas
    static let yellow = Color(red: 1, green: 0.80, blue: 0.28)
}

extension Color {
    /// Une teinte pour le clair, une pour le sombre.
    static func study(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Les trois familles de la maquette, embarquées dans `Fonts/` : Fraunces pour les
/// titres et les phrases espagnoles, DM Sans pour l'interface, JetBrains Mono pour
/// l'API et les chiffres. Chaque taille suit le texte dynamique du style système
/// qu'elle remplace.
extension Font {
    static func sans(_ style: TextStyle = .body, _ weight: Weight = .regular) -> Font {
        .custom("DMSans-" + suffix(weight), size: baseSize(style), relativeTo: style)
    }

    static func serif(_ style: TextStyle = .title, _ weight: Weight = .semibold) -> Font {
        let name = weight == .regular || weight == .light ? "Medium" : suffix(weight)
        return .custom("Fraunces-" + name, size: baseSize(style), relativeTo: style)
    }

    static func mono(_ style: TextStyle = .footnote, _ weight: Weight = .regular) -> Font {
        let name = weight == .bold || weight == .heavy || weight == .black ? "SemiBold" : suffix(weight)
        return .custom("JetBrainsMono-" + name, size: baseSize(style), relativeTo: style)
    }

    private static func suffix(_ weight: Weight) -> String {
        switch weight {
        case .medium: "Medium"
        case .semibold: "SemiBold"
        case .bold, .heavy, .black: "Bold"
        default: "Regular"
        }
    }

    /// Les tailles du texte dynamique par défaut (« Grand »).
    private static func baseSize(_ style: TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }
}

/// L'action principale d'un écran : une pilule terracotta pleine, pleine largeur.
/// En `compact`, elle prend la taille de son libellé, pour une rangée d'outils.
struct StudyPrimaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .sans(.subheadline, .semibold) : .sans(.headline, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 36 : 50)
            .padding(.horizontal, compact ? 14 : 20)
            .background(StudyStyle.button.opacity(isEnabled ? 1 : 0.4), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// L'action d'à côté : une pilule sur le papier, cernée d'un filet. Le libellé
/// prend la teinte (terracotta par défaut). `fullWidth` l'aligne sur l'action
/// principale ; `compact` la range dans une barre d'outils.
struct StudySecondaryButtonStyle: ButtonStyle {
    var fullWidth = false
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(fullWidth ? .sans(.headline, .semibold) : .sans(.subheadline, .semibold))
            .foregroundStyle(.tint)
            .opacity(isEnabled ? 1 : 0.4)
            .padding(.horizontal, compact ? 12 : 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 50 : compact ? 36 : 44)
            .background(StudyStyle.canvas, in: Capsule())
            .overlay(Capsule().strokeBorder(StudyStyle.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// Intertitre de section : petites capitales espacées, en gris chaud.
struct SectionCaption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.sans(.caption, .medium))
            .tracking(1)
            .foregroundStyle(StudyStyle.secondary)
    }
}

extension View {
    /// Une note en marge : un trait ocre à gauche, comme les traductions de la maquette.
    func marginNote() -> some View {
        self.padding(.leading, 12)
            .overlay(alignment: .leading) {
                Rectangle().fill(StudyStyle.ochre).frame(width: 2)
            }
    }

    /// Une section posée sur le canevas, sous un filet : la maquette n'a pas de cartes.
    func studySection() -> some View {
        self.padding(.top, 16)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Hairline() }
    }

    func studyListBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(StudyStyle.paper)
    }
}

/// L'en-tête des séances de la maquette : « ✕ Quitter » à gauche, le titre en Fraunces
/// au centre, le compteur d'étapes en chasse fixe à droite, puis une barre de 3 pt. La
/// barre d'onglets disparaît. La navigation reste celle d'iOS : un écran ouvert depuis
/// une séance garde son retour, et « Quitter » fait ce que faisait le retour.
struct SessionChrome: ViewModifier {
    let title: String
    /// L'étape en cours et leur nombre ; sans elles, un simple filet sous l'en-tête.
    let step: (current: Int, total: Int)?
    /// Le compteur à droite. Un écran qui a déjà ses propres boutons dans la barre (le
    /// lecteur) n'a que la barre de progression : sinon le titre ne tient plus.
    var showsCounter = true
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Text("✕ Quitter")
                            .font(.sans(.footnote, .semibold))
                            .foregroundStyle(StudyStyle.secondary)
                            .fixedSize()
                    }
                    .accessibilityLabel("Quitter")
                    .accessibilityIdentifier("session-quit")
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.custom("Fraunces-SemiBold", size: 16, relativeTo: .headline))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                if let step, showsCounter {
                    ToolbarItem(placement: .topBarTrailing) {
                        Text("\(step.current) / \(step.total)")
                            .font(.mono(.caption, .semibold))
                            .foregroundStyle(StudyStyle.accent)
                            .fixedSize()
                            .accessibilityLabel("Étape \(step.current) sur \(step.total)")
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let step {
                        ThinBar(value: Double(step.current) / Double(max(1, step.total)), color: StudyStyle.accent,
                                height: 3)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 12)
                    }
                    Hairline()
                }
                .background(StudyStyle.canvas)
            }
    }
}

extension View {
    func sessionChrome(_ title: String, step: (current: Int, total: Int)? = nil,
                       showsCounter: Bool = true) -> some View {
        modifier(SessionChrome(title: title, step: step, showsCounter: showsCounter))
    }
}

/// Les ondes de la maquette au-dessus d'un micro : treize barres arrondies, pâles au
/// repos, terracotta et animées pendant la prise.
struct VoiceWaves: View {
    let live: Bool
    private static let heights: [CGFloat] = [7, 13, 20, 11, 22, 16, 9, 22, 17, 12, 19, 13, 7]

    var body: some View {
        TimelineView(.animation(paused: !live)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 9) {
                ForEach(Array(Self.heights.enumerated()), id: \.offset) { index, height in
                    let scale = live ? 0.55 + 0.45 * abs(sin(t * 5 + Double(index) * 0.6)) : 1
                    Capsule()
                        .fill(live ? StudyStyle.accent : StudyStyle.secondary.opacity(0.28))
                        .frame(width: 4, height: height * scale)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}
