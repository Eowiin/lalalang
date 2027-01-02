import XCTest

/// Les leçons, étape par étape, sur un faux serveur. Chaque écran laisse une capture. Deux
/// suites : Xcode répartit les classes entre les simulateurs, pas les tests d'une classe.
class LessonUITestCase: XCTestCase {
    fileprivate var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    fileprivate func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)  // la fin de l'animation
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    fileprivate func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "absent : \(element)", line: line)
        var swipes = 0
        // Sous la bande du bas, même vide, un élément caché passe pour « touchable ».
        let bottom = app.windows.firstMatch.frame.maxY - 120
        func covered() -> Bool {
            element.identifier.hasPrefix("choice") && element.frame.maxY > bottom
                || element.elementType == .textView && element.frame.midY > bottom
        }
        while !element.isHittable || covered(), swipes < 8 { app.swipeUp(velocity: .slow); swipes += 1 }
        element.tap()
    }

    fileprivate func next() { tap(app.buttons["lesson-next"]) }

    /// La première bonne réponse encore à donner.
    fileprivate func answerAll(_ count: Int) {
        for n in 0..<count { tap(app.buttons.matching(identifier: "choice-right").element(boundBy: n)) }
    }

    fileprivate func launch(store: String = "lesson-ui-\(UUID().uuidString)", dayOffset: Int = 0) {
        app = XCUIApplication()
        app.launchArguments += ["-welcomeDone", "YES"]
        app.launchEnvironment["ASSIMIL_FAKE_SERVER"] = "1"
        app.launchEnvironment["ASSIMIL_DAY_OFFSET"] = "\(dayOffset)"
        app.launchEnvironment["ASSIMIL_STORE"] = FileManager.default.temporaryDirectory
            .appendingPathComponent(store + ".store").path
        app.launch()
    }

    /// La fiche d'une unité, par la liste des unités.
    fileprivate func openUnit(_ unit: String) {
        tap(app.buttons["path-units"])
        tap(app.buttons["jump-\(unit)"])
        Thread.sleep(forTimeInterval: 1)  // le chemin défile jusqu'à elle
        tap(app.buttons["unit-\(unit)"])
    }

    fileprivate func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }

    /// Une app neuve, la leçon ouverte à cette étape, depuis le chemin.
    fileprivate func open(step: Int, lesson: String = "l1", home: Bool = false) {
        launch()
        if home { snapshot("00-parcours") }
        openUnit("a1_manger_dehors")
        if home { snapshot("00-unite") }
        tap(app.buttons["open-a1_manger_dehors/\(lesson)"])
        if step == 0 {
            snapshot("01-lecon")
            tap(app.buttons["lesson-continue"])
        } else {
            tap(app.buttons["lesson-step-\(step)"])
        }
    }

    fileprivate func assertDone(_ step: Int) {
        let row = app.buttons["lesson-step-\(step)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, "Fait")
        snapshot("2\(step)-retour")
    }
}

/// Écouter, comprendre, lire, et le test final.
final class LessonUITests: LessonUITestCase {
    func testListen() {
        open(step: 0)
        snapshot("02-ecouter")
        tap(app.buttons["lesson-play"])
        answerAll(1)
        snapshot("03-idee")
        next()
        answerAll(3)
        snapshot("04-questions")
        next()
        snapshot("05-texte")
        next()
        assertDone(0)
    }

    func testUnderstand() {
        open(step: 1)
        snapshot("06-mots")
        next()
        snapshot("07-retrouver")
        for _ in 0..<10 { answerAll(1); next() }
        snapshot("08-grammaire")
        next()
        answerAll(3)
        snapshot("09-reconnaitre")
        next()
        assertDone(1)
    }

    /// La leçon 2, depuis l'accueil : lire la carte, puis l'avoir sous les yeux pour
    /// écrire. L'étape finie compte dans la série.
    func testReadAndHome() {
        open(step: 5, lesson: "l2", home: true)
        snapshot("20-lire")
        tap(app.buttons["reading-again"])
        tap(app.buttons["reading-close"])
        XCTAssertFalse(app.buttons["reading-translate"].exists)
        answerAll(3)
        snapshot("21-lu")
        app.swipeDown(velocity: .fast)
        tap(app.buttons["reading-translate"])
        XCTAssertTrue(app.staticTexts["reading-french"].waitForExistence(timeout: 5))
        snapshot("22-traduction")
        next()
        assertDone(5)
        tap(app.buttons["lesson-step-3"])
        for (n, word) in ["hay", "hay", "segundo"].enumerated() {
            tap(app.textFields["blank-\(n)"])
            app.textFields["blank-\(n)"].typeText(word + "\n")
        }
        next()
        XCTAssertTrue(app.staticTexts["reading-text"].waitForExistence(timeout: 5))
        snapshot("23-ecrire-carte")
        tap(app.textViews["lesson-text"])
        app.textViews["lesson-text"].typeText("De primero, una sopa.")
        snapshot("24-ecrire-clavier")
        for _ in 0..<2 { back(); Thread.sleep(forTimeInterval: 1) }
        XCTAssertEqual(app.staticTexts["streak"].value as? String, "1 jour de suite")
        XCTAssertFalse(app.buttons["block-surgery"].exists)
        snapshot("25-accueil-apres")
    }

