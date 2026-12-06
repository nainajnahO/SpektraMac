import AppKit
import ImageIO
import UniformTypeIdentifiers
import Vision
import XCTest

/// SpektraMac driven as a person drives it, through its accessibility tree: what's greyed out, what
/// a menu item says, how a control looks, and the accessibility audit. They need Automation Mode
/// (CONTRIBUTING.md) and take over the screen while they run.
///
/// Each test starts the app from the film's defaults, in settings of its own (`-UITesting`), and
/// opens photos of its own as Finder's Open With does: the installed app's settings and Open Recent
/// stay as they were (#337).
final class SpektraMacUITests: XCTestCase {
    var app: XCUIApplication!
    /// The test's photos, removed after.
    var folder: URL!

    // MARK: Reset arrows

    /// Each settings group's Reset arrow is greyed out at the film's defaults and works after a
    /// change, and looks different in the two (#285: it was disabled, but drawn as when enabled).
    @MainActor func testResetArrowsAreDisabledAtTheFilmsDefaults() throws {
        try launch()
        defer { quit() }
        // A negative film, printed, so the Print tab shows its groups.
        showTab(.film)
        choose(film: "Kodak Portra 400")
        showSwitch.radioButtons["Print"].click()
        for tab in Tab.allCases {
            showTab(tab)
            // From the film's defaults.
            for reset in resetArrows() where reset.isEnabled {
                reset.click()
            }
            for reset in resetArrows() {
                let group = String(reset.label.dropFirst("Reset ".count))
                XCTAssertFalse(reset.isEnabled, "\(reset.label) at the film's defaults")
                let atDefaults = reset.screenshot().pngRepresentation
                change(group, below: reset)
                XCTAssertTrue(reset.isEnabled, "\(reset.label) after a change")
                XCTAssertNotEqual(reset.screenshot().pngRepresentation, atDefaults,
                                  "\(reset.label) looks the same enabled as disabled")
                reset.click()
                XCTAssertFalse(reset.isEnabled, "\(reset.label) after resetting")
            }
        }
    }

    // MARK: The Print | Film switch

