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
        func covered() -> Bool { element.identifier.hasPrefix("choice") && element.frame.maxY > bottom }
        while !element.isHittable || covered(), swipes < 8 { app.swipeUp(velocity: .slow); swipes += 1 }
        element.tap()
    }

    fileprivate func next() { tap(app.buttons["lesson-next"]) }

    /// La première bonne réponse encore à donner.
    fileprivate func answerAll(_ count: Int) {
        for n in 0..<count { tap(app.buttons.matching(identifier: "choice-right").element(boundBy: n)) }
    }

    /// Une app neuve, la leçon ouverte à cette étape, depuis Parcours.
    fileprivate func open(step: Int, lesson: String = "l1", home: Bool = false) {
        app = XCUIApplication()
        app.launchArguments += ["-welcomeDone", "YES"]
        app.launchEnvironment["ASSIMIL_FAKE_SERVER"] = "1"
        app.launchEnvironment["ASSIMIL_STORE"] = FileManager.default.temporaryDirectory
            .appendingPathComponent("lesson-ui-\(UUID().uuidString).store").path
        app.launchEnvironment["ASSIMIL_LESSON_HOME"] = "1"
        app.launch()
        if home { snapshot("00-accueil") }
        app.tabBars.buttons["Parcours"].tap()
        if home { snapshot("00-parcours") }
        tap(app.buttons["unit-a1_manger_dehors"])
        if home { snapshot("00-unite") }
        tap(app.buttons["lesson-a1_manger_dehors/\(lesson)"])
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

    /// La leçon 2, depuis l'accueil de la β : lire la carte, puis l'avoir sous les yeux pour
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
        for _ in 0..<3 { app.navigationBars.buttons.element(boundBy: 0).tap(); Thread.sleep(forTimeInterval: 1) }
        app.tabBars.buttons["Aujourd'hui"].tap()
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
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["unit-test"])
        passTest()
        XCTAssertTrue(app.buttons["lesson-a1_manger_dehors/l1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["unit-test"].exists)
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
