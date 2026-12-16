import XCTest

/// Les parcours principaux, dans le simulateur, sur des textes fictifs et un
/// stockage isolé (voir `AppEnvironment`). Chaque étape laisse une capture.
final class DailyFlowUITests: XCTestCase {

    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/text", isDirectory: true)

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(store: URL, lesson: Int, dayOffset: Int = 0, fakeServer: Bool = false,
                        welcome: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        // L'accueil d'une installation neuve masquerait les parcours : il a son propre test.
        app.launchArguments += ["-welcomeDone", welcome ? "NO" : "YES"]
        if fakeServer { app.launchEnvironment["ASSIMIL_FAKE_SERVER"] = "1" }
        app.launchEnvironment["ASSIMIL_STORE"] = store.path
        app.launchEnvironment["ASSIMIL_TEXT_DIR"] = fixtures.path
        app.launchEnvironment["ASSIMIL_DAY_OFFSET"] = String(dayOffset)
        app.launchArguments += ["-currentLesson", String(lesson)]
        app.launch()
        return app
    }

    private func newStore() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("assimil-ui-\(UUID().uuidString).store")
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "absent : \(element)", file: file, line: line)
        // Une ligne rognée en bas de la liste passe pour « touchable » alors que son
        // centre est sous le bouton d'étape, ou sous la barre d'accents qui flotte
        // au-dessus du clavier pendant la saisie : l'appui irait à cette barre.
        let app = XCUIApplication()
        let bottomBars = [app.buttons["stage-footer"], app.buttons["accent-á"]]
        func covered() -> Bool {
            guard element.identifier != "stage-footer", !element.identifier.hasPrefix("accent-"),
                  let bar = bottomBars.first(where: \.exists)
            else { return false }
            return element.frame.maxY > bar.frame.minY - 60
        }
        var swipes = 0
        while !element.isHittable || covered(), swipes < 6 {
            XCUIApplication().swipeUp(velocity: .slow)
            swipes += 1
        }
        // Un appui pendant la décélération d'un défilement ne fait que l'arrêter :
        // on laisse la liste se poser avant d'appuyer.
        if swipes > 0 { Thread.sleep(forTimeInterval: 1) }
        element.tap()
    }

    private func waitEnabled(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let enabled = NSPredicate(format: "isEnabled == true")
        let expectation = XCTNSPredicateExpectation(predicate: enabled, object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                       "toujours désactivé : \(element)", file: file, line: line)
    }

    func testOrdinarySessionThenTomorrow() throws {
        let store = newStore()
        var app = launch(store: store, lesson: 1)
        snapshot(app, "01-accueil")

        tap(app.buttons["start-session"])
        XCTAssertTrue(app.buttons["stage-action"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Frase de prueba uno."].exists)
        snapshot(app, "02-decouverte")

        // Sortir et revenir : rien n'est validé, la séance est à reprendre.
        tap(app.buttons["session-quit"])
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["today-done"].exists)
        XCTAssertTrue(app.buttons["start-session"].label.contains("Reprendre"))
        tap(app.buttons["start-session"])

        tap(app.buttons["stage-action"])
        XCTAssertTrue(app.staticTexts["Note fictive pour la phrase un."].waitForExistence(timeout: 5))
        snapshot(app, "03-comprehension")

        // Fermeture de l'app à l'étape Répétition, puis reprise.
        tap(app.buttons["stage-footer"])
        XCTAssertTrue(app.buttons["stage-action"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["stage-action"].label, "Passer aux exercices")
        snapshot(app, "04-repetition")
        app.terminate()

        app = launch(store: store, lesson: 1)
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start-session"].label.lowercased().contains("répétition"))
        tap(app.buttons["start-session"])
        tap(app.buttons["stage-action"])

        // Exercice 1 : chercher, afficher le corrigé, s'évaluer.
        XCTAssertTrue(app.staticTexts["Ejercicio ficticio uno."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["stage-footer"].isEnabled)
        tap(app.buttons["reveal-1"])
        XCTAssertTrue(app.staticTexts["Exercice fictif un."].waitForExistence(timeout: 3))
        snapshot(app, "05-traduction-corrige")
        for n in 1...5 {
            if n > 1 { tap(app.buttons["reveal-\(n)"]) }
            tap(app.buttons["assess-knew-\(n)"])
        }
        waitEnabled(app.buttons["stage-footer"])
        tap(app.buttons["stage-footer"])

        // Exercice 2 : une erreur d'accent, la correction, puis la réussite.
        let blank = app.textFields["blank-2-0"]
        tap(blank)
        blank.typeText("estas")
        // Le trou en cours et la vérification de sa phrase restent au-dessus de la
        // barre d'accents, sans avoir à fermer le clavier (#2).
        XCTAssertTrue(app.buttons["accent-á"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 1)
        let accentBarTop = app.buttons["accent-á"].frame.minY
        XCTAssertLessThanOrEqual(blank.frame.maxY, accentBarTop, "trou sous la barre d'accents")
        XCTAssertLessThanOrEqual(app.buttons["check-2"].frame.maxY, accentBarTop, "« Vérifier » sous la barre d'accents")
        snapshot(app, "06a-completer-saisie")
        tap(app.textFields["blank-2-1"])
        app.textFields["blank-2-1"].typeText("aca")
        tap(app.buttons["check-2"])
        XCTAssertTrue(app.staticTexts["Trou 1 : presque — vérifie les accents."].waitForExistence(timeout: 3))
        snapshot(app, "06-completer-erreur")

        tap(blank)
        blank.buttons["Clear text"].tapIfExists()
        blank.clearAndType("est")
        // Pendant la saisie, la barre d'accents tient entière dans l'écran et le bouton
        // d'étape s'efface ; une touche écrit dans le trou sans fermer le clavier.
        XCTAssertTrue(app.buttons["accent-á"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["stage-footer"].exists)
        let screen = app.windows.firstMatch.frame
        for id in ["á", "é", "í", "ó", "ú", "ü", "ñ"].map({ "accent-\($0)" }) {
            let key = app.buttons[id]
            XCTAssertTrue(key.isHittable && screen.contains(key.frame), "\(id) hors écran")
        }
        app.buttons["accent-á"].tap()
        blank.typeText("s")
        snapshot(app, "06b-completer-accents")
        let second = app.textFields["blank-2-1"]
        second.clearAndType("acá")
        tap(app.buttons["check-2"])
        // Une erreur, puis la correction : le verdict d'avant disparaît (#3).
        let first = app.textFields["blank-1-0"]
        tap(first)
        first.typeText("soi\n")
        tap(app.buttons["check-1"])
        let stale = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'vérifie à nouveau'"))
        XCTAssertTrue(stale.firstMatch.waitForExistence(timeout: 3))
        tap(app.buttons["reveal-fill-1"])
        XCTAssertFalse(stale.firstMatch.waitForExistence(timeout: 1), "verdict d'avant toujours affiché")
        snapshot(app, "07-completer-corrige")
        // Le bouton de la dernière activité valide la séance et ramène à l'accueil (#11).
        waitEnabled(app.buttons["stage-footer"])
        XCTAssertEqual(app.buttons["stage-footer"].label, "Valider la séance")
        tap(app.buttons["stage-footer"])

        XCTAssertTrue(app.staticTexts["today-done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["tomorrow"].label.hasPrefix("Demain : leçon 2"))
        XCTAssertFalse(app.buttons["start-session"].exists)
        snapshot(app, "09-accueil-termine")

        // Relance le même jour : toujours terminée, aucune nouvelle leçon.
        app.terminate()
        app = launch(store: store, lesson: 1)
        XCTAssertTrue(app.staticTexts["today-done"].waitForExistence(timeout: 5))

        // Le lendemain : la leçon 2 est proposée.
        app.terminate()
        app = launch(store: store, lesson: 1, dayOffset: 1)
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start-session"].label.contains("Leçon 2 ·"), app.buttons["start-session"].label)
        snapshot(app, "10-lendemain")

        // Les mots de la leçon validée la veille arrivent : trois nouveaux.
        XCTAssertFalse(app.buttons["Marquer à revoir"].exists, "le drapeau est retiré")
        app.tabBars.buttons["Révision"].tap()
        let vocab = app.buttons["start-vocab"]
        XCTAssertTrue(vocab.waitForExistence(timeout: 5))
        XCTAssertTrue(vocab.label.contains("3 nouveaux"), vocab.label)
        tap(vocab)

        // Recto, verso, note : « Facile » l'envoie à plusieurs jours.
        XCTAssertEqual(app.staticTexts["vocab-front"].label, "frase")
        snapshot(app, "18-vocabulaire-recto")
        tap(app.buttons["vocab-show"])
        XCTAssertEqual(app.staticTexts["vocab-back"].label, "phrase")
        XCTAssertTrue(app.staticTexts["Frase de prueba uno."].exists, "la phrase de la leçon manque")
        XCTAssertTrue(app.buttons["vocab-rate-4"].label.contains("j"), app.buttons["vocab-rate-4"].label)
        snapshot(app, "19-vocabulaire-verso")
        tap(app.buttons["vocab-rate-4"])
        XCTAssertEqual(app.staticTexts["vocab-front"].label, "prueba")

        // Un arrêt brutal ne perd pas la note : deux nouveaux au retour.
        app.terminate()
        app = launch(store: store, lesson: 1, dayOffset: 1)
        app.tabBars.buttons["Révision"].tap()
        XCTAssertTrue(app.buttons["start-vocab"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start-vocab"].label.contains("2 nouveaux"), app.buttons["start-vocab"].label)
        tap(app.buttons["start-vocab"])

        // « À revoir » : la carte revient dans la séance, après l'autre.
        XCTAssertEqual(app.staticTexts["vocab-front"].label, "prueba")
        tap(app.buttons["vocab-show"])
        tap(app.buttons["vocab-rate-1"])
        XCTAssertEqual(app.staticTexts["vocab-front"].label, "ejercicio")
        // Retirer ce mot : il ne reviendra pas.
        tap(app.buttons["vocab-menu"])
        tap(app.buttons["Retirer ce mot"])
        XCTAssertEqual(app.staticTexts["vocab-front"].label, "prueba")
        tap(app.buttons["vocab-show"])
        tap(app.buttons["vocab-rate-4"])
        XCTAssertTrue(app.otherElements["vocab-done"].waitForExistence(timeout: 5)
                      || app.staticTexts["C'est tout pour aujourd'hui"].exists)
        snapshot(app, "20-vocabulaire-fini")

        tap(app.buttons["session-quit"])
        XCTAssertTrue(app.descendants(matching: .any)["vocab-up-to-date"].firstMatch.waitForExistence(timeout: 5))
    }

    /// La conversation n'apparaît que si le serveur l'offre. Le micro n'est pas
    /// touché : le simulateur demanderait l'autorisation.
    func testConversationOnlyWithServer() throws {
        var app = launch(store: newStore(), lesson: 1)
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Révision"].tap()
        XCTAssertFalse(app.buttons["start-conversation"].exists)
        app.terminate()

        // L'entraînement libre vit dans Révision, sous « S'entraîner ».
        app = launch(store: newStore(), lesson: 1, fakeServer: true)
        app.tabBars.buttons["Révision"].tap()
        tap(app.buttons["start-conversation"])
        XCTAssertTrue(app.staticTexts["¡Hola! ¿Qué has hecho hoy?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["conversation-mic"].isEnabled)
        snapshot(app, "conversation-ouverture")

        // Le faux serveur « entend » une phrase fautive, sans micro.
        tap(app.buttons["conversation-mic"])
        tap(app.buttons["conversation-mic"])
        XCTAssertTrue(app.staticTexts["¡Vaya! ¿Has dormido mal?"].waitForExistence(timeout: 5))
        snapshot(app, "conversation-tour")

        tap(app.buttons["conversation-end"])
        XCTAssertTrue(app.staticTexts["recap-count"].waitForExistence(timeout: 5))
        snapshot(app, "conversation-recapitulatif")

        tap(app.buttons["recap-close"])
        XCTAssertTrue(app.buttons["start-conversation"].waitForExistence(timeout: 5))
    }

    /// La prononciation n'apparaît que si le serveur l'offre. Le faux serveur juge
    /// fautif le premier mot qui a un r.
    func testPronunciationOnlyWithServer() throws {
        var app = launch(store: newStore(), lesson: 1)
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Révision"].tap()
        XCTAssertFalse(app.buttons["start-pronunciation"].exists)
        app.terminate()

        app = launch(store: newStore(), lesson: 1, fakeServer: true)
        app.tabBars.buttons["Révision"].tap()
        tap(app.buttons["start-pronunciation"])
        XCTAssertTrue(app.staticTexts["pronunciation-progress"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["pronunciation-progress"].label.hasPrefix("Phrase 1 sur"))
        XCTAssertFalse(app.buttons["pronunciation-next"].exists)
        snapshot(app, "prononciation-phrase")

        // Une faute : la phrase se retente avant de passer.
        tap(app.buttons["pronunciation-mic"])
        tap(app.buttons["pronunciation-mic"])
        XCTAssertTrue(app.staticTexts["pronunciation-correction"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["word-fault"].exists)
        XCTAssertFalse(app.buttons["pronunciation-next"].exists)
        snapshot(app, "prononciation-faute")

        tap(app.buttons["pronunciation-mic"])
        tap(app.buttons["pronunciation-mic"])
        tap(app.buttons["pronunciation-next"])
        XCTAssertTrue(app.staticTexts["pronunciation-progress"].label.hasPrefix("Phrase 2 sur"))

        tap(app.buttons["session-quit"])
        XCTAssertTrue(app.buttons["start-pronunciation"].waitForExistence(timeout: 5))
    }

    /// Le test de vocabulaire du placement, sans serveur : on connaît les mots
    /// courants, puis plus rien, et le test s'arrête avant la fin. Le résultat reste
    /// quand on revient.
    func testPlacementVocabulary() throws {
        let app = launch(store: newStore(), lesson: 1)
        // Sans PC réglé, Aujourd'hui le signale au-dessus du test.
        XCTAssertTrue(app.descendants(matching: .any)["server-line"].waitForExistence(timeout: 5))
        tap(app.buttons["start-placement"])
        tap(app.buttons["placement-start"])
        let word = app.staticTexts["vocab-test-word"]
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        snapshot(app, "placement-vocabulaire")

        let known = app.buttons["vocab-test-known"], unknown = app.buttons["vocab-test-unknown"]
        var answered = 0
        while known.exists, answered < 80 {
            (answered < 16 ? known : unknown).tap()
            answered += 1
        }
        XCTAssertTrue(app.staticTexts["vocab-test-estimate"].waitForExistence(timeout: 5))
        XCTAssertLessThan(answered, 80, "le test aurait dû s'arrêter avant la fin")
        snapshot(app, "placement-vocabulaire-resultat")

        tap(app.buttons["session-quit"])
        let row = app.buttons["start-placement"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Vocabulaire : environ"), row.label)
        tap(row)
        XCTAssertTrue(app.staticTexts["vocab-test-estimate"].waitForExistence(timeout: 5))
    }

    /// Une installation neuve : l'accueil, le PC (en ligne, faux serveur), la voix, puis
    /// le test de niveau s'ouvre de lui-même. Quitté, l'accueil ne revient pas.
    func testWelcomeLeadsToPlacement() throws {
        let app = launch(store: newStore(), lesson: 1, fakeServer: true, welcome: true)
        XCTAssertTrue(app.staticTexts["welcome-title"].waitForExistence(timeout: 5))
        snapshot(app, "accueil-bienvenue")
        tap(app.buttons["welcome-start"])
        XCTAssertTrue(app.descendants(matching: .any)["welcome-server-online"].waitForExistence(timeout: 5))
        snapshot(app, "accueil-pc")
        tap(app.buttons["welcome-server-next"])
        snapshot(app, "accueil-voix")

        let allow = app.buttons["welcome-voice-allow"]
        if allow.waitForExistence(timeout: 3) {
            allow.tap()
            // Les deux alertes du système : micro, puis reconnaissance vocale.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for _ in 0..<2 {
                let button = springboard.alerts.buttons.matching(
                    NSPredicate(format: "label IN %@", ["Allow", "Autoriser", "OK"])).firstMatch
                if button.waitForExistence(timeout: 5) { button.tap() }
            }
        }
        tap(app.buttons["welcome-finish"])
        XCTAssertTrue(app.buttons["placement-start"].waitForExistence(timeout: 5))
        snapshot(app, "accueil-test")

        tap(app.buttons["session-quit"])
        XCTAssertTrue(app.buttons["start-placement"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["server-line"].exists, "le faux serveur est en ligne")
        app.terminate()
        // Sans l'argument qui force l'accueil : c'est le réglage enregistré qui décide.
        if let index = app.launchArguments.firstIndex(of: "-welcomeDone") {
            app.launchArguments.removeSubrange(index...(index + 1))
        }
        app.launch()
        XCTAssertTrue(app.buttons["start-placement"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["welcome-title"].exists)
    }

    /// Le placement entier avec le faux serveur : le vocabulaire, des défis (le premier
    /// tapé, avec un accent, les autres « Je ne sais pas »), la conversation de
    /// calibrage, les sons, le résultat, la validation.
    /// Tout raté : on descend jusqu'en A0. Validé, le test quitte l'accueil et reste
    /// dans les Réglages.
    func testPlacementChallenges() throws {
        let app = launch(store: newStore(), lesson: 1, fakeServer: true)
        tap(app.buttons["start-placement"])
        tap(app.buttons["placement-start"])
        let unknown = app.buttons["vocab-test-unknown"]
        XCTAssertTrue(unknown.waitForExistence(timeout: 5))
        while unknown.exists { unknown.tap() }
        tap(app.buttons["placement-challenges"])

        let field = app.textViews["challenge-answer"].exists ? app.textViews["challenge-answer"]
                                                              : app.textFields["challenge-answer"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("est")
        app.buttons["accent-á"].tap()
        XCTAssertTrue(app.buttons["challenge-submit"].isEnabled)
        snapshot(app, "placement-defi")
        app.buttons["challenge-submit"].tap()

        let calibration = app.buttons["calibration-start"]
        var skipped = 0
        while !calibration.exists, skipped < 40 {
            let skip = app.buttons["challenge-skip"]
            if skip.waitForExistence(timeout: 5) { skip.tap() }
            skipped += 1
        }
        XCTAssertTrue(calibration.waitForExistence(timeout: 5))
        snapshot(app, "placement-calibrage-intro")

        // La conversation de calibrage : une réponse, puis Terminer et Continuer.
        calibration.tap()
        XCTAssertTrue(app.staticTexts["conversation-intro"].waitForExistence(timeout: 5))
        tap(app.buttons["conversation-mic"])
        tap(app.buttons["conversation-mic"])
        XCTAssertTrue(app.staticTexts["¡Vaya! ¿Has dormido mal?"].waitForExistence(timeout: 5))
        snapshot(app, "placement-calibrage")
        tap(app.buttons["conversation-end"])
        tap(app.buttons["calibration-continue"])

        // Les sons : six phrases lues, le faux juge rate le premier r de chacune.
        tap(app.buttons["sounds-start"])
        XCTAssertTrue(app.staticTexts["sounds-sentence"].waitForExistence(timeout: 5))
        snapshot(app, "placement-sons")
        let mic = app.buttons["sounds-mic"]
        var read = 0
        while mic.exists, read < 6 {
            mic.tap()
            mic.tap()
            read += 1
        }

        let proposed = app.staticTexts["placement-proposed"]
        XCTAssertTrue(proposed.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["placement-calibration"].exists)
        XCTAssertTrue(app.staticTexts["placement-sounds"].exists)
        XCTAssertEqual(proposed.label, "Niveau A0")
        snapshot(app, "placement-resultat")

        tap(app.buttons["placement-validate"])
        XCTAssertTrue(app.staticTexts["placement-completed"].waitForExistence(timeout: 5))
        snapshot(app, "placement-valide")
        tap(app.buttons["placement-close"])
        XCTAssertTrue(app.buttons["block-surgery"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["start-placement"].exists)

        // Le placement validé, la séance adaptative du jour apparaît sur l'accueil : le
        // bandeau et « Au programme ». Le bouton du bandeau ouvre le prochain bloc.
        XCTAssertTrue(app.buttons["block-surgery"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["block-absorption"].isEnabled, "l'ordre est fixe")
        snapshot(app, "seance-adaptative")
        tap(app.buttons["start-adaptive"])
        // Le bloc 1 : la micro-leçon de l'objectif, puis les sons (faux serveur).
        tap(app.buttons["surgery-microlesson"])
        XCTAssertTrue(app.staticTexts["Exemples"].waitForExistence(timeout: 5))
        snapshot(app, "seance-micro-lecon")
        tap(app.buttons["microlesson-done"])
        tap(app.buttons["surgery-sounds"])
        XCTAssertTrue(app.staticTexts["pronunciation-progress"].waitForExistence(timeout: 5))
        tap(app.buttons["session-quit"])
        XCTAssertTrue(app.buttons["surgery-microlesson"].waitForExistence(timeout: 5))
        snapshot(app, "seance-chirurgie")
        // Un seul bouton, qui enchaîne sur le bloc suivant sans repasser par l'accueil.
        XCTAssertEqual(app.buttons["block-continue"].label, "Continuer · Absorption")
        tap(app.buttons["block-continue"])
        // Le texte imaginaire, préparé dès l'écran de la séance : la traduction à la
        // demande, les mots nouveaux annoncés.
        XCTAssertTrue(app.staticTexts["absorption-sentence-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["absorption-fr-1"].exists)
        tap(app.buttons["absorption-reveal-1"])
        XCTAssertTrue(app.staticTexts["absorption-fr-1"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.descendants(matching: .any)["absorption-new-words"].exists)
        XCTAssertTrue(app.buttons["absorption-play-all"].exists)
        snapshot(app, "seance-absorption")
        tap(app.buttons["block-continue"])
        // Le bloc 3 : le jeu de rôle, une réponse, puis le récapitulatif et l'objectif jugé.
        // Rien n'y est fait encore : le bouton passe le bloc.
        XCTAssertTrue(app.buttons["roleplay-start"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["block-continue"].label, "Passer · Automatisation")
        tap(app.buttons["roleplay-start"])
        XCTAssertTrue(app.staticTexts["conversation-intro"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["conversation-intro"].label.hasPrefix("Jeu de rôle"))
        tap(app.buttons["conversation-mic"])
        tap(app.buttons["conversation-mic"])
        XCTAssertTrue(app.staticTexts["¡Vaya! ¿Has dormido mal?"].waitForExistence(timeout: 5))
        // Un débutant (A0) peut le dire en français : la prise se distingue d'une réponse,
        // et la phrase espagnole s'affiche dessous, à répéter (chantier 2).
        tap(app.buttons["conversation-ask"])
        tap(app.buttons["conversation-mic"])
        XCTAssertTrue(app.descendants(matching: .any)["learner-ask"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["recast-text"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["recast-text"].label, "Estoy cansado")
        XCTAssertTrue(app.staticTexts["Répète la phrase, ou réponds autrement (2 sur 6)"].exists,
                      "une prise en français n'est pas une réponse")
        snapshot(app, "seance-conversation-demande")
        tap(app.buttons["conversation-end"])
        XCTAssertTrue(app.descendants(matching: .any)["recap-objective-use"].firstMatch.waitForExistence(timeout: 5))
        // La phrase dite en français revient au récapitulatif, avec son espagnol.
        let searched = app.descendants(matching: .any)["recap-searched-word"].firstMatch
        XCTAssertTrue(searched.exists)
        XCTAssertTrue(searched.label.contains("Estoy cansado"), searched.label)
        snapshot(app, "seance-conversation-recap")
        tap(app.buttons["recap-close"])
        let tally = app.descendants(matching: .any)["roleplay-tally"]
        XCTAssertTrue(tally.waitForExistence(timeout: 5))
        XCTAssertTrue(tally.label.contains("1 emploi réussi sur 2"), tally.label)
        snapshot(app, "seance-conversation")
        XCTAssertEqual(app.buttons["block-continue"].label, "Continuer · Automatisation")
        tap(app.buttons["block-continue"])

        // Le bloc 4 : la rafale (décompte, une réponse, récapitulatif), puis l'écrit.
        tap(app.buttons["automation-speed"])
        XCTAssertTrue(app.staticTexts["conversation-countdown"].waitForExistence(timeout: 5))
        tap(app.buttons["conversation-mic"])
        tap(app.buttons["conversation-mic"])
        XCTAssertTrue(app.staticTexts["¡Vaya! ¿Has dormido mal?"].waitForExistence(timeout: 5))
        // Le faux micro entend la voix tout de suite : une réponse réflexe.
        let reflex = app.descendants(matching: .any)["reflex-badge"].firstMatch
        XCTAssertTrue(reflex.waitForExistence(timeout: 5))
        XCTAssertTrue(reflex.label.hasPrefix("Réflexe"), reflex.label)
        snapshot(app, "seance-rafale")
        tap(app.buttons["conversation-end"])
        // La rafale ne vise pas l'objectif : le récapitulatif n'en parle pas. Il dit le réflexe.
        XCTAssertTrue(app.buttons["recap-close"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["reflex-average"].label.hasPrefix("Tu prends la parole en"))
        XCTAssertFalse(app.descendants(matching: .any)["recap-objective-use"].firstMatch.exists)
        tap(app.buttons["recap-close"])

        tap(app.buttons["automation-writing"])
        let writing = app.textViews["writing-text"]
        XCTAssertTrue(writing.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["writing-submit"].isEnabled, "moins de 80 mots")
        writing.tap()
        writing.typeText(Array(repeating: "Ayer fui al mercado y compre pan.", count: 12).joined(separator: " "))
        XCTAssertTrue(app.staticTexts["writing-count"].label.hasPrefix("84 mots"), app.staticTexts["writing-count"].label)
        snapshot(app, "seance-ecrit")
        tap(app.buttons["writing-submit"])
        XCTAssertTrue(app.staticTexts["recap-corrected-text"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["recap-objective-use"].firstMatch.exists)
        // Le faux correcteur relève ser/estar, déjà relevé par le faux partenaire de conversation.
        let recurring = app.descendants(matching: .any)["recap-recurring"].firstMatch
        XCTAssertTrue(recurring.exists)
        XCTAssertTrue(recurring.label.contains("ser/estar — déjà relevé dans"), recurring.label)
        snapshot(app, "seance-ecrit-correction")
        tap(app.buttons["writing-close"])
        XCTAssertTrue(app.buttons["automation-writing"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["automation-writing"].label.contains("Corrigé"), app.buttons["automation-writing"].label)
        snapshot(app, "seance-automatisation")
        XCTAssertEqual(app.buttons["block-continue"].label, "Terminer la séance")
        tap(app.buttons["block-continue"])
        // La séance finie, retour à l'accueil.
        XCTAssertTrue(app.descendants(matching: .any)["adaptive-done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["block-absorption"].label.contains("Fait"), app.buttons["block-absorption"].label)
        XCTAssertTrue(app.buttons["new-cycle"].exists)
        snapshot(app, "seance-faite")

        tap(app.buttons["open-settings"])
        XCTAssertTrue(app.buttons["settings-placement"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings-placement"].label.contains("Niveau A0"))
        tap(app.buttons["settings-done"])

        // Les trois autres onglets, avec un placement validé et un cycle fait.
        app.tabBars.buttons["Parcours"].tap()
        XCTAssertTrue(app.buttons["parcours-open-today"].waitForExistence(timeout: 5))
        snapshot(app, "onglet-parcours")
        app.tabBars.buttons["Révision"].tap()
        snapshot(app, "onglet-revision")
        app.tabBars.buttons["Progrès"].tap()
        snapshot(app, "onglet-progres")
        app.tabBars.buttons["Parcours"].tap()
        tap(app.buttons["parcours-open-today"])
        XCTAssertTrue(app.buttons["new-cycle"].waitForExistence(timeout: 5))
    }

    func testWeeklyReviewWithoutExercises() throws {
        let app = launch(store: newStore(), lesson: 7)
        XCTAssertTrue(app.buttons["start-session"].waitForExistence(timeout: 5))
        // Trois étapes, sans les deux exercices.
        XCTAssertEqual(app.buttons["start-session"].value as? String, "Étape 1 sur 3 · Découverte")
        snapshot(app, "11-revision-accueil")

        tap(app.buttons["start-session"])
        tap(app.buttons["stage-action"])
        // Texte non fourni pour la leçon 7 : la synthèse et le texte renvoient au livre.
        XCTAssertTrue(app.otherElements["book-notice"].waitForExistence(timeout: 5)
                      || app.staticTexts["book-notice"].exists)
        snapshot(app, "12-revision-comprehension")
        tap(app.buttons["stage-footer"])
        XCTAssertEqual(app.buttons["stage-action"].label, "Valider la séance")
        tap(app.buttons["stage-action"])
        XCTAssertTrue(app.staticTexts["today-done"].waitForExistence(timeout: 5))
        snapshot(app, "13-revision-validee")
    }

    func testMissingExercisesDoneInBook() throws {
        // Leçon 3 : pas de texte fictif, donc exercice 1 partiel et exercice 2 non importé.
        let app = launch(store: newStore(), lesson: 3)
        tap(app.buttons["start-session"])
        tap(app.buttons["stage-action"])
        tap(app.buttons["stage-footer"])
        tap(app.buttons["stage-action"])

        XCTAssertTrue(app.buttons["done-in-book"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["stage-footer"].isEnabled)
        snapshot(app, "14-exercice1-manquant")
        tap(app.buttons["done-in-book"])
        tap(app.buttons["stage-footer"])

        XCTAssertTrue(app.buttons["done-in-book"].waitForExistence(timeout: 5))
        snapshot(app, "15-exercice2-non-importe")
        tap(app.buttons["done-in-book"])
        tap(app.buttons["stage-footer"])
        XCTAssertTrue(app.staticTexts["today-done"].waitForExistence(timeout: 5))
    }
}

/// Vérification sur les **vrais** textes embarqués, qui ne sont pas versionnés : ignorée
/// par défaut. `TEST_RUNNER_ASSIMIL_REAL_TEXT=1 xcodebuild test …` pour la lancer.
final class RealTextUITests: XCTestCase {

    func testLessonOneExerciseTwoOnRealText() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ASSIMIL_REAL_TEXT"] == "1",
                          "textes réels non demandés")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["ASSIMIL_STORE"] = FileManager.default.temporaryDirectory
            .appendingPathComponent("assimil-real-\(UUID().uuidString).store").path
        app.launchArguments += ["-currentLesson", "1", "-welcomeDone", "YES"]
        app.launch()

        func tap(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 5), "absent : \(element)")
            let footer = app.buttons["stage-footer"]
            var swipes = 0
            while !element.isHittable
                    || (element.identifier != "stage-footer" && footer.exists
                        && element.frame.maxY > footer.frame.minY - 60),
                  swipes < 6 {
                app.swipeUp(velocity: .slow)
                swipes += 1
            }
            if swipes > 0 { Thread.sleep(forTimeInterval: 1) }
            element.tap()
        }

        tap(app.buttons["start-session"])
        tap(app.buttons["stage-action"])
        tap(app.buttons["stage-footer"])
        tap(app.buttons["stage-action"])
        for n in 1...5 {
            tap(app.buttons["reveal-\(n)"])
            tap(app.buttons["assess-knew-\(n)"])
        }
        tap(app.buttons["stage-footer"])

        XCTAssertTrue(app.textFields["blank-1-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["book-notice"].exists)
        let first = XCTAttachment(screenshot: app.screenshot())
        first.name = "reel-exercice2"
        first.lifetime = .keepAlways
        add(first)

        tap(app.buttons["reveal-fill-2"])
        let revealed = XCTAttachment(screenshot: app.screenshot())
        revealed.name = "reel-exercice2-correction"
        revealed.lifetime = .keepAlways
        add(revealed)
    }
}

private extension XCUIElement {
    func tapIfExists() {
        if exists { tap() }
    }

    func clearAndType(_ text: String) {
        tap()
        if let current = value as? String, !current.isEmpty, current != placeholderValue {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}