    /// A slide has no print: the switch is greyed out on Velvia 100, and works on a negative.
    @MainActor func testPrintFilmSwitchIsDisabledOnASlide() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        choose(film: "Fujifilm Velvia 100")
        XCTAssertFalse(showSwitch.isEnabled, "the Print | Film switch on a slide")
        choose(film: "Kodak Portra 400")
        XCTAssertTrue(showSwitch.isEnabled, "the Print | Film switch on a negative")
    }

    // MARK: Black-and-white film

    /// A black-and-white film has a Development control, as the print film it's printed on has,
    /// and no Saturation, which is between a colour film's layers; a colour film, the reverse
    /// (#350). The control is the time, on a row that shows a segmented picker (#352).
    @MainActor func testBlackAndWhiteFilmHasDevelopmentAndNoSaturation() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        choose(film: "Kodak Double-X Negative Film 5222")
        XCTAssert(panel.buttons["Development"].waitForExistence(timeout: 5), "Development on Double-X")
        XCTAssertFalse(panel.sliders["Saturation"].exists, "Saturation on Double-X")
        showTab(.print)
        XCTAssertEqual(app.popUpButtons["Paper"].value as? String, "Kodak Print Film 2302")
        XCTAssert(panel.buttons["Development"].waitForExistence(timeout: 5), "Development on 2302")
        showTab(.film)
        choose(film: "Kodak Portra 400")
        XCTAssert(panel.sliders["Saturation"].waitForExistence(timeout: 5), "Saturation on Portra 400")
        XCTAssertFalse(panel.buttons["Development"].exists, "Development on Portra 400")
    }

    /// A click on the Development row's time shows a segmented picker, with a film's standard time
    /// chosen to begin with; a click on a segment chooses its time, the row still saying the
    /// standard one, Undo puts back the one before, and another click on the time hides the picker
    /// (#352, #365).
    @MainActor func testDevelopmentSegmentChoosesItsTime() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        choose(film: "Kodak Double-X Negative Film 5222")
        let row = panel.buttons["Development"], times = panel.radioGroups["Development"]
        XCTAssert(row.waitForExistence(timeout: 5), "Development on Double-X")
        XCTAssertFalse(times.exists, "the picker before a click on the time")
        row.click()
        XCTAssert(times.waitForExistence(timeout: 5), "the picker after a click on the time")
        let standard = times.radioButtons[6.5.formatted()], nine = times.radioButtons["9"]
        XCTAssertNotNil(value(of: standard) { $0 == 1 }, "the standard time chosen to begin with")
        nine.click()
        XCTAssertNotNil(value(of: nine) { $0 == 1 }, "9 chosen")
        // The row says the standard time, which the picker marks.
        XCTAssert((row.value as? String)?.hasSuffix("standard \(6.5.formatted()) min") == true,
                  "the row with 9 chosen: \(row.value ?? "none")")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertNotNil(value(of: standard) { $0 == 1 }, "the standard time after Undo")
        row.click()
        XCTAssert(times.waitForNonExistence(timeout: 5), "the picker after another click on the time")
    }

    /// The Film and Print tabs each keep their Development picker shown or hidden as it was left,
    /// through a switch to another tab and through hiding the settings, and both start hidden (#366).
    @MainActor func testEachTabKeepsItsDevelopmentPicker() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        choose(film: "Kodak Double-X Negative Film 5222")
        let row = panel.buttons["Development"], times = panel.radioGroups["Development"]
        XCTAssert(row.waitForExistence(timeout: 5), "Development on Double-X")
        row.click()
        XCTAssert(times.waitForExistence(timeout: 5), "the film's picker after a click on its time")
        showTab(.print)
        XCTAssert(row.waitForExistence(timeout: 5), "Development on 2302")
        XCTAssertFalse(times.exists, "the print's picker before a click on its time")
        row.click()
        XCTAssert(times.waitForExistence(timeout: 5), "the print's picker after a click on its time")
        showTab(.camera)
        showTab(.film)
        XCTAssert(times.waitForExistence(timeout: 5), "the film's picker back on the Film tab")
        // And through hiding the settings, with View › Hide Inspector (⌃⌘I), and showing them again.
        app.typeKey("i", modifierFlags: [.command, .control])
        XCTAssert(row.waitForNonExistence(timeout: 5), "Development with the settings hidden")
        app.typeKey("i", modifierFlags: [.command, .control])
        XCTAssert(times.waitForExistence(timeout: 5), "the film's picker after hiding and showing the settings")
        row.click()
        XCTAssert(times.waitForNonExistence(timeout: 5), "the film's picker after another click on its time")
        showTab(.print)
        XCTAssert(times.waitForExistence(timeout: 5), "the print's picker back on the Print tab")
        showTab(.film)
        XCTAssert(row.waitForExistence(timeout: 5), "Development back on the Film tab")
        XCTAssertFalse(times.exists, "the film's picker, hidden, back on the Film tab")
    }

    // MARK: Metering marks

    /// A photo opens at its exposure as shot (#360). The pointer on a mark's dot opens a bubble
    /// under it saying what the mark meters, each mark's on a dot marks share, and a click there
    /// puts the exposure on the dot, at As shot's reading as As shot is one of them (#364), in one
    /// step to undo.
    /// The bubble closes as the pointer leaves the dots (#353).
    @MainActor func testClickingADotPutsTheExposureOnIt() throws {
        try launch()
        defer { quit() }
        showTab(.camera)
        // The test's photo is a gradient: As shot reads it at 0 and Centre-weighted 0.016 stops
        // over, a third of a point to its right on the strip, so they share a dot, on As shot, not at
        // their mean, 0.008. Its range is −4…+8 stops. The strip's value is the exposure, in stops.
        let strip = panel.sliders["Exposure"]
        XCTAssert(strip.waitForExistence(timeout: 5), "the Exposure strip")
        XCTAssertNotNil(value(of: strip) { $0 == 0 }, "the photo opened as shot, at \(strip.value ?? "none")")
        let marks = strip.normalizedSliderPosition
        strip.adjust(toNormalizedSliderPosition: 0.9)
        let overTheMarks = try XCTUnwrap(value(of: strip) { $0 > 1 }, "the exposure well over the marks, at \(strip.value ?? "none")")
        // On the dots' row, 2 points above the strip's foot, and 6 points left of the dot: within
        // its reach, where a click on the frames would land 0.3 stops under.
        let besideTheDot = strip.coordinate(withNormalizedOffset: CGVector(dx: marks, dy: 1))
            .withOffset(CGVector(dx: -6, dy: -2))
        besideTheDot.hover()
        let bubble = app.popovers.firstMatch
        XCTAssert(bubble.waitForExistence(timeout: 5), "a bubble with the pointer on the dot")
        for name in ["As shot", "Centre-weighted"] {
            XCTAssert(bubble.staticTexts.matching(NSPredicate(format: "value == %@", name)).firstMatch.exists, "\(name) in the bubble")
        }
        XCTAssertGreaterThanOrEqual(bubble.frame.minY, strip.frame.maxY, "the bubble under the strip")
        besideTheDot.click()
        XCTAssertNotNil(value(of: strip) { $0 == 0 }, "the exposure on the dot, at \(strip.value ?? "none")")
        let undo = undoItem()
        XCTAssert(undo.title.contains("Undo Exposure"), "Edit › Undo shows “\(undo.title)”")
        // The exposure back as it was, in one step.
        app.typeKey("z", modifierFlags: .command)
        XCTAssertNotNil(value(of: strip) { abs($0 - overTheMarks) < 0.01 }, "the exposure back after Undo, at \(strip.value ?? "none")")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        XCTAssert(bubble.waitForNonExistence(timeout: 5), "the bubble with the pointer on the frames")
    }

    // MARK: Animations

    /// Once the pointer leaves the strip, it glides to the photo clicked, a thumbnail further along
    /// each time, and ends with it in the middle (#409). No photo opens during the glide, so #390's
    /// freeze isn't in it.
    @MainActor func testHitchesOfTheStripsGlide() throws {
        try launch(photos: 30)
        defer { quit() }
        waitForRender()
        let window = app.windows["main"]
        let strip = window.sliders["Photos"]
        let inView = window.toolbars.scrollViews.firstMatch
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip with 30 photos")
        // The thumbnails are 36 points wide and 4 apart: the nth's middle is this far along the strip.
        let middle = { (n: Int) in CGFloat(18 + (n - 1) * 40) }
        // Two along from the photo in the middle each time: in view, where three may be past the
        // strip's end, on Crop.
        let clicked = { 4 + 2 * self.step }
        measureHitches(prepare: {
            let thumbnail = strip.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: middle(clicked()), dy: 18))
            thumbnail.hover()
            Thread.sleep(forTimeInterval: 1)
            thumbnail.click()
            XCTAssertNotNil(value(of: strip) { $0 == Double(clicked()) },
                            "photo \(clicked()) open, at \(strip.value ?? "none")")
            Thread.sleep(forTimeInterval: 1)
        }, {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).hover()
            Thread.sleep(forTimeInterval: 1.5)
        }, then: {
            XCTAssertEqual(strip.frame.minX + middle(clicked()), inView.frame.midX, accuracy: 1,
                           "photo \(clicked()) in the middle")
        })
    }

    /// The thumbnails grow as the pointer comes onto the strip and shrink as it leaves, and end as
    /// they were (#409).
    @MainActor func testHitchesOfTheThumbnailsGrowing() throws {
        try launch(photos: 3)
        defer { quit() }
        waitForRender()
        let window = app.windows["main"]
        let strip = window.sliders["Photos"]
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip with three photos")
        // Under the strip, as high again as it is: the top of the canvas, and the foot of the
        // thumbnail under the pointer, grown.
        let underTheStrip = strip.frame.offsetBy(dx: 0, dy: strip.frame.height)
        let on = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let off = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        off.hover()
        Thread.sleep(forTimeInterval: 1)
        let alone = try pixels(of: window, in: underTheStrip)
        on.hover()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNotEqual(try pixels(of: window, in: underTheStrip), alone, "the thumbnails grown under the pointer")
        off.hover()
        Thread.sleep(forTimeInterval: 1)
        // Ends with the pointer off the strip: left on it, the next test's photos open under it, and
        // the window's title names the thumbnail there rather than the photo open.
        measureHitches {
            on.hover()
            Thread.sleep(forTimeInterval: 1)
            off.hover()
            Thread.sleep(forTimeInterval: 1)
        } then: {
            XCTAssertEqual(try? pixels(of: window, in: underTheStrip), alone,
                           "the thumbnails as they were once the pointer has left")
        }
    }

    /// A settings group closes and opens, its Options open and close, and the Development row's
    /// times show and hide, each ending as clicked (#409).
    @MainActor func testHitchesOfTheSettingsOpening() throws {
        try launch()
        defer { quit() }
        waitForRender()
        showTab(.film)
        choose(film: "Kodak Double-X Negative Film 5222")
        let halation = panel.disclosureTriangles["Halation"], options = panel.disclosureTriangles["Halation options"]
        let development = panel.buttons["Development"], times = panel.radioGroups["Development"]
        XCTAssert(halation.waitForExistence(timeout: 5), "Halation's header")
        XCTAssert(options.exists, "Halation's Options, the group open")
        XCTAssert(development.exists, "Development on Double-X")
        measureHitches {
            for element in [halation, halation, options, options, development, development] {
                element.click()
                Thread.sleep(forTimeInterval: 0.6)
            }
        } then: {
            XCTAssert(options.exists, "Halation open again")
            XCTAssertFalse(panel.sliders["Scatter size"].exists, "Halation's options closed again")
            XCTAssertFalse(times.exists, "the development times hidden again")
        }
    }

    /// In crop mode, Crop grows to say Done as the photo turns, the Drag picker goes to Move Photo,
    /// an edge let go of there brings the canvas to the new frame, and the picker goes back (#409).
    @MainActor func testHitchesOfCropping() throws {
        try launch()
        defer { quit() }
        waitForRender()
        let window = app.windows["main"]
        // The Drag picker's segments are tabs, and Crop is a checkbox named Done once the crop changes.
        let rotateLeft = window.buttons["Rotate Left"], movePhoto = window.tabs["Move Photo"]
        let moveFrame = window.tabs["Move Frame"], top = window.sliders["Top edge"]
        measureHitches(prepare: {
            app.typeKey("k", modifierFlags: .command)
            XCTAssert(rotateLeft.waitForExistence(timeout: 10), "crop mode")
            Thread.sleep(forTimeInterval: 1)
        }, {
            rotateLeft.click()
            Thread.sleep(forTimeInterval: 0.8)
            movePhoto.click()
            Thread.sleep(forTimeInterval: 0.6)
            let edge = top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            edge.click(forDuration: 0.2, thenDragTo: edge.withOffset(CGVector(dx: 0, dy: 60)))
            Thread.sleep(forTimeInterval: 0.8)
            moveFrame.click()
            Thread.sleep(forTimeInterval: 0.6)
        }, then: {
            XCTAssert(window.checkBoxes["Done"].exists, "Crop says Done")
            XCTAssertNotNil(value(of: moveFrame) { $0 == 1 }, "Move Frame chosen again")
            window.buttons["Cancel"].click()
            XCTAssert(rotateLeft.waitForNonExistence(timeout: 10), "out of crop mode")
        })
    }

    /// Measures the app's hitches while `action` runs, five times, against Xcode's baselines for this
    /// Mac (#409). `prepare` runs before each, unmeasured, and `check` after. Xcode holds the
    /// hitches' total time: their number and their time per second say it in other units.
    @MainActor private func measureHitches(prepare: () -> Void = {}, _ action: () -> Void, then check: () -> Void) {
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        step = 0
        measure(metrics: [XCTHitchMetric(application: app)], options: options) {
            prepare()
            startMeasuring()
            action()
            stopMeasuring()
            check()
            step += 1
        }
    }

    // MARK: Several photos

    /// Photos opened together have a strip of thumbnails in the toolbar, a slider named Photos to
    /// accessibility: View › Next Photo and → on the photo go to the next, a click on a thumbnail
    /// opens its photo, and View › Show Thumbnails hides the strip and shows it again. Under the
    /// pointer the thumbnails grow down over the photo, and the window's title names the one under
    /// it. Crop mode has no strip, and neither has a photo opened alone (#355).
    @MainActor func testPhotosOpenedTogetherHaveAStrip() throws {
        do {
            try launch(photos: 3)
            defer { quit() }
            waitForRender()
            let window = app.windows["main"]
            let strip = window.sliders["Photos"]
            XCTAssert(strip.waitForExistence(timeout: 10), "the strip with three photos")
            // Its value is the open photo's place among them.
            XCTAssertNotNil(value(of: strip) { $0 == 1 }, "the first photo open, at \(strip.value ?? "none")")

            // From the View menu, not by ⌘] and ⌘[: macOS gives the brackets other keys on a
            // keyboard that has none of its own, such as a Swedish one.
            chooseFromViewMenu("Next Photo")
            XCTAssert(shows("UI Test Photo 2.jpg"), "View › Next Photo goes to the second photo")
            app.typeKey(.rightArrow, modifierFlags: [])
            XCTAssert(shows("UI Test Photo 3.jpg"), "→ on the photo goes to the third")
            app.typeKey(.rightArrow, modifierFlags: [])
            chooseFromViewMenu("Previous Photo")
            XCTAssert(shows("UI Test Photo 2.jpg"), "View › Previous Photo goes back to the second: → stopped at the last")
            waitForRender()

            // The thumbnails are 36 points wide, 4 apart, in the middle of the strip: the first is
            // 40 points left of the second. Under the strip, as high again as it is, there's the
            // top of the canvas, and with the pointer on a thumbnail, the foot of that one, grown.
            let first = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -40, dy: 0))
            let underTheStrip = strip.frame.offsetBy(dx: 0, dy: strip.frame.height)
            let alone = try pixels(of: window, in: underTheStrip)
            first.hover()
            Thread.sleep(forTimeInterval: 1)
            XCTAssertNotEqual(try pixels(of: window, in: underTheStrip), alone, "the thumbnails grow under the pointer")
            XCTAssert(shows("UI Test Photo 1.jpg"), "the title names the thumbnail under the pointer")
            first.click()
            XCTAssertNotNil(value(of: strip) { $0 == 1 }, "a click on the first thumbnail opens its photo, at \(strip.value ?? "none")")

            chooseFromViewMenu("Show Thumbnails")
            XCTAssert(strip.waitForNonExistence(timeout: 5), "View › Show Thumbnails hides the strip")
            chooseFromViewMenu("Next Photo")
            XCTAssert(shows("UI Test Photo 2.jpg"), "View › Next Photo with the strip hidden")
            chooseFromViewMenu("Show Thumbnails")
            XCTAssert(strip.waitForExistence(timeout: 5), "View › Show Thumbnails shows it again")

            waitForRender()
            app.typeKey("k", modifierFlags: .command)
            XCTAssert(strip.waitForNonExistence(timeout: 10), "no strip in crop mode")
        }
        try launch()
        defer { quit() }
        XCTAssertFalse(app.windows["main"].sliders["Photos"].exists, "no strip with one photo")
    }

    /// A click on a thumbnail opens its photo and leaves the strip where it is, with the thumbnail
    /// under the pointer: gliding to it at the click, the strip took it from under the pointer.
    /// Once the pointer has left, the strip glides to it (#355).
    @MainActor func testClickedThumbnailStaysUnderThePointer() throws {
        // More than the strip has room for, so it scrolls.
        try launch(photos: 30)
        defer { quit() }
        waitForRender()
        let window = app.windows["main"]
        // The strip's slider is as wide as all the thumbnails, and moves with them. The scroll view
        // around it is the part of them in view.
        let strip = window.sliders["Photos"]
        let inView = window.toolbars.scrollViews.firstMatch
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip with 30 photos")
        XCTAssertGreaterThan(strip.frame.width, inView.frame.width, "more thumbnails than in view")
        XCTAssertEqual(strip.frame.minX, inView.frame.minX, accuracy: 1, "at its start, on the first photo")

        // The fourth thumbnail, right of the middle: they're 36 points wide and 4 apart.
        let fourth = strip.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18 + 3 * 40, dy: 18))
        fourth.hover()
        Thread.sleep(forTimeInterval: 1)
        fourth.click()
        XCTAssertNotNil(value(of: strip) { $0 == 4 }, "the click opens the fourth photo, at \(strip.value ?? "none")")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(strip.frame.minX, inView.frame.minX, accuracy: 1, "the strip stays, the thumbnail under the pointer")

        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).hover()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(strip.frame.minX + 18 + 3 * 40, inView.frame.midX, accuracy: 1,
                       "the strip glides to the photo clicked once the pointer has left")
    }

    /// 300 photos sent together, as Finder's Open With sends all those chosen in it, open on the
    /// first, with all of them in the strip, and the app answers within a second all the while: it
    /// was held up for about 30 seconds before it had them all (#429).
    @MainActor func testOpeningHundredsOfPhotosTogether() throws {
        try launch()
        defer { quit() }
        // One photo, copied: the time is the app's for each file, not for each photo's pixels.
        let first = try writePhoto(named: "001.jpg")
        let photos = try [first] + (2...300).map {
            let copy = folder.appending(path: String(format: "%03d.jpg", $0))
            try FileManager.default.copyItem(at: first, to: copy)
            return copy
        }
        let built = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "SpektraMac.app")
        let sent = expectation(description: "Sent the photos")
        NSWorkspace.shared.open(photos, withApplicationAt: built, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            XCTAssertNil(error)
            sent.fulfill()
        }
        // Each read of the window's title is answered by the app's main thread: a read that takes
        // more than a second means the app was held up that long.
        let window = app.windows["main"]
        let strip = window.sliders["Photos"]
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(120)
        var longest = Duration.zero
        var title = ""
        repeat {
            longest = max(longest, clock.measure { title = window.title })
            Thread.sleep(forTimeInterval: 0.1)
        } while !(title.hasPrefix("001.jpg") && (title.contains("Screen size") || title.contains("Full resolution")))
            && clock.now < deadline
        wait(for: [sent], timeout: 5)
        XCTAssert(title.hasPrefix("001.jpg"), "the first photo, rendered: “\(title)”")
        XCTAssertLessThan(longest, .seconds(1), "the longest wait for the app to answer")
        // A thumbnail and the space after it are 40 points wide.
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip")
        XCTAssertEqual(strip.frame.width / 40, 300, accuracy: 1, "300 thumbnails in the strip")
    }

    // MARK: Undo

    /// Edit › Undo names the change, and is greyed out once there's nothing left to undo.
    @MainActor func testUndoNamesTheChange() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        try XCTUnwrap(toggle("Halation")).click()
        var undo = undoItem()
        XCTAssert(undo.title.contains("Undo Halation"), "Edit › Undo shows “\(undo.title)”")
        XCTAssertTrue(undo.isEnabled, "Undo after a change")
        app.typeKey("z", modifierFlags: .command)
        // Once in a while, a second after ⌘Z, macOS hasn't updated the menu yet: Undo no longer
        // names the change, but still shows enabled (#334). Opened again until it's greyed out, for
        // up to five seconds.
        let deadline = Date.now.addingTimeInterval(5)
        repeat {
            undo = undoItem()
        } while undo.isEnabled && Date.now < deadline
        XCTAssertFalse(undo.title.contains("Undo Halation"), "Edit › Undo shows “\(undo.title)” once undone")
        XCTAssertFalse(undo.isEnabled, "Undo with nothing to undo")
    }

    // MARK: Accessibility

    /// The accessibility audit (missing labels, contrast, hit areas, clipped text…) of the main window
    /// with each settings tab showing, and of the Log window, in light mode. Any finding fails the
    /// test.
    @MainActor func testAccessibilityAuditInLightMode() throws {
        try auditApp(in: "light")
    }

    /// The same in dark mode: contrast differs between the two, and the Mac may be in either.
    @MainActor func testAccessibilityAuditInDarkMode() throws {
        try auditApp(in: "dark")
    }

    /// The audit of the Film and Print tabs again under a black-and-white film and the print film it
    /// brings with it, in light and in dark mode, for their Development rows, with the segmented
    /// picker hidden and shown. The tabs' audit is of the films' default, a colour film, which has
    /// none (#352, #365).
    @MainActor func testAccessibilityAuditOfTheDevelopmentPicker() throws {
        var findings: [String] = []
        for appearance in ["light", "dark"] {
            try launch(appearance: appearance)
            defer { quit() }
            showTab(.film)
            choose(film: "Kodak Double-X Negative Film 5222")
            // The pointer off the settings, where the menu leaves it: a help tag it brings up there
            // is an element with no description to the audit.
            app.windows["main"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
            for tab in [Tab.film, .print] {
                showTab(tab)
                let row = panel.buttons["Development"]
                XCTAssert(row.waitForExistence(timeout: 5), "Development on the \(tab) tab")
                // Once the film's renders have landed, as for the tabs' audit.
                Thread.sleep(forTimeInterval: 3)
                for state in ["picker hidden", "picker shown"] {
                    if state == "picker shown" {
                        row.click()
                        XCTAssert(panel.radioGroups["Development"].waitForExistence(timeout: 5), "the picker on the \(tab) tab")
                        // The pointer off the settings again, from the time.
                        app.windows["main"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
                    }
                    try app.performAccessibilityAudit { issue in
                        findings.append("\(appearance), \(tab) tab, \(state): \(Self.describe(issue))")
                        return true
                    }
                }
            }
        }
        XCTAssert(findings.isEmpty, "\(findings.count) findings:\n" + findings.joined(separator: "\n"))
    }

    /// The audit of crop mode, in light and in dark mode: the frame's edges, what a drag moves, the
    /// shapes with Custom's ratio, the tapes' slider and angle, and the toolbar's Rotate Left, Reset
    /// and Cancel. The tabs' audit never enters it (#354).
    @MainActor func testAccessibilityAuditInCropMode() throws {
        var findings: [String] = []
        for appearance in ["light", "dark"] {
            try launch(appearance: appearance)
            defer { quit() }
            waitForRender()
            app.typeKey("k", modifierFlags: .command)
            let cropping = NSPredicate(format: "title CONTAINS 'Cropping'")
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: cropping, evaluatedWith: app.windows["main"])], timeout: 10),
                           .completed, "crop mode")
            // The pointer on the photo, off the tapes: a help tag one brings up is an element with
            // no description to the audit. Then once Vision has looked for the horizon.
            app.windows["main"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
            Thread.sleep(forTimeInterval: 2)
            // What the audit can't tell is missing or misnamed: the angle's field, which the tape
            // once hid, an edge as a slider, and Cancel, which the toolbar once named Reset.
            XCTAssert(app.windows["main"].textFields["Angle"].exists, "\(appearance): the angle's field")
            XCTAssert(app.windows["main"].sliders["Top edge"].exists, "\(appearance): the top edge's slider")
            XCTAssert(app.windows["main"].buttons["Cancel"].exists, "\(appearance): Cancel")
            try app.performAccessibilityAudit { issue in
                findings.append("\(appearance): \(Self.describe(issue))")
                return true
            }
        }
        XCTAssert(findings.isEmpty, "\(findings.count) findings:\n" + findings.joined(separator: "\n"))
    }

    /// Waits till the photo has rendered, as the subtitle says, and its strips have followed: while
    /// its first renders land, SwiftUI replaces views under the audit, which then reports elements
    /// that are gone, such as a parent/child mismatch or a missing action naming no element (#313,
    /// #325).
    @MainActor private func waitForRender() {
        let rendered = NSPredicate(format: "title CONTAINS 'Screen size' OR title CONTAINS 'Full resolution'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: rendered, evaluatedWith: app.windows["main"])], timeout: 30),
                       .completed, "the photo's render")
        Thread.sleep(forTimeInterval: 2)
    }

    /// The audit with the app in `appearance` (`-UITestAppearance`).
    @MainActor private func auditApp(in appearance: String) throws {
        // Three photos, for the strip of thumbnails over the photo.
        try launch(appearance: appearance, photos: 3)
        defer { quit() }
        waitForRender()
        var findings: [String] = []
        /// The audit covers the whole app, so with a `window` given, it leaves out what's outside it.
        func audit(_ place: String, within window: XCUIElement? = nil) throws {
            try app.performAccessibilityAudit { issue in
                if let window, let element = issue.element, !window.frame.contains(element.frame) {
                    return true
                }
                findings.append("\(appearance), \(place): \(Self.describe(issue))")
                return true
            }
        }
        for tab in Tab.allCases {
            showTab(tab)
            try audit("\(tab) tab")
        }
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssert(app.windows["Log"].waitForExistence(timeout: 5))
        // Once it has settled: audited as it opened, a few of its times failed the contrast check
        // in light mode, different lines each time, in 4 runs out of 10; 2 seconds later, in none
        // of 10 (#337).
        Thread.sleep(forTimeInterval: 2)
        // The Log window's own elements: the main window was audited while it was in front, and
        // behind the Log, macOS dims its title and subtitle below the contrast the audit wants, as
        // for any window that isn't key (#315). `performAccessibilityAudit` is the app's alone.
        try audit("Log window", within: app.windows["Log"])
        XCTAssert(findings.isEmpty, "\(findings.count) findings:\n" + findings.joined(separator: "\n"))
    }

    @MainActor private static func describe(_ issue: XCUIAccessibilityAuditIssue) -> String {
        let element = issue.element.map {
            "\($0.elementType.rawValue) “\($0.label)” “\($0.value.map(String.init(describing:)) ?? "")” \($0.identifier) \($0.frame)"
        } ?? "no element"
        return "\(issue.compactDescription) — \(element) — \(issue.detailedDescription)"
    }

    // MARK: Helpers

    /// The settings tabs, in order: ⌥⌘1, ⌥⌘2 and ⌥⌘3 show them.
    enum Tab: Int, CaseIterable { case camera = 1, film, print }

    /// Launches the app, in `appearance` if given, and opens `photos` photos in it together: the
    /// first of them shows.
    @MainActor func launch(appearance: String? = nil, photos: Int = 1) throws {
        continueAfterFailure = true
        folder = URL.temporaryDirectory.appending(path: "SpektraMacUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app = XCUIApplication()
        // Without the windows it had open: each test ends the app (`terminate()`), and macOS would
        // open them again, such as the Log window the audit leaves open (#324).
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-UITesting", "YES"]
            + (appearance.map { ["-UITestAppearance", $0] } ?? [])
        app.launch()
        let written = try (1...photos).map { try writePhoto(named: "UI Test Photo \($0).jpg") }
        let built = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "SpektraMac.app")
        let opened = expectation(description: "Opened the photos")
        NSWorkspace.shared.open(written, withApplicationAt: built, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            XCTAssertNil(error)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 30)
        app.activate()
        XCTAssert(shows("UI Test Photo 1.jpg", within: 30), "the photo's window")
        // Opened for the first time after launch, the Edit menu shows every item enabled and Undo
        // unnamed, before macOS has updated it for the window: once, so the tests read it as updated.
        _ = undoItem()
    }

    /// Chooses `item` from the View menu.
    @MainActor func chooseFromViewMenu(_ item: String) {
        app.menuBarItems["View"].click()
        app.menuBarItems["View"].menuItems[item].click()
    }

    /// Whether the window shows the photo named `name` within `seconds`: its title is the photo's
    /// name once it's open.
    @MainActor private func shows(_ name: String, within seconds: TimeInterval = 10) -> Bool {
        app.windows.matching(NSPredicate(format: "identifier == 'main' AND title BEGINSWITH %@", name)).firstMatch
            .waitForExistence(timeout: seconds)
    }

    /// Quits the app, which keeps its settings apart from the installed app's (`-UITesting`).
    @MainActor func quit() {
        app.terminate()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Edit › Undo, as the menu shows it.
    @MainActor private func undoItem() -> (title: String, isEnabled: Bool) {
        app.menuBarItems["Edit"].click()
        let item = app.menuBarItems["Edit"].menuItems["undo:"]
        XCTAssert(item.waitForExistence(timeout: 5), "Edit › Undo")
        // Once macOS has updated the menu for the window.
        Thread.sleep(forTimeInterval: 1)
        // Its title as the menu shows it: its accessibility title stays “Undo” whatever it shows.
        // Vision reads the shortcut's ⌘Z too, as it can (“96 Z”, say), and not always after the
        // title, so the title is somewhere in the text, not at its start.
        let undo = (Self.text(in: item.screenshot()), item.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        return undo
    }

    /// The text in `screenshot`, as Vision reads it.
    @MainActor private static func text(in screenshot: XCUIScreenshot) -> String {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        guard let image = screenshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    @MainActor func showTab(_ tab: Tab) {
        app.typeKey("\(tab.rawValue)", modifierFlags: [.command, .option])
    }

    /// The toolbar's Print | Film switch: its two segments (the settings tabs have three).
    @MainActor private var showSwitch: XCUIElement {
        app.windows["main"].toolbars.radioGroups.allElementsBoundByIndex.first { $0.radioButtons.count == 2 }
            ?? app.radioGroups["Show"]
    }

    @MainActor private func choose(film: String) {
        app.popUpButtons["Film"].click()
        app.menuItems[film].click()
    }

    /// The settings panel.
    @MainActor var panel: XCUIElement {
        app.windows["main"].scrollViews.firstMatch
    }

    /// A control's value (a strip's exposure in stops, a segment's 1 when chosen and 0 when not) once
    /// `condition` holds for it, within 5 seconds; nil if it doesn't.
    @MainActor private func value(of control: XCUIElement, where condition: (Double) -> Bool) -> Double? {
        let deadline = Date.now.addingTimeInterval(5)
        repeat {
            if let value = control.value as? Double, condition(value) {
                return value
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date.now < deadline
        return nil
    }

    /// The Reset arrows of the settings tab showing, top to bottom: buttons, not part of their
    /// group's disclosure triangle (#316).
    @MainActor private func resetArrows() -> [XCUIElement] {
        let arrows = panel.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reset '")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertFalse(arrows.isEmpty, "the Reset arrows, as buttons")
        return arrows
    }

    /// A settings group's on/off switch, in its header: a switch, not part of the group's disclosure
    /// triangle (#316). XCUITest finds it among the checkboxes.
    @MainActor private func toggle(_ group: String) -> XCUIElement? {
        XCTAssert(panel.buttons["Reset \(group)"].waitForExistence(timeout: 5), "Reset \(group)")
        let toggle = panel.checkBoxes[group]
        return toggle.exists ? toggle : nil
    }

    /// Changes something in `group`: its switch if it has one, else the first slider under its header.
    @MainActor private func change(_ group: String, below reset: XCUIElement) {
        if let toggle = toggle(group) {
            toggle.click()
            return
        }
        // The group's own sliders: under its header, above the next group's.
        func sliders() -> [XCUIElement] {
            let next = resetArrows().map(\.frame).filter { $0.minY > reset.frame.maxY }.map(\.minY).min() ?? .infinity
            return panel.sliders.allElementsBoundByIndex
                .filter { $0.isEnabled && $0.frame.minY > reset.frame.maxY && $0.frame.maxY < next }
        }
        let inOptions = sliders().isEmpty
        if inOptions {
            // A disclosure triangle, as the label of a disclosure group.
            panel.disclosureTriangles["\(group) options"].click()
            // Until the options have opened, their sliders aren't where they'll be.
            Thread.sleep(forTimeInterval: 1)
        }
        let slider = sliders().min { $0.frame.minY < $1.frame.minY }
        guard let slider else { return XCTFail("Nothing to change in \(group)") }
        // A value slider under Options, or a thumbnail strip: adjust(toNormalizedSliderPosition:)
        // drags either from its value to there (#317, #339).
        slider.adjust(toNormalizedSliderPosition: 0.85)
    }

    /// How the part of `window` at `frame`, in the screen's points, looks: a PNG of it.
    @MainActor private func pixels(of window: XCUIElement, in frame: CGRect) throws -> Data {
        let image = try XCTUnwrap(window.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = CGFloat(image.width) / window.frame.width
        let part = frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            .applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let cropped = try XCTUnwrap(image.cropping(to: part))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]))
    }

    /// A JPEG in the test's folder, 1200 × 800 unless asked: a gradient from dark blue to light orange.
    @MainActor func writePhoto(named name: String, width: Int = 1200, height: Int = 800) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colours = [CGColor(srgbRed: 0.05, green: 0.1, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let url = folder.appending(path: name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssert(CGImageDestinationFinalize(destination))
        return url
    }
}