    /// La mission écrite de la leçon 3 : un message, sa traduction, une réponse corrigée.
    func testWrittenMission() {
        open(step: 4, lesson: "l3")
        snapshot("30-mission-ecrite")
        tap(app.buttons["writing-translate"])
        tap(app.textViews["lesson-text"])
        app.textViews["lesson-text"].typeText("Prefiero la carne. Casa Rosa, a las dos.")
        app.buttons["OK"].tap()
        next()
        XCTAssertTrue(app.staticTexts["Mission réussie"].waitForExistence(timeout: 5))
        snapshot("31-mission-ecrite-finie")
        next()
        assertDone(4)
    }

    /// Le test final de l'unité, puis l'unité déjà sue depuis Parcours.
    func testFinalTest() {
        open(step: 6, lesson: "l5")
        passTest()
        assertDone(6)
        back()
        openUnit("a1_mon_temps_libre")
        tap(app.buttons["unit-test"])
        passTest()
        Thread.sleep(forTimeInterval: 1)
        // Les Progrès suivent : l'unité sue, et celle dont une leçon est commencée.
        app.tabBars.buttons["Progrès"].tap()
        XCTAssertTrue(app.staticTexts["Vers A1, 1 sur 14, Une unité finie, et sa phrase est acquise."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "en cours, 0 leçon sur 5")).firstMatch.exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ", acquise")).count, 1)
        snapshot("43-progres")
        app.swipeUp(); app.swipeUp()
        snapshot("44-progres-bas")
        app.tabBars.buttons["Parcours"].tap()
        openUnit("a1_mon_temps_libre")
        XCTAssertEqual(app.buttons["open-a1_mon_temps_libre/l1"].value as? String, "Faite")
        XCTAssertFalse(app.buttons["unit-test"].exists)
        XCTAssertFalse(app.buttons["unit-continue"].exists)
        snapshot("42-unite-sue")
    }

    private func passTest() {
        tap(app.buttons["lesson-play"])
        answerAll(3)
        next()
        XCTAssertTrue(app.staticTexts["reading-text"].waitForExistence(timeout: 5))
        answerAll(3)
        snapshot("40-test-lecture")
        next()
        XCTAssertEqual(app.staticTexts["test-score"].label, "6 sur 6")
        snapshot("41-test-reussi")
        next()
    }
}

/// Dire, écrire et la mission orale.
final class LessonOutputUITests: LessonUITestCase {
    func testSay() {
        open(step: 2)
        snapshot("10-dire")
        for n in 0..<12 {
            tap(app.buttons["lesson-mic"]); tap(app.buttons["lesson-mic"])
            if n < 3 { XCTAssertTrue(app.buttons["lesson-next"].waitForExistence(timeout: 5)); snapshot("11-dire-\(n)") }
            next()
        }
        next()
        assertDone(2)
    }

