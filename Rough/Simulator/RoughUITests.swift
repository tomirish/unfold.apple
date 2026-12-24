import XCTest

/// Uses the app roughly until the time is up, and marks each part for rough_sim.py, which runs the
/// stand-in server, does the measuring and judges it. What this test itself checks: that the app
/// runs, and that a book that was playing still plays, or says why not.
@MainActor
final class RoughUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var app: XCUIApplication!
    private var state: UInt64 = 1
    private var end = Date.distantFuture

    private func roll(_ sides: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state >> 1) % sides
    }

    func testRough() throws {
        continueAfterFailure = true
        state = UInt64(env["ROUGH_SEED"] ?? "")! &* 0x9E37_79B9_7F4A_7C15 | 1
        end = Date().addingTimeInterval(Double(env["ROUGH_SECONDS"] ?? "")!)
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["ROUGH_PORT"] = env["ROUGH_PORT"]
        mark("launch")
        app.launch()
        signInIfAsked()
        XCTAssert(app.buttons["Library"].firstMatch.waitForExistence(timeout: 30), "the library never came")
        library()
        var lap = 1
        // Another lap takes a minute and a half, and the quiet part at the end two and a half.
        while lap <= 2 || end.timeIntervalSinceNow > 240 {
            manyFiles("Made-up Book 5")
            manyFiles("Made-up Book 45")
            manyChapters("Made-up Book 0")
            roughly()
            if lap == 1 {
                calm()
                slowPress()
            }
            press("Pause")
            sleep(2)
            closePlayer()
            mark("lap-\(lap)")
            lap += 1
            guard isAlive() else { return }
        }
        quiet()
        mark("end")
    }

    // MARK: The parts

    private func signInIfAsked() {
        let address = app.textFields["Server address"]
        guard address.waitForExistence(timeout: 5) else { return }
        address.tap()
        address.typeText("books.example.com\n")
        app.textFields["Username"].typeText("reader\n")
        app.secureTextFields["Password"].typeText("made-up\n")
        // iOS may offer to keep the password.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if system.buttons["Not Now"].waitForExistence(timeout: 4) { system.buttons["Not Now"].tap() }
    }

    /// Six hundred books, thrown up and down while the covers come in.
    private func library() {
        mark("library")
        press("Library")
        sleep(2)
        let list = app.scrollViews.containing(NSPredicate(format: "label BEGINSWITH 'Made-up Book'")).firstMatch
        guard list.waitForExistence(timeout: 10) else { return _ = miss("library") }
        for _ in 0..<6 { list.swipeUp(velocity: .fast) }
        for _ in 0..<7 { list.swipeDown(velocity: .fast) }
    }

    private func manyFiles(_ title: String) {
        mark("many-files")
        guard play(title) else { return }
        for _ in 0..<5 { press("Next Chapter") }
        press("Previous Chapter")
        sleep(2)
        closePlayer()
    }

    private func manyChapters(_ title: String) {
        mark("many-chapters")
        guard play(title) else { return }
        press("Chapters")
        sleep(1)
        for i in 0..<5 {
            // Looked up each time: the list goes when the sheet is thrown away.
            guard let list = app.collectionViews.allElementsBoundByIndex.last(where: { $0.exists && $0.isHittable }) else { break }
            if i < 3 { list.swipeUp(velocity: .fast) } else { list.swipeDown(velocity: .fast) }
        }
        press("Done")
        press("Close")
        _ = play(title)
    }

    /// Taps, folds, turns and a connection that comes and goes, for 40 seconds.
    private func roughly() {
        mark("rough")
        let until = min(end, Date().addingTimeInterval(40))
        while Date() < until {
            switch roll(16) {
            case 0, 1: tell("weather=\(["good", "slow", "lossy", "gone", "broken"][roll(5)])")
            case 2, 3: fold([0, 180, 90][roll(3)])
            case 4: turn([.portrait, .landscapeLeft, .landscapeRight][roll(3)])
            case 5, 6: press("Forward 30 Seconds")
            case 7: press("Back 15 Seconds")
            case 8: press("Next Chapter")
            case 9: press("Previous Chapter")
            case 10, 11: press(roll(2) == 0 ? "Pause" : "Play")
            case 12: press(["Chapters", "Bookmarks", "Sleep Timer", "Up Next"][roll(4)])
            case 13: press("Done")
            case 14 where roll(2) == 0: press(["Home", "Library", "Stats", "Profile"][roll(4)])
            case 14:
                leave()
                app.activate()
            default: press("Add Bookmark")
            }
            if app.buttons["OK"].exists { press("OK") }
            guard app.state == .runningForeground || app.wait(for: .runningForeground, timeout: 10) else { return }
        }
        tell("weather=good")
        turn(.portrait)
        fold(180)
        press("Done")
        press("Close")
    }

    /// A good connection and nobody touching it: the book has to go on.
    private func calm() {
        guard play("Made-up Book 0") else { return }
        sleep(5)
        mark("calm")
        sleep(35)
        mark("calm-over")
        if !app.buttons["Pause"].firstMatch.exists {
            let words = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("Couldn't") || $0.contains("connection") }
            tell("stopped=\(words.isEmpty ? "no-reason-shown" : "reason-shown")")
            XCTAssertFalse(words.isEmpty, "the book stopped and nothing says why")
        }
    }

    /// A slow finger in the player's menu while the book plays: each choice has to count. A lost one leaves
    /// the menu open and nothing else happens.
    private func slowPress() {
        guard play("Made-up Book 0") else { return }
        press("Play")
        mark("slow-press")
        let choice = app.buttons["Book Details"].firstMatch
        let details = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Narrator'")).firstMatch
        var tried = 0, lost = 0
        for _ in 0..<4 {
            press("More")
            guard choice.waitForExistence(timeout: 5) else { _ = miss("menu"); continue }
            sleep(1)
            // Beside the player the same choice closes the details again.
            let wereOpen = details.exists
            choice.press(forDuration: 1.3)
            sleep(1)
            tried += 1
            if choice.exists || details.exists == wereOpen {
                lost += 1
                _ = miss("slow-press")
                // A quick tap counts, and closes the menu.
                if choice.exists { choice.tap() }
                sleep(1)
            }
            press("Done")
            sleep(1)
        }
        mark("slow-press-over")
        XCTAssert(tried > 0, "the player's menu never opened")
        if lost > 0 { tell("lost=\(lost)-of-\(tried)") }
    }

    /// Paused on screen, paused in the background, and playing in the background.
    private func quiet() {
        guard play("Made-up Book 0") else { return }
        press("Pause")
        mark("paused-on-screen")
        sleep(30)
        leave()
        mark("paused-in-background")
        sleep(30)
        mark("back")
        app.activate()
        _ = app.buttons["Play"].firstMatch.waitForExistence(timeout: 10)
        press("Play")
        sleep(3)
        leave()
        mark("playing-in-background")
        sleep(35)
        mark("back")
        app.activate()
        _ = app.buttons["Pause"].firstMatch.waitForExistence(timeout: 10)
        press("Pause")
        sleep(3)
    }

    // MARK: Hands

    /// Finds a book by its name, opens it and plays it. The player is up afterwards.
    private func play(_ title: String) -> Bool {
        guard isAlive() else { return false }
        let search = app.buttons.matching(NSPredicate(format: "label == 'Search'"))
        for _ in 0..<3 where !search.allElementsBoundByIndex.contains(where: { $0.isHittable }) { back() }
        press("Search")
        sleep(1)
        for _ in 0..<2 where !app.searchFields.firstMatch.isHittable { back() }
        let field = app.searchFields.firstMatch
        guard field.waitForExistence(timeout: 5) else {
            return miss("search")
        }
        field.tap()
        let clear = field.buttons["Clear text"]
        if clear.exists { clear.tap() }
        // Return puts the keyboard away, which would cover the book's button.
        field.typeText(title + "\n")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
        guard row.waitForExistence(timeout: 10) else { return miss("book") }
        row.tap()
        let start = app.buttons.matching(NSPredicate(format: "label IN {'Resume', 'Play', 'Listen Again', 'Now Playing'}"))
        guard start.firstMatch.waitForExistence(timeout: 20) else { return miss("book-page") }
        // The mini player has a Play of its own, a small one.
        var button: XCUIElement?
        for _ in 0..<4 {
            button = start.allElementsBoundByIndex.first { $0.frame.width > 100 && $0.isHittable }
            if button != nil { break }
            app.swipeUp(velocity: .slow)
        }
        guard let button else { return miss("play") }
        button.tap()
        return app.buttons["Next Chapter"].waitForExistence(timeout: 25) || miss("player")
    }

    /// Leaves a picture of what was there instead.
    private func miss(_ what: String) -> Bool {
        misses += 1
        tell("missed=\(what)")
        if let folder = env["ROUGH_FOLDER"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/missed-\(misses)-\(what).png"))
        }
        return false
    }
    private var misses = 0

    private func closePlayer() {
        press("Close")
        sleep(1)
    }

    private func back() {
        for label in ["Done", "Close", "Cancel", "BackButton", "Back", "Search"] {
            let found = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label)).firstMatch
            if found.exists, found.isHittable {
                found.tap()
                sleep(1)
                return
            }
        }
    }

    /// Taps the button that can be touched, not the one behind it. One that isn't there is fine. One that
    /// moves away under the finger is tried again, and after three times left alone, with a note.
    private func press(_ label: String) {
        isPressing = true
        defer { isPressing = false }
        for _ in 0..<3 {
            settle(label)
            hasMovedAway = false
            app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.first { $0.isHittable }?.tap()
            if !hasMovedAway { return }
            isMoving = true
        }
        tell("skipped=\(label.replacing(" ", with: "-"))")
    }
    private var isPressing = false
    private var hasMovedAway = false

    /// While the screen turns or folds, a button may have no place to touch: that is no failure as long as
    /// Unfold runs. XCTExpectFailure is not for this: it ends the test at the first one.
    override func record(_ issue: XCTIssue) {
        let words = issue.compactDescription
        guard isPressing, words.contains("hittability") || words.contains("Failed to tap"), app.state == .runningForeground else {
            return super.record(issue)
        }
        hasMovedAway = true
        print("moved away: \(words)")
    }

    /// Waits until a button stays where it is, for three seconds at most: a fold or a turn moves it for a while.
    private func settle(_ label: String) {
        guard isMoving else { return }
        isMoving = false
        let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        var last = CGRect.null
        for _ in 0..<10 {
            let now = button.exists ? button.frame : .null
            if now == last { return }
            last = now
            usleep(300_000)
        }
    }
    /// The screen was folded or turned since the last tap.
    private var isMoving = false

    private func turn(_ way: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = way
        isMoving = true
    }

    private func fold(_ degrees: Double) {
        isMoving = true
        XCUIDevice.shared.hinge?.angle = degrees * .pi / 180
    }

    /// Puts another app in front. The Home button does nothing on an iPhone Duo's simulator, and what was
    /// measured as the background there was Unfold on screen. Unfold itself tells the stand-in when it left.
    private func leave() { XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate() }

    private func isAlive() -> Bool {
        let isRunning = app.state == .runningForeground
        XCTAssert(isRunning, "Unfold is not running")
        return isRunning
    }

    // MARK: Telling

    private func mark(_ part: String) { tell("mark=\(part)") }

    private func tell(_ query: String) {
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(env["ROUGH_PORT"]!)/__ctl?\(query)")!) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 10)
    }
}