    func testWrite() {
        open(step: 3)
        for (n, word) in ["Un", "Un", "Un"].enumerated() {
            tap(app.textFields["blank-\(n)"])
            app.textFields["blank-\(n)"].typeText(word + "\n")
        }
        snapshot("12-completer")
        next()
        tap(app.textViews["lesson-text"])
        app.textViews["lesson-text"].typeText("Una té, por favor.")
        snapshot("13-ecrire")
        app.buttons["OK"].tap()
        next()
        XCTAssertTrue(app.staticTexts["Reprends ton texte"].waitForExistence(timeout: 5))
        snapshot("14-corrige")
        let editor = app.textViews["lesson-text"]
        tap(editor)
        editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "Un té, por favor.")
        app.buttons["OK"].tap()
        next()
        XCTAssertTrue(app.staticTexts["writing-final"].waitForExistence(timeout: 5))
        snapshot("15-ecrit-fini")
        next()
        assertDone(3)
    }

    func testMission() {
        open(step: 4)
        snapshot("16-mission")
        tap(app.buttons["mission-start"])
        tap(app.buttons["mission-help"])
        tap(app.buttons["lesson-mic"]); tap(app.buttons["lesson-mic"])
        XCTAssertTrue(app.buttons["mission-undo"].waitForExistence(timeout: 5))
        snapshot("17-scene")
        // Relire la consigne en pleine scène, puis reprendre là où on en était.
        tap(app.buttons["mission-brief"])
        XCTAssertTrue(app.buttons["mission-resume"].waitForExistence(timeout: 5))
        snapshot("19-consigne")
        tap(app.buttons["mission-resume"])
        XCTAssertTrue(app.buttons["mission-undo"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mission-resume"].exists)
        for _ in 0..<2 {
            XCTAssertTrue(app.buttons["Parler"].waitForExistence(timeout: 5))
            tap(app.buttons["lesson-mic"]); tap(app.buttons["lesson-mic"])
        }
        XCTAssertTrue(app.staticTexts["Mission réussie"].waitForExistence(timeout: 5))
        snapshot("18-reussie")
        next()
        assertDone(4)
    }
}

/// Le chemin lui-même : où il s'ouvre, ses fiches, le retour à la leçon, le rappel.
final class PathUITests: LessonUITestCase {
    private let bar = "a1_manger_dehors"

    /// Une unité neuve propose de commencer ou de passer le test ; commencée, elle ne
    /// propose que de continuer, droit à l'étape suivante.
    func testUnitSheetAndResume() {
        launch()
        XCTAssertTrue(app.buttons["lesson-a1_premiers_contacts/l1"].isHittable)
        XCTAssertFalse(app.buttons["path-back"].exists)
        openUnit(bar)
        XCTAssertEqual(app.buttons["unit-continue"].label, "Commencer cette unité")
        XCTAssertTrue(app.buttons["unit-test"].exists)
        snapshot("50-fiche-neuve")
        tap(app.buttons["unit-continue"])
        // Une leçon neuve s'ouvre sur sa page.
        tap(app.buttons["lesson-step-1"])
        understand()
        assertDone(1)
        back()
        // Le chemin est revenu sur la leçon commencée.
        let stone = app.buttons["lesson-\(bar)/l1"]
        XCTAssertTrue(stone.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(stone.isHittable)
        XCTAssertTrue((stone.value as? String)?.hasPrefix("1 étapes sur") == true, "\(stone.value ?? "")")
        snapshot("51-chemin-en-cours")
        tap(stone)
        XCTAssertEqual(app.buttons["unit-continue"].label, "Continuer")
        XCTAssertFalse(app.buttons["unit-test"].exists)
        snapshot("52-fiche-en-cours")
        tap(app.buttons["unit-continue"])
        XCTAssertTrue(app.buttons["lesson-play"].waitForExistence(timeout: 5), "l'étape suivante s'ouvre")
        back()
        XCTAssertTrue(app.buttons["lesson-step-1"].waitForExistence(timeout: 5), "la quitter ramène à la leçon")
        back()
        // Une autre leçon, sans ordre imposé.
        tap(app.buttons["lesson-\(bar)/l3"])
        XCTAssertEqual(app.buttons["unit-continue"].label, "Commencer la leçon 3")
    }

    func testFarAwayAndBack() {
        launch()
        tap(app.buttons["path-units"])
        snapshot("53-liste")
        tap(app.buttons["jump-a1_un_message_a_un_ami"])
        XCTAssertTrue(app.buttons["path-back"].waitForExistence(timeout: 5))
        snapshot("54-loin")
        for _ in 0..<3 { app.swipeUp() }
        snapshot("55-a2")
        tap(app.buttons["path-back"])
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.buttons["lesson-a1_premiers_contacts/l1"].isHittable)
        XCTAssertFalse(app.buttons["path-back"].exists)
    }

    /// Le lendemain d'une leçon, la révision finie prolonge la série et son rappel s'en va.
    func testReviewReminder() {
        let store = "review-\(UUID().uuidString)"
        launch(store: store)
        XCTAssertFalse(app.buttons["path-review"].exists)
        openUnit(bar)
        tap(app.buttons["open-\(bar)/l1"])
        tap(app.buttons["lesson-step-1"])
        understand()
        assertDone(1)
        app.terminate()
        launch(store: store, dayOffset: 1)
        let reminder = app.buttons["path-review"]
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["streak"].value as? String, "1 jour de suite")
        snapshot("56-rappel")
        tap(reminder)
        var count = 0
        while app.buttons["vocab-show"].waitForExistence(timeout: 2), count < 40 {
            app.buttons["vocab-show"].tap()
            tap(app.buttons["vocab-rate-4"])
            count += 1
        }
        XCTAssertTrue(app.staticTexts["C'est tout pour aujourd'hui"].waitForExistence(timeout: 5))
        back()
        XCTAssertEqual(app.staticTexts["streak"].value as? String, "2 jours de suite")
        XCTAssertFalse(reminder.exists)
    }

    private func understand() {
        next()
        for _ in 0..<10 { answerAll(1); next() }
        next()
        answerAll(3)
        next()
    }
}
