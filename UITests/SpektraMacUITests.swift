import AppKit
import CoreImage
import ImageIO
import notify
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

    // MARK: Film size

    /// The Size menu lists the sizes, smallest first, with 35 mm chosen to begin with. One chosen
    /// shows in the row and stays with another film, and Undo, which names it, puts back 35 mm.
    @MainActor func testFilmSizeStaysWithAnotherFilm() throws {
        try launch()
        defer { quit() }
        showTab(.film)
        let size = app.popUpButtons["Size"]
        XCTAssert(size.appears(within: 5), "Size on the Film tab")
        XCTAssertEqual(size.value as? String, "35 mm")
        size.click()
        XCTAssertEqual(size.menuItems.allElementsBoundByIndex.map(\.title), ["35 mm", "6×7 cm", "4×5 in"])
        app.typeKey(.escape, modifierFlags: [])
        choose(filmSize: "6×7 cm")
        waitTillDone()
        XCTAssertEqual(size.value as? String, "6×7 cm")
        let undo = undoItem()
        XCTAssert(undo.title.contains("Undo Film Size"), "Edit › Undo shows “\(undo.title)”")
        choose(film: "Kodak Gold 200")
        waitTillDone()
        XCTAssertEqual(size.value as? String, "6×7 cm", "with another film")
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
        waitTillDone()
        XCTAssertEqual(size.value as? String, "35 mm", "after Undo")
    }

    // MARK: Colour model

    /// The Film menu names the colour model the photo has beside each film, and shows the photo with
    /// it. Option held names and shows the other, as often as it's pressed, and a click then chooses
    /// it: the menu opens with that one next. Closed without a choice, the menu leaves the photo as it
    /// was (#465).
    @MainActor func testOptionShowsTheOtherColourModel() throws {
        try launch()
        defer { quit() }
        waitForRender()
        showTab(.film)
        let window = app.windows["main"]
        let film = app.popUpButtons["Film"]
        // The canvas, left of the open menu.
        let canvas = CGRect(x: window.frame.minX + 40, y: window.frame.midY - 100, width: 300, height: 250)
        let (hanatos, athanor) = (app.menuItems["Kodak Portra 160, Hanatos 2025"], app.menuItems["Kodak Portra 160, Athanor 2027"])
        film.click()
        XCTAssert(hanatos.waitForExistence(timeout: 5), "the film with its colour model")
        XCTAssert(app.menuItems["Hold ⌥ for Athanor 2027"].exists, "what Option does")
        let row = hanatos.frame
        hanatos.hover()
        Thread.sleep(forTimeInterval: 3)
        let plain = try pixels(of: window, in: canvas)
        var other: Data?
        for press in 1...2 {
            XCUIElement.perform(withKeyModifiers: .option) {
                Thread.sleep(forTimeInterval: 1)
                XCTAssert(athanor.exists, "press \(press): the other colour model's name")
                XCTAssertEqual(athanor.frame.minY, row.minY, "press \(press): the film's place in the menu")
                let held = try? pixels(of: window, in: canvas)
                XCTAssertNotEqual(held, plain, "press \(press): the photo with the other colour model")
                XCTAssertEqual(held, other ?? held, "press \(press): the photo as with Option held before")
                other = held
            }
            Thread.sleep(forTimeInterval: 1)
            XCTAssert(hanatos.exists, "press \(press): the name with Option let go")
            XCTAssertEqual(try pixels(of: window, in: canvas), plain, "press \(press): the photo with Option let go")
        }
        XCUIElement.perform(withKeyModifiers: .option) {
            Thread.sleep(forTimeInterval: 0.5)
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: row.midX - window.frame.minX, dy: row.midY - window.frame.minY)).click()
        }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(film.value as? String, "Kodak Portra 160")
        XCTAssertEqual(try pixels(of: window, in: canvas), other, "the photo as chosen")

        // The menu now names the one chosen, and Option shows the one before.
        film.click()
        XCTAssert(athanor.waitForExistence(timeout: 5), "the colour model chosen, as the menu opens again")
        XCTAssert(app.menuItems["Hold ⌥ for Hanatos 2025"].exists, "what Option does now")
        let chosenRow = athanor.frame
        athanor.hover()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(try pixels(of: window, in: canvas), other, "the photo with the colour model chosen")
        XCUIElement.perform(withKeyModifiers: .option) {
            Thread.sleep(forTimeInterval: 1)
            XCTAssert(hanatos.exists, "the colour model before, with Option held")
            // It scrolled by a row, from under the pointer, as the names' widths differ.
            XCTAssertEqual(hanatos.frame.minY, chosenRow.minY, "the film's place in the menu, with Option held")
            XCTAssertEqual(try? pixels(of: window, in: canvas), plain, "the photo with the colour model before")
        }
        app.typeKey(.escape, modifierFlags: [])
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(try pixels(of: window, in: canvas), other, "the photo once the menu is closed")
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
        XCTAssert(panel.buttons["Development"].appears(within: 5), "Development on Double-X")
        XCTAssert(panel.sliders["Saturation"].goesAway(within: 5), "Saturation on Double-X")
        showTab(.print)
        XCTAssertEqual(app.popUpButtons["Paper"].value as? String, "Kodak Print Film 2302")
        XCTAssert(panel.buttons["Development"].appears(within: 5), "Development on 2302")
        showTab(.film)
        choose(film: "Kodak Portra 400")
        XCTAssert(panel.sliders["Saturation"].appears(within: 5), "Saturation on Portra 400")
        XCTAssert(panel.buttons["Development"].goesAway(within: 5), "Development on Portra 400")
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
        XCTAssert(row.appears(within: 5), "Development on Double-X")
        XCTAssertFalse(times.exists, "the picker before a click on the time")
        row.click()
        XCTAssert(times.appears(within: 5), "the picker after a click on the time")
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
        XCTAssert(times.goesAway(within: 5), "the picker after another click on the time")
    }

    /// The Film and Print tabs each keep their Development picker shown or hidden as it was left,
    /// through a switch to another tab and through hiding the settings, and both start hidden (#366).
    @MainActor func testEachTabKeepsItsDevelopmentPicker() throws {
        try launch()
        defer { quit() }
        // Shows a tab, and waits for a control only it has: the Film and Print tabs both have a row
        // named Development, which would be there at once, the tab before's.
        func show(_ tab: Tab) {
            showTab(tab)
            let own = switch tab {
            case .camera: panel.sliders["Exposure"]
            case .film: app.popUpButtons["Film"]
            case .print: app.popUpButtons["Paper"]
            }
            XCTAssert(own.appears(within: 5), "the \(tab) tab")
        }
        show(.film)
        choose(film: "Kodak Double-X Negative Film 5222")
        let row = panel.buttons["Development"], times = panel.radioGroups["Development"]
        XCTAssert(row.appears(within: 5), "Development on Double-X")
        row.click()
        XCTAssert(times.appears(within: 5), "the film's picker after a click on its time")
        show(.print)
        XCTAssert(row.appears(within: 5), "Development on 2302")
        XCTAssertFalse(times.exists, "the print's picker before a click on its time")
        row.click()
        XCTAssert(times.appears(within: 5), "the print's picker after a click on its time")
        show(.camera)
        show(.film)
        XCTAssert(times.appears(within: 5), "the film's picker back on the Film tab")
        // And through hiding the settings, with View › Hide Inspector (⌃⌘I), and showing them again.
        app.typeKey("i", modifierFlags: [.command, .control])
        XCTAssert(row.goesAway(within: 5), "Development with the settings hidden")
        app.typeKey("i", modifierFlags: [.command, .control])
        XCTAssert(times.appears(within: 5), "the film's picker after hiding and showing the settings")
        row.click()
        XCTAssert(times.goesAway(within: 5), "the film's picker after another click on its time")
        show(.print)
        XCTAssert(times.appears(within: 5), "the print's picker back on the Print tab")
        show(.film)
        XCTAssert(row.appears(within: 5), "Development back on the Film tab")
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
        XCTAssert(strip.appears(within: 5), "the Exposure strip")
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
        XCTAssert(bubble.goesAway(within: 5), "the bubble with the pointer on the frames")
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

    /// The strip glides to the next photo as it opens, by → on the photo, a thumbnail along each time,
    /// and ends with it in the middle (#409): #390's freeze was in this glide.
    @MainActor func testHitchesOfTheStripsGlideAsAPhotoOpens() throws {
        try launch(photos: 30)
        defer { quit() }
        waitForRender()
        let window = app.windows["main"]
        let strip = window.sliders["Photos"]
        let inView = window.toolbars.scrollViews.firstMatch
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip with 30 photos")
        // The thumbnails are 36 points wide and 4 apart: the nth is in the middle.
        let isInTheMiddle = { (n: Int) in abs(strip.frame.minX + CGFloat(18 + (n - 1) * 40) - inView.frame.midX) <= 1 }
        // From the sixth, the strip glides a whole thumbnail each time: the first few are in the middle
        // only once it could go past its start.
        for photo in 2...6 {
            app.typeKey(.rightArrow, modifierFlags: [])
            waitTillDone(showing: "UI Test Photo \(photo).jpg")
        }
        Thread.sleep(forTimeInterval: 1)
        XCTAssert(isInTheMiddle(6), "photo 6 in the middle")
        measureHitches({
            app.typeKey(.rightArrow, modifierFlags: [])
            Thread.sleep(forTimeInterval: 1.5)
        }, then: {
            waitTillDone(showing: "UI Test Photo \(7 + step).jpg")
            XCTAssert(isInTheMiddle(7 + step), "photo \(7 + step) in the middle")
            Thread.sleep(forTimeInterval: 1)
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

    /// In crop mode, the straightening tapes, their needle's shadow and the angle beside it fade from
    /// black ink to white as a bright photo, turned upright, leaves them over the dark canvas beside it,
    /// and back to black as it's turned over them again, one or the other each time (#409). Turned by
    /// ⌘L, as the crop's pickers animate as they're clicked, and cropped before, so that Crop says Done
    /// throughout, whichever way up the photo is.
    @MainActor func testHitchesOfTheTapesChangingInk() throws {
        try launch(appearance: "dark")
        defer { quit() }
        let bright = folder.appending(path: "Bright.jpg")
        try CIContext().writeJPEGRepresentation(of: CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9))
            .cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 800)), to: bright, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        openInApp([bright])
        waitTillDone(showing: "Bright.jpg")
        let window = app.windows["main"]
        app.typeKey("k", modifierFlags: .command)
        let tape = window.sliders["Straighten"]
        XCTAssert(tape.waitForExistence(timeout: 10), "crop mode")
        Thread.sleep(forTimeInterval: 1)
        let top = window.sliders["Top edge"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.click(forDuration: 0.2, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 40)))
        XCTAssert(window.checkBoxes["Done"].waitForExistence(timeout: 5), "Crop says Done")
        // Off the frame, whose pointer changes as it turns under it.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        Thread.sleep(forTimeInterval: 1)
        // The ticks and numbers above the needle, right of the photo's edge and its frame's.
        let ticks = CGRect(x: tape.frame.minX + 34, y: tape.frame.minY + tape.frame.height * 0.15,
                           width: tape.frame.width - 34, height: tape.frame.height * 0.25)
        let isInBlack = { [self] () -> Bool? in
            // On the photo, black ink is the darkest there is. On the canvas, itself nearly black, white
            // ink is the lightest, and black ink would still be darker than the canvas.
            guard let tones = try? tones(of: window, in: ticks) else { return nil }
            return tones.darkest < 0.05 ? true : tones.lightest > 0.95 ? false : nil
        }
        XCTAssertEqual(isInBlack(), true, "black ink over the bright photo")
        measureHitches({
            app.typeKey("l", modifierFlags: .command)
            Thread.sleep(forTimeInterval: 1)
        }, then: {
            XCTAssertEqual(isInBlack(), !step.isMultiple(of: 2), "the tapes' ink after \(step + 1) turns")
            XCTAssert(window.checkBoxes["Done"].exists, "Crop still says Done")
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
            XCTAssert(strip.appears(within: 10), "the strip with three photos")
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
            XCTAssert(strip.goesAway(within: 5), "View › Show Thumbnails hides the strip")
            chooseFromViewMenu("Next Photo")
            XCTAssert(shows("UI Test Photo 2.jpg"), "View › Next Photo with the strip hidden")
            chooseFromViewMenu("Show Thumbnails")
            XCTAssert(strip.appears(within: 5), "View › Show Thumbnails shows it again")

            waitForRender()
            app.typeKey("k", modifierFlags: .command)
            XCTAssert(strip.goesAway(within: 10), "no strip in crop mode")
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
        XCTAssert(strip.appears(within: 10), "the strip with 30 photos")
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

    /// 4,000 photos, wide and upright, scrolled through with the pointer over their strip: the app
    /// answers all the while. Each move of the pointer along the row, and each change of its width as
    /// an upright photo's thumbnail was made, had the strip go through all of them again, which held
    /// the app up for a second and more at a time. Of one shape, they didn't.
    @MainActor func testScrollingThousandsOfPhotos() throws {
        try launch(photos: 0)
        defer { quit() }
        let wide = try writeImage(named: "wide.jpg", width: 900, height: 600)
        let upright = try writeImage(named: "upright.jpg", width: 600, height: 900)
        let photos = try (1...4000).map { number in
            let copy = folder.appending(path: String(format: "%04d.jpg", number))
            try FileManager.default.copyItem(at: number.isMultiple(of: 3) ? upright : wide, to: copy)
            return copy
        }
        // Off the strip: over it, the pointer has the window's title name the photo under it.
        let window = app.windows["main"]
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).hover()
        openInApp(photos)
        waitTillDone(showing: "0001.jpg")
        let inView = window.toolbars.scrollViews.firstMatch
        XCTAssert(inView.waitForExistence(timeout: 10), "the strip")
        inView.hover()
        let clock = ContinuousClock()
        var times: [Duration] = []
        for delta in [-30, -30, -30, -30, -400, -400, -400, -400, 400, 400] {
            // The scroll waits for the app to be idle, and the title is answered by its main thread.
            times.append(clock.measure {
                inView.scroll(byDeltaX: CGFloat(delta), deltaY: 0)
                _ = window.title
            })
        }
        XCTAssertLessThan(try XCTUnwrap(times.max()), .seconds(1), "the longest scroll, half a second when the app answers at once: \(times)")
    }

    // MARK: Odd photos

    /// A photo larger than any camera's, 16000 × 12000, opens or says why it can't (#408). So does
    /// each file below: none may crash the app or hang it, and none is written.
    @MainActor func testOpeningAVeryLargePhoto() throws {
        try launch()
        defer { quit() }
        try expectOpensOrSaysWhy(try writeImage(named: "Very large.jpg", width: 16000, height: 12000))
    }

    /// A 100 MP photo, rendered with the lens's diffusion filter on, which blurs at the photo's size.
    @MainActor func testOpeningA100MPPhotoWithDiffusion() throws {
        try launch()
        defer { quit() }
        let photo = try writeImage(named: "100 MP.jpg", width: 12000, height: 8400)
        try expectOpensOrSaysWhy(photo)
        showTab(.camera)
        let diffusion = try XCTUnwrap(toggle("Lens diffusion"), "the lens diffusion's switch")
        diffusion.click()
        XCTAssertEqual(waitTillSettled(on: photo.lastPathComponent), .opened, "rendered with diffusion")
    }

    @MainActor func testOpeningA16BitTIFF() throws {
        try launch()
        defer { quit() }
        try expectOpensOrSaysWhy(try writeImage(named: "16-bit.tiff", width: 3000, height: 2000, bits: 16, type: .tiff))
    }

    /// A camera's RAW file, of 6 MP: developed and rendered, not only refused politely.
    @MainActor func testOpeningARAWPhoto() throws {
        try launch()
        defer { quit() }
        let photo = try writeRAW(named: "Camera.dng", width: 3000, height: 2000)
        try expectOpensOrSaysWhy(photo)
        XCTAssertEqual(waitTillSettled(on: photo.lastPathComponent), .opened, "the RAW file rendered")
    }

    /// File › Save Back to Original writes the render over a 16-bit TIFF handed to the app as Capture
    /// One's Edit With hands one, from a folder the app may not write of its own, into the same file:
    /// Capture One watches the file itself, and a file written beside it and moved over it is a new
    /// one, the file watched deleted (#371). It's greyed out for a JPEG, which it never writes over.
    @MainActor func testSaveBackWritesOverTheTIFFItWasGiven() throws {
        try launch()
        defer { quit() }
        app.menuBarItems["File"].click()
        XCTAssertFalse(app.menuItems["Save Back to Original"].isEnabled, "Save Back for a JPEG")
        app.typeKey(.escape, modifierFlags: [])

        let tiff = try writeImage(named: "Variant.tif", width: 1200, height: 800, bits: 16, type: .tiff)
        let before = try Data(contentsOf: tiff)
        let file = try FileManager.default.attributesOfItem(atPath: tiff.path(percentEncoded: false))[.systemFileNumber] as? Int
        openInApp([tiff])
        XCTAssert(shows("Variant.tif", within: 30), "the TIFF's window")
        // File › Save Back to Original, by its shortcut.
        app.typeKey("s", modifierFlags: [.command, .option])
        // Till the file holds the whole render: the app empties it, then writes all of it at once.
        var saved: [CFString: Any]?
        let deadline = Date.now + 60
        while saved == nil && Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            guard let data = try? Data(contentsOf: tiff), data != before,
                  let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1 else { continue }
            saved = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        }
        let properties = try XCTUnwrap(saved, "Variant.tif written over")
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1200)
        XCTAssertEqual(properties[kCGImagePropertyDepth] as? Int, 16)
        let software = (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFSoftware] as? String
        XCTAssert(software?.hasPrefix("SpektraMac") == true, "the edit recorded: \(software ?? "no software")")
        let after = try FileManager.default.attributesOfItem(atPath: tiff.path(percentEncoded: false))[.systemFileNumber] as? Int
        XCTAssertEqual(after, file, "Variant.tif the same file, not replaced")
        XCTAssertFalse(app.sheets.firstMatch.exists || app.dialogs.firstMatch.exists, "no alert")

        // Handed over again, the file is a rendering: Save Back is greyed out, so the film can't go
        // on twice. Until the app has read it again, the item is still the photo open's.
        openInApp([tiff])
        var enabled = true
        let reopened = Date.now + 30
        while enabled && Date.now < reopened {
            Thread.sleep(forTimeInterval: 0.5)
            app.menuBarItems["File"].click()
            enabled = app.menuItems["Save Back to Original"].isEnabled
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertFalse(enabled, "Save Back for the TIFF saved back and opened again")
    }

    @MainActor func testOpeningAGreyscalePhoto() throws {
        try launch()
        defer { quit() }
        try expectOpensOrSaysWhy(try writeImage(named: "Greyscale.jpg", width: 3000, height: 2000, grey: true))
    }

    @MainActor func testOpeningAOnePixelPhoto() throws {
        try launch()
        defer { quit() }
        try expectOpensOrSaysWhy(try writeImage(named: "One pixel.png", width: 1, height: 1, type: .png))
    }

    /// A JPEG cut off halfway, as a copy that stopped does.
    @MainActor func testOpeningATruncatedPhoto() throws {
        try launch()
        defer { quit() }
        let photo = try writeImage(named: "Truncated.jpg", width: 3000, height: 2000)
        let whole = try Data(contentsOf: photo)
        try whole.prefix(whole.count / 2).write(to: photo)
        try expectOpensOrSaysWhy(photo)
    }

    @MainActor func testOpeningAFileThatIsntAnImage() throws {
        try launch()
        defer { quit() }
        let file = folder.appending(path: "Not an image.jpg")
        try Data("Not an image, whatever its name says.\n".utf8).write(to: file)
        try expectOpensOrSaysWhy(file)
    }

    /// A photo deleted while the app opens it: as soon as the window says it's opening one. Deleted
    /// before, Launch Services drops it and the app never hears of it.
    @MainActor func testOpeningAPhotoDeletedWhileItOpens() throws {
        try launch()
        defer { quit() }
        try expectOpensOrSaysWhy(try writeImage(named: "Deleted.jpg", width: 12000, height: 9000), deletingIt: true)
    }

    /// A folder of 300 photos, chosen in File › Open…, opens on its first, with all of them in the
    /// strip, and the app goes on to the next; none of them is written. From the Open panel, as
    /// Launch Services won't open a folder in the app by Open With (error 256).
    @MainActor func testOpeningAFolderOfHundredsOfPhotos() throws {
        try launch()
        defer { quit() }
        let hundreds = folder.appending(path: "Hundreds", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: hundreds, withIntermediateDirectories: true)
        let photos = try (1...300).map {
            try writeImage(named: "Hundreds/\(String(format: "%03d", $0)).jpg", width: 600, height: 400)
        }
        let before = try photos.map { try Data(contentsOf: $0) }
        // The panel opens the folder Go to Folder (⇧⌘G) goes into, with nothing in it chosen.
        app.typeKey("o", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(hundreds.path(percentEncoded: false) + "\n")
        Thread.sleep(forTimeInterval: 2)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(waitTillSettled(on: "001.jpg"), .opened, "the folder's first photo")
        let strip = app.windows["main"].sliders["Photos"]
        XCTAssert(strip.waitForExistence(timeout: 10), "the strip")
        // A thumbnail and the space after it are 40 points wide.
        XCTAssertEqual(strip.frame.width / 40, 300, accuracy: 1, "300 thumbnails in the strip")
        chooseFromViewMenu("Next Photo")
        XCTAssertEqual(waitTillSettled(on: "002.jpg"), .opened, "the next photo")
        XCTAssert(try photos.map { try Data(contentsOf: $0) } == before, "the photos as they were")
    }

    /// What became of a file asked to open. `unread`: shown from what the app read first, then the
    /// window said it couldn't read the rest, as when the file goes meanwhile.
    private enum Outcome { case opened, refused, unread }

    /// Opens `file` as Finder's Open With does, deleting it as it opens if `deletingIt`, and
    /// waits till it shows or the app says it couldn't open it, then closes the app's alert. Either
    /// will do; a crash, a hang or a change to the file won't.
    @MainActor private func expectOpensOrSaysWhy(_ file: URL, deletingIt: Bool = false) throws {
        let before = try Data(contentsOf: file)
        openInApp([file])
        if deletingIt {
            let window = app.windows["main"]
            let deadline = Date.now + 30
            while Date.now < deadline {
                let title = window.title
                if title.contains("Opening") || title.hasPrefix(file.lastPathComponent) { break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            try FileManager.default.removeItem(at: file)
        }
        let outcome = waitTillSettled(on: file.lastPathComponent)
        print("\(file.lastPathComponent): \(outcome.map { "\($0)" } ?? "neither opened nor refused")")
        XCTAssertNotNil(outcome, "\(file.lastPathComponent) opened, or the app said why not")
        if deletingIt, outcome == .refused || outcome == .unread {
            // Gone, not damaged (#436): Foundation's "…because there is no such file." The render
            // after the failure says "Rendering…" in its place till it ends.
            let window = app.windows["main"]
            let deadline = Date.now + 30
            var title = window.title
            while title.contains("Rendering") && Date.now < deadline {
                Thread.sleep(forTimeInterval: 0.2)
                title = window.title
            }
            XCTAssert(title.contains("there is no such file") && !title.contains("correct format"),
                      "\(file.lastPathComponent)'s message says it's gone: \(title)")
        }
        if outcome == .refused {
            // The alert's OK.
            app.typeKey(.return, modifierFlags: [])
        }
        XCTAssertEqual(app.state, .runningForeground, "the app still running")
        if !deletingIt {
            XCTAssertEqual(try Data(contentsOf: file), before, "\(file.lastPathComponent) as it was")
        }
    }

    /// Waits up to two minutes till the window shows the photo `name` rendered, or says the app
    /// couldn't open or read it; nil if none, as when it hangs.
    @MainActor private func waitTillSettled(on name: String) -> Outcome? {
        let window = app.windows["main"]
        let deadline = Date.now + 120
        while Date.now < deadline {
            let title = window.title
            if title.hasPrefix(name) && (title.contains("Screen size") || title.contains("Full resolution")) {
                return .opened
            }
            if title.contains("Couldn't open “\(name)”") {
                return .refused
            }
            if title.contains("Could not read the original of \(name)") {
                return .unread
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    /// Opens `files` in the app under test, as Finder's Open With does.
    @MainActor func openInApp(_ files: [URL]) {
        let built = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "SpektraMac.app")
        let opened = expectation(description: "Opened \(files.map(\.lastPathComponent))")
        NSWorkspace.shared.open(files, withApplicationAt: built, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            XCTAssertNil(error)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 30)
    }

    /// An image in the test's folder, `width` × `height`, in colour or grey, with `bits` per channel,
    /// as `type`: a gradient from dark blue to light orange.
    @MainActor func writeImage(named name: String, width: Int, height: Int, bits: Int = 8, grey: Bool = false,
                               type: UTType = .jpeg) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: grey ? CGColorSpace.genericGrayGamma2_2 : CGColorSpace.sRGB))
        let alpha = grey ? CGImageAlphaInfo.none : CGImageAlphaInfo.noneSkipLast
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0,
                                              space: space, bitmapInfo: alpha.rawValue))
        let colours = [CGColor(srgbRed: 0.05, green: 0.1, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let url = folder.appending(path: name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssert(CGImageDestinationFinalize(destination))
        return url
    }

    /// A Bayer DNG in the test's folder, `width` × `height`, of a grey growing lighter to the right: the
    /// format `tools/golden.py` writes for the engine's test, which the sandboxed test runner can't
    /// read. By hand, as ImageIO writes no RAW file.
    @MainActor private func writeRAW(named name: String, width: Int, height: Int) throws -> URL {
        func bytes<T: FixedWidthInteger>(_ values: T...) -> Data { bytes(values) }
        func bytes<T: FixedWidthInteger>(_ values: [T]) -> Data { values.map(\.littleEndian).withUnsafeBytes { Data($0) } }
        // XYZ to linear sRGB, so the camera's colours are sRGB's, in ten-thousandths.
        let matrix: [Int32] = [32406, -15372, -4986, -9689, 18758, 415, 557, -2040, 10570]
        let pixels = bytes((0..<height).flatMap { _ in (0..<width).map { UInt16(2000 + $0 * 40000 / width) } })
        // Each tag's number, its TIFF type (1 byte, 2 text, 3 short, 4 long, 5 and 10 fractions), how
        // many of it there are, and its value. The pixels come straight after the file's 8-byte header.
        let tags: [(tag: UInt16, type: UInt16, count: Int, value: Data)] = [
            (254, 4, 1, bytes(UInt32(0))), (256, 4, 1, bytes(UInt32(width))), (257, 4, 1, bytes(UInt32(height))),
            (258, 3, 1, bytes(UInt16(16))), (259, 3, 1, bytes(UInt16(1))),
            (262, 3, 1, bytes(UInt16(32803))),                         // a colour filter array
            (271, 2, 11, Data("SpektraMac\0".utf8)), (272, 2, 12, Data("Test Camera\0".utf8)),
            (273, 4, 1, bytes(UInt32(8))), (274, 3, 1, bytes(UInt16(1))), (277, 3, 1, bytes(UInt16(1))),
            (278, 4, 1, bytes(UInt32(height))), (279, 4, 1, bytes(UInt32(pixels.count))),
            (33421, 3, 2, bytes(UInt16(2), 2)), (33422, 1, 4, Data([0, 1, 1, 2])),  // red, green, green, blue
            (50706, 1, 4, Data([1, 4, 0, 0])), (50707, 1, 4, Data([1, 1, 0, 0])),   // DNG 1.4, readable since 1.1
            (50708, 2, 23, Data("SpektraMac Test Camera\0".utf8)),
            (50714, 3, 1, bytes(UInt16(0))), (50717, 4, 1, bytes(UInt32(65535))),   // black and white
            (50721, 10, 9, bytes(matrix.flatMap { [$0, 10000] })),
            (50728, 5, 3, bytes([UInt32](repeating: 1, count: 6))),                 // the light neutral
            (50778, 3, 1, bytes(UInt16(21))),                                       // D65
        ]
        let directory = 8 + pixels.count
        var entries = bytes(UInt16(tags.count))
        // The values over four bytes, after the directory: its count, 12 bytes a tag, and no next one.
        var values = Data()
        for tag in tags {
            entries += bytes(tag.tag, tag.type) + bytes(UInt32(tag.count))
            if tag.value.count <= 4 {
                entries += tag.value + Data(count: 4 - tag.value.count)
            } else {
                entries += bytes(UInt32(directory + 2 + 12 * tags.count + 4 + values.count))
                values += tag.value + Data(count: tag.value.count % 2)
            }
        }
        let url = folder.appending(path: name)
        try (Data("II".utf8) + bytes(UInt16(42)) + bytes(UInt32(directory)) + pixels + entries + bytes(UInt32(0)) + values).write(to: url)
        return url
    }

    // MARK: Kept edits

    /// Each photo's edit is there again after the app quits and opens anew, and no photo is written
    /// (#408): one with Halation off, turned left, and one left with Halation on and Grain off, whole,
    /// opened again in the other order. A photo's edit is known by what its file holds, so they differ.
    @MainActor func testEditsSurviveARelaunch() throws {
        try launch(photos: 0, arguments: ["-UITestEdits", "Edits-\(UUID().uuidString).json"])
        defer { quit() }
        let turned = try writeImage(named: "Turned.jpg", width: 1200, height: 800)
        let whole = try writeImage(named: "Whole.jpg", width: 900, height: 600)
        let before = try [turned, whole].map { try Data(contentsOf: $0) }
        /// Opens `photo`, and whether it has Halation and Grain on.
        func open(_ photo: URL) throws -> (halation: XCUIElement, grain: XCUIElement) {
            openInApp([photo])
            app.activate()
            waitTillDone(showing: photo.lastPathComponent)
            showTab(.film)
            return (try XCTUnwrap(toggle("Halation")), try XCTUnwrap(toggle("Grain")))
        }
        var switches = try open(turned)
        switches.halation.click()
        XCTAssertNotNil(value(of: switches.halation) { $0 == 0 }, "Halation off")
        choose(["Image", "Rotate Left"])
        waitTillDone(showing: "Turned.jpg")
        XCTAssert(app.windows["main"].title.contains("800 ×"), "turned: “\(app.windows["main"].title)”")
        // Opened for the first time, it has the look of the photo left: Halation off.
        switches = try open(whole)
        XCTAssertNotNil(value(of: switches.halation) { $0 == 0 }, "the look of the photo left")
        switches.halation.click()
        switches.grain.click()
        XCTAssertNotNil(value(of: switches.halation) { $0 == 1 }, "Halation on")
        XCTAssertNotNil(value(of: switches.grain) { $0 == 0 }, "Grain off")

        choose(["SpektraMac", "Quit SpektraMac"])
        XCTAssert(app.wait(for: .notRunning, timeout: 10), "SpektraMac › Quit SpektraMac")
        app.launch()
        XCTAssert(app.windows["main"].appears(within: 30), "the window")

        switches = try open(whole)
        XCTAssertNotNil(value(of: switches.halation) { $0 == 1 }, "Whole.jpg's Halation, on")
        XCTAssertNotNil(value(of: switches.grain) { $0 == 0 }, "Whole.jpg's Grain, off")
        XCTAssert(app.windows["main"].title.hasSuffix("× 600"), "Whole.jpg whole: “\(app.windows["main"].title)”")
        switches = try open(turned)
        XCTAssertNotNil(value(of: switches.halation) { $0 == 0 }, "Turned.jpg's Halation, off")
        XCTAssertNotNil(value(of: switches.grain) { $0 == 1 }, "Turned.jpg's Grain, on")
        XCTAssert(app.windows["main"].title.contains("800 ×"), "Turned.jpg turned: “\(app.windows["main"].title)”")
        XCTAssert(try [turned, whole].map { try Data(contentsOf: $0) } == before, "the photos as they were")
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

    // MARK: Every control

    /// Every item of the menu bar's first four menus, SpektraMac to View, with three photos open for
    /// the strip and what goes through the photos, is pressed, and none may crash or hang the app,
    /// show an error or change nothing (#406). The items are found by walking the menus, not from a
    /// list, so a new one is pressed without editing the test.
    @MainActor func testPressingEveryItemOfTheFirstMenus() throws {
        try launch(photos: 3)
        defer { quit() }
        try pressEveryMenuItem(in: { Array($0.prefix(4)) })
    }

    /// The same for the menus after View, in two tests to keep each under the Slow plan's five
    /// minutes. Crop mode's Image menu is pressed by its shortcuts (`testMenuShortcuts`).
    @MainActor func testPressingEveryItemOfTheOtherMenus() throws {
        try launch(photos: 3)
        defer { quit() }
        try pressEveryMenuItem(in: { Array($0.dropFirst(4)) })
    }

    /// Presses every item of the menus `menus` picks from the menu bar's, but the Apple menu. A
    /// menu's items are read again at each press, which may change them: Hide Inspector becomes Show
    /// Inspector, for one. One that changes nothing is pressed again once the next changes something,
    /// as a switch's side already chosen changes nothing until the other is, and at the menu's end.
    @MainActor private func pressEveryMenuItem(in menus: ([String]) -> [String]) throws {
        try beginWalk(cropping: false)
        var findings: [String] = [], pressed: [String] = [], unchanged: [String] = []
        let bars = menus(app.menuBars.firstMatch.children(matching: .menuBarItem).allElementsBoundByIndex.map(\.title)
            .filter { $0 != "Apple" })
        func pressAgain(_ paths: [[String]]) throws {
            for path in paths {
                let name = path.joined(separator: " › ")
                unchanged.append(name)
                guard let press = try pressItem(in: path[0], findings: &findings, where: { $0 == path }) else {
                    findings.append("\(name): changed nothing, and wasn't there to press again")
                    continue
                }
                if !press.changed {
                    findings.append("\(name): changed nothing")
                }
            }
        }
        for bar in bars {
            var waiting: [[String]] = []
            while let press = try pressItem(in: bar, findings: &findings, where: { !pressed.contains($0.joined(separator: " › ")) }) {
                let name = press.path.joined(separator: " › ")
                pressed.append(name)
                if press.changed {
                    try pressAgain(waiting)
                    waiting = []
                } else if !Self.changesNothingToSee.keys.contains(where: name.hasPrefix) {
                    waiting.append(press.path)
                }
            }
            try pressAgain(waiting)
        }
        try endWalk(pressed: pressed, unchanged: unchanged, findings: findings)
    }

    /// Every button, switch, segment, pop-up and disclosure triangle in the main window, with a photo
    /// open, and each item of a menu a button opens, such as More's: as for the menus. Found by
    /// walking the window, so a new one is pressed without editing the test, and one that shows
    /// only once another is pressed, such as the Print tab's settings, is pressed too.
    @MainActor func testPressingEveryButton() throws {
        try launch()
        defer { quit() }
        try pressEveryButton(cropping: false)
    }

    /// The same in crop mode, for its toolbar and the frame's pickers.
    @MainActor func testPressingEveryButtonInCropMode() throws {
        try launch()
        defer { quit() }
        try pressEveryButton(cropping: true)
    }

    /// Every control of the Settings window, and with no photo open, every button on the canvas, found
    /// by walking them: each must change what the app shows. Twice round, as the one chosen already
    /// changes nothing until another is.
    @MainActor func testPressingEveryButtonOutsideTheWalks() throws {
        try launch(photos: 0)
        defer { quit() }
        let main = app.windows["main"]
        _ = try look()
        restingMenus = Self.elements(of: try app.snapshot()).filter { $0.elementType == .menu }.count
        let toolbar = main.toolbars.firstMatch.frame, settingsPanel = panel.frame
        let onCanvas = try controls(in: main).filter {
            $0.element.frame.minY >= toolbar.maxY && $0.element.frame.maxX <= settingsPanel.minX
        }
        try pressTwiceRound(onCanvas, on: "the empty canvas")

        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssert(settings.waitForExistence(timeout: 5), "the Settings window")
        try pressTwiceRound(try controls(in: settings), on: "the Settings window")
    }

    /// Presses each of `controls` twice round, closing what it opens, and fails on one that changed
    /// nothing either time.
    @MainActor private func pressTwiceRound(_ controls: [Control], on place: String) throws {
        XCTAssertFalse(controls.isEmpty, "controls on \(place)")
        var changed: Set<String> = []
        for control in controls + controls {
            let before = try look().elements
            control.element.click()
            if try look().elements != before {
                changed.insert(control.name)
            }
            if somethingIsOpen(try app.snapshot()) {
                app.typeKey(.escape, modifierFlags: [])
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        let attachment = XCTAttachment(string: controls.map(\.name).joined(separator: "\n"))
        attachment.name = "What was pressed on \(place)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(controls.map(\.name).filter { !changed.contains($0) }, [], "changed nothing on \(place)")
    }

    /// Cancel over the photo and File › Cancel each stop a save, which leaves no file (#406). Of
    /// 100 MP with the lens's diffusion filter on, so that it's under way for seconds.
    @MainActor func testCancellingASave() throws {
        try launch()
        defer { quit() }
        let photo = try writeImage(named: "100 MP.jpg", width: 12000, height: 8400)
        openInApp([photo])
        waitTillDone(showing: photo.lastPathComponent)
        showTab(.camera)
        try XCTUnwrap(toggle("Lens diffusion"), "the lens diffusion's switch").click()
        waitTillDone()
        let main = app.windows["main"]
        for (name, cancel) in [("Cancel over the photo", { main.buttons["Cancel"].click() }),
                               ("File › Cancel", { self.choose(["File", "Cancel"]) })] as [(String, () -> Void)] {
            // Again if Return came back late, the save by then nearly done: as the panel closes on it,
            // XCUITest sometimes waits 5 s for the panel to say that it had the key.
            var file: URL, took: TimeInterval, tries = 0
            repeat {
                tries += 1
                waitTillDone()
                file = fillSavePanel(name: "\(name.hasPrefix("File") ? "Menu" : "Canvas") \(tries).jpg")
                let pressed = Date.now
                app.typeKey(.return, modifierFlags: [])
                took = Date.now.timeIntervalSince(pressed)
            } while took > 3 && tries < 3
            let deadline = Date.now + 20
            while !main.title.contains("Rendering \(file.lastPathComponent)"), Date.now < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            XCTAssert(main.title.contains("Rendering \(file.lastPathComponent)"), "saving: “\(main.title)”")
            cancel()
            waitTillDone()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)), "\(name): no file")
        }
    }

    /// What a control does that the walk can only see as a change: View › Show Original shows the
    /// original; Edit › Redo puts back what Undo took; Preset › Make Default makes the settings the
    /// film's defaults, greying out their Reset arrows at once, and Restore Factory Defaults the film's own; Image › Rotate Left turns
    /// the photo; Help › SpektraMac Help goes to the guide; and SpektraMac › Quit SpektraMac quits.
    /// Crop and Next Photo have tests of their own.
    @MainActor func testWhatTheControlsDo() throws {
        try launch()
        defer { quit() }
        waitForRender()
        let main = app.windows["main"]
        chooseFromViewMenu("Show Original")
        XCTAssert(main.title.hasSuffix("– Original"), "View › Show Original: “\(main.title)”")
        chooseFromViewMenu("Show Original")
        XCTAssertFalse(main.title.hasSuffix("– Original"), "View › Show Original again: “\(main.title)”")

        showTab(.film)
        let halation = try XCTUnwrap(toggle("Halation"))
        halation.click()
        XCTAssertNotNil(value(of: halation) { $0 == 0 }, "Halation off")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertNotNil(value(of: halation) { $0 == 1 }, "Halation on again after Edit › Undo")
        choose(["Edit", "Redo"])
        XCTAssertNotNil(value(of: halation) { $0 == 0 }, "Halation off again after Edit › Redo")

        // Halation off, made the film's default: its Reset arrow is greyed out at once (#423).
        let reset = panel.buttons["Reset Halation"]
        XCTAssertTrue(reset.isEnabled, "Halation's Reset with Halation off, before Make Default")
        choose(["Preset", "Make Default for Kodak Portra 400"])
        XCTAssertFalse(reset.isEnabled, "Halation's Reset straight after Make Default: off is the default")
        XCTAssertNotNil(value(of: halation) { $0 == 0 }, "Halation still off after Make Default")
        choose(["Preset", "Restore Factory Defaults"])
        XCTAssertNotNil(value(of: halation) { $0 == 1 }, "Halation on after Restore Factory Defaults")

        waitForRender()
        // Its size, at the end of the subtitle: 1 200 × 800, its thousands as the Mac's region writes them.
        XCTAssert(main.title.hasSuffix("× 800"), "the photo before it turns: “\(main.title)”")
        choose(["Image", "Rotate Left"])
        waitForRender()
        XCTAssert(main.title.contains("800 ×"), "Image › Rotate Left: “\(main.title)”")

        // In an alert, as the app names the page to the UI tests rather than open the browser.
        choose(["Help", "SpektraMac Help"])
        let guide = app.staticTexts["https://github.com/nainajnahO/SpektraMac/blob/main/docs/guide.md"]
        XCTAssert(guide.waitForExistence(timeout: 5), "Help › SpektraMac Help opens the guide")
        app.typeKey(.escape, modifierFlags: [])

        choose(["SpektraMac", "Quit SpektraMac"])
        XCTAssert(app.wait(for: .notRunning, timeout: 10), "SpektraMac › Quit SpektraMac")
    }

    /// The menus' keyboard shortcuts, each in crop mode or not, as listed, which must change what the
    /// app shows. XCUITest can't read a menu item's shortcut, so they're listed here, from the app's
    /// commands, in an order where each changes something. Not ⌘[ and ⌘], which macOS gives other
    /// keys on a keyboard without brackets of their own, nor ⌥⌘S, Save Back, which needs a TIFF open:
    /// `testSaveBackWritesOverTheTIFFItWasGiven` presses it.
    @MainActor func testMenuShortcuts() throws {
        try launch(photos: 3)
        defer { quit() }
        try beginWalk(cropping: false)
        var findings: [String] = []
        let shortcuts: [(name: String, key: String, modifiers: XCUIElement.KeyModifierFlags, cropping: Bool)] = [
            ("File › Open…", "o", .command, false), ("File › Save…", "s", .command, false),
            ("File › Export LUT…", "e", [.command, .shift], false),
            // The look copied on Print, pasted back over Film.
            ("Edit › Copy Look", "c", [.command, .shift], false), ("View › Film", "2", .command, false),
            ("Edit › Paste Look", "v", [.command, .shift], false),
            ("View › Film", "2", .command, false), ("View › Print", "1", .command, false),
            ("View › Camera Settings", "1", [.command, .option], false), ("View › Print Settings", "3", [.command, .option], false),
            ("View › Film Settings", "2", [.command, .option], false),
            ("View › Zoom In", "+", .command, false), ("View › Zoom Out", "-", .command, false),
            ("View › Zoom In", "+", .command, false), ("View › Zoom to Fit", "0", .command, false),
            ("View › Show Original", "m", [], false), ("View › Hide Inspector", "i", [.command, .control], false),
            ("Image › Crop", "k", .command, false), ("Image › Rotate Left", "l", .command, false),
            ("Image › Rotate Right", "r", .command, false),
            ("Image › Rotate Left, cropping", "l", .command, true), ("Image › Rotate Right, cropping", "r", .command, true),
            ("Image › Crop, cropping", "k", .command, true),
            // Not a menu's: Return on the photo keeps the crop, as Done does (#412).
            ("Return, cropping", XCUIKeyboardKey.return.rawValue, [], true),
            ("Edit › Undo", "z", .command, false), ("Edit › Redo", "z", [.command, .shift], false),
            ("Preset › Open Preset…", "o", [.command, .shift], false), ("Preset › Save Preset…", "s", [.command, .shift], false),
            ("Window › Log", "l", [.command, .option], false),
            ("SpektraMac › Settings…", ",", .command, false), ("Help › SpektraMac Help", "?", .command, false),
        ]
        for shortcut in shortcuts {
            if try putBack(cropping: shortcut.cropping) {
                lastLook = nil
            }
            let before = try lastLook ?? look()
            app.typeKey(shortcut.key, modifierFlags: shortcut.modifiers)
            if try !afterPress(shortcut.name, before: before, cropping: shortcut.cropping, findings: &findings) {
                findings.append("\(shortcut.name): changed nothing")
            }
        }
        XCTAssert(findings.isEmpty, "\(findings.count) findings:\n" + findings.joined(separator: "\n"))
    }

    /// Menu items the walk leaves alone, by title, for what they'd do outside the app.
    private static let menuItemsLeftAlone: [String: String] = [
        "Quit SpektraMac": "ends the app: testWhatTheControlsDo presses it last",
        "Services": "other apps' services",
        "Hide Others": "hides the other apps",
        "Show All": "shows the other apps",
        "AutoFill": "shows your contacts and passwords",
        "Start Dictation…": "asks to turn Dictation on",
        "Emoji & Symbols": "opens macOS's Character Viewer",
        "Move & Resize": "arranges the screen's windows, other apps' too",
        "Full Screen Tile": "arranges the screen's windows, other apps' too",
    ]

    /// macOS's alternates, by identifier: shown in place of the item above them only while ⌥ is
    /// held, they do what it does to every window, or quit.
    private static let alternates: Set<String> = [
        "closeAll:", "miniaturizeAll:", "zoomAll:", "alternateArrangeInFront:", "NSAlternateQuitMenuItem",
    ]

    /// What may change nothing there is to see, by the start of its name: pressed, it mustn't crash
    /// or hang the app, or show an error, and isn't pressed again.
    private static let changesNothingToSee: [String: String] = [
        "Preset › Make Default for": "the settings stay as they are; testWhatTheControlsDo checks what it does",
        "Preset › Restore Factory Defaults": "at the factory defaults already, as the walk leaves them",
        "Edit › Paste Look": "pastes the look Copy Look, just before it, copied from the photo; testMenuShortcuts pastes another",
        "Window › Bring All to Front": "the app's windows are in front already",
        "Window › SpektraMac": "the window is in front already",
        "Window › Fill": "the window fills the screen already, after Zoom",
        "Window › Center": "the window is in the middle already, after Fill",
        "View › Sort By ›": "the test's photos, written one after another, are in the same order by name and by each date",
    ]

    /// The kinds of control in the window that a click presses, by the name a finding gives them.
    private static let pressable: [XCUIElement.ElementType: String] = [
        .button: "button", .checkBox: "switch", .switch: "switch", .radioButton: "segment", .tab: "segment", .popUpButton: "pop-up",
        .menuButton: "menu button", .disclosureTriangle: "disclosure triangle",
    ]

    /// What the app shows: its windows and any menu open, as accessibility sees them, each element a
    /// line of its kind, names, value, state and place; how the main window looks; and the
    /// pasteboard, for Copy.
    private struct Look: Equatable {
        let elements: [String]
        let pixels: Data
        let pasteboard: Int
    }

    /// What the app showed after the last press, if nothing was put back since: what the next press
    /// changes.
    private var lastLook: Look?
    /// The app's elements, as the last look found them, if nothing was put back since: what's put back
    /// is read from them.
    private var lastShown: XCUIElementSnapshot?
    /// Whether the walk's state has the strip of thumbnails, as it had when the walk began.
    private var stripShown = false
    /// How many menus the app has with none open: the Apple menu is one, closed.
    private var restingMenus = 0

    /// Once the photo has rendered, notes what the walk puts back after each press, and puts the
    /// app in `cropping`'s mode.
    @MainActor private func beginWalk(cropping: Bool) throws {
        waitForRender()
        stripShown = app.windows["main"].sliders["Photos"].exists
        restingMenus = Self.elements(of: try app.snapshot()).filter { $0.elementType == .menu }.count
        _ = try look()
        try putBack(cropping: cropping)
        lastLook = nil
    }

    /// Keeps the list of what the walk pressed in the test's result, where it tells whether a control
    /// was reached, and fails on an error in the Log, which a press could have logged and closed, or
    /// on `findings`.
    @MainActor private func endWalk(pressed: [String], unchanged: [String], findings: [String]) throws {
        let attachment = XCTAttachment(string: pressed.joined(separator: "\n")
            + "\n\nChanged nothing the first time, so pressed again after the others:\n" + unchanged.joined(separator: "\n"))
        attachment.name = "What the walk pressed"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.typeKey("l", modifierFlags: [.command, .option])
        let log = app.windows["Log"]
        XCTAssert(log.waitForExistence(timeout: 5), "the Log window")
        let errors = log.staticTexts.matching(NSPredicate(format: "value BEGINSWITH '⚠️'")).allElementsBoundByIndex
            .map { $0.value as? String ?? "" }
        XCTAssert(errors.isEmpty, "errors in the Log:\n" + errors.joined(separator: "\n"))
        XCTAssert(findings.isEmpty, "\(findings.count) findings:\n" + findings.joined(separator: "\n"))
    }

    /// `snapshot` and every element under it.
    private static func elements(of snapshot: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
        [snapshot] + snapshot.children.flatMap { elements(of: $0) }
    }

    /// What the app shows once it has settled: its renders done, and the pointer on the photo, where
    /// nothing shows under it.
    @MainActor private func look() throws -> Look {
        let main = app.windows["main"]
        if main.exists {
            // Read here rather than waited for with an expectation, which looks once a second.
            let deadline = Date.now.addingTimeInterval(30)
            while ["Rendering", "Opening", "– Preview"].contains(where: main.title.contains), Date.now < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            main.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
        }
        Thread.sleep(forTimeInterval: 0.3)
        let shown = try app.snapshot()
        lastShown = shown
        var elements: [String] = []
        func add(_ element: XCUIElementSnapshot, depth: Int) {
            elements.append(String(repeating: " ", count: depth)
                + "\(element.elementType.rawValue) \(element.identifier) “\(element.label)” “\(element.title)” "
                + "\(element.value.map { "\($0)" } ?? "") \(element.isEnabled) \(element.isSelected) \(element.frame)")
            for child in element.children {
                add(child, depth: depth + 1)
            }
        }
        // The menu bar's items change with what's chosen, but not what shows.
        for child in shown.children where child.elementType != .menuBar {
            add(child, depth: 0)
        }
        let mainShown = shown.children.contains { $0.elementType == .window && $0.identifier == "main" }
        return Look(elements: elements, pixels: mainShown ? main.screenshot().pngRepresentation : Data(),
                    pasteboard: NSPasteboard.general.changeCount)
    }

    /// After a press of what's called `name`, with the app showing `before` until then: whether it
    /// changed what the app shows. Records in `findings` an error it showed, in the window's subtitle
    /// or an alert, and throws if the app quit or stopped answering; then puts back what the walk
    /// relies on.
    @MainActor private func afterPress(_ name: String, before: Look, cropping: Bool, findings: inout [String]) throws -> Bool {
        let after: Look
        do {
            after = try look()
        } catch {
            throw Stopped(message: "\(name): the app didn't answer after it: \(error)")
        }
        XCTAssertNotEqual(app.state, .notRunning, "\(name): the app quit")
        findings += after.elements.filter { $0.contains("Couldn’t") || $0.contains("Couldn't") || $0.contains("Could not") }
            .map { "\(name): an error: \($0.trimmingCharacters(in: .whitespaces))" }
        lastLook = try putBack(cropping: cropping) ? nil : after
        return after != before
    }

    private struct Stopped: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    /// Whether the app, as `shown`, has something open over the main window: a menu, a panel, a
    /// sheet, a popover or an alert, which Escape closes as their Cancel.
    private func somethingIsOpen(_ shown: XCUIElementSnapshot) -> Bool {
        let all = Self.elements(of: shown)
        return all.filter { $0.elementType == .menu }.count > restingMenus
            || all.contains { [.sheet, .popover, .dialog, .alert].contains($0.elementType) }
    }

    /// Puts the app back as the walk's state has it, after a press, as the last look found it: what
    /// the press opened closed; the main window there, closed or minimized, and the app, hidden; in
    /// crop mode or not; with the settings and the strip showing, and the photo rather than the
    /// original. Called again before another look, it reads the app anew: from the look before, it
    /// would leave crop mode a second time, which enters it. Says whether there was anything to put back.
    @discardableResult @MainActor private func putBack(cropping: Bool) throws -> Bool {
        var shown = try lastShown ?? app.snapshot()
        var putBack = false
        defer {
            if putBack {
                lastShown = nil
            }
        }
        let main = app.windows["main"]
        if somethingIsOpen(shown) || shown.children.contains(where: { $0.elementType == .window && $0.identifier != "main" })
            || !main.isHittable {
            // Escape only if something's open: in crop mode, it's Cancel.
            var tries = 0
            while tries < 3, somethingIsOpen(shown) {
                app.typeKey(.escape, modifierFlags: [])
                Thread.sleep(forTimeInterval: 0.5)
                shown = try app.snapshot()
                tries += 1
            }
            // Another window, such as About's or the Log, one at a time: closing one can close another.
            let others = app.windows.matching(NSPredicate(format: "identifier != 'main'"))
            var closes = 0
            while closes < 3, others.firstMatch.buttons[XCUIIdentifierCloseWindow].exists {
                others.firstMatch.buttons[XCUIIdentifierCloseWindow].click()
                closes += 1
            }
            if !main.exists || !main.isHittable {
                app.activate()
                if !main.exists || !main.isHittable {
                    // SpektraMac, by its first letter: with no window left, macOS can take the tiling
                    // items out of the open menu, which moves it from under a click, onto the app behind.
                    app.menuBarItems["Window"].click()
                    app.typeKey("s", modifierFlags: [])
                    app.typeKey(.return, modifierFlags: [])
                    XCTAssert(main.waitForExistence(timeout: 5), "the main window back")
                }
            }
            shown = try app.snapshot()
            putBack = true
        }
        var window = Self.elements(of: shown).filter { $0.elementType == .window && $0.identifier == "main" }
        var inWindow = window.flatMap(Self.elements(of:))
        let title = window.first?.title ?? ""
        // The settings, by their tabs: with several photos, the strip is the window's first scroll view.
        // Crop mode has none (#430).
        if !title.hasSuffix("– Cropping"), !inWindow.contains(where: { $0.elementType == .radioButton && $0.label == "Camera" }) {
            app.typeKey("i", modifierFlags: [.command, .control])
            putBack = true
        }
        if title.hasSuffix("– Original") {
            chooseFromViewMenu("Show Original")
            putBack = true
        }
        if title.hasSuffix("– Cropping") != cropping {
            app.typeKey("k", modifierFlags: .command)
            let deadline = Date.now.addingTimeInterval(10)
            while main.title.hasSuffix("– Cropping") != cropping, Date.now < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            putBack = true
            // Out of crop mode, the strip is back.
            window = [try main.snapshot()]
            inWindow = window.flatMap(Self.elements(of:))
        }
        if stripShown, !cropping, !inWindow.contains(where: { $0.elementType == .slider && $0.label == "Photos" }) {
            chooseFromViewMenu("Show Thumbnails")
            putBack = true
        }
        return putBack
    }

    /// Chooses the menu item at `path`: its menu, any submenus, and the item.
    @MainActor private func choose(_ path: [String]) {
        let bar = app.menuBarItems[path[0]]
        bar.click()
        var menu: XCUIElement = bar
        for title in path.dropFirst().dropLast() {
            menu = menu.menuItems[title]
            menu.hover()
        }
        menu.menuItems[path[path.count - 1]].click()
    }

    /// Opens the menu `bar` and presses its first item, by its path, that `wanted` picks: enabled, or
    /// in a submenu, and not left alone. Returns its path and whether it changed what the app shows;
    /// nil, the menu closed again, if there's none.
    @MainActor private func pressItem(in bar: String, findings: inout [String], where wanted: ([String]) -> Bool) throws
        -> (path: [String], changed: Bool)? {
        let before = try lastLook ?? look()
        let menuBarItem = app.menuBarItems[bar]
        menuBarItem.click()
        func first(in menu: XCUIElementSnapshot, at place: [String]) -> [String]? {
            for item in menu.children where item.elementType == .menuItem && item.isEnabled && !item.title.isEmpty
                && Self.menuItemsLeftAlone[item.title] == nil && !Self.alternates.contains(item.identifier) {
                let path = place + [item.title]
                if let submenu = item.children.first(where: { $0.elementType == .menu }) {
                    if let found = first(in: submenu, at: path) {
                        return found
                    }
                } else if wanted(path) {
                    return path
                }
            }
            return nil
        }
        // Open once the click returns: waited for, it's looked for once a second.
        guard let items = try? menuBarItem.menus.firstMatch.snapshot(), let path = first(in: items, at: [bar]) else {
            app.typeKey(.escape, modifierFlags: [])
            return nil
        }
        var menu: XCUIElement = menuBarItem
        for title in path.dropFirst().dropLast() {
            menu = menu.menuItems[title]
            menu.hover()
        }
        menu.menuItems[path[path.count - 1]].click()
        return (path, try afterPress(path.joined(separator: " › "), before: before, cropping: false, findings: &findings))
    }

    /// Presses every control in the main window, as the walk finds them, in `cropping`'s mode. A
    /// disclosure triangle that's open is pressed twice, so what it shows is pressed too; a closed one
    /// once, and left open. A switch is pressed once: turned off, its group's Reset arrow is there to
    /// press.
    @MainActor private func pressEveryButton(cropping: Bool) throws {
        try beginWalk(cropping: cropping)
        var findings: [String] = [], pressed: [String] = [], unchanged: [String] = [], retried: [String] = []
        // Until a round finds nothing new: a control pressed again can show others, as Print does the
        // Print tab's settings.
        repeat {
            while let control = try nextControl(where: { !pressed.contains($0) }) {
                pressed.append(control.name)
                for _ in control.isOpenDisclosure ? 1...2 : 1...1 {
                    let before = try lastLook ?? look()
                    control.element.click()
                    // A menu it opens, such as More's: its items, to press in turn.
                    let items = control.type == .button || control.type == .menuButton
                        ? try openMenu()?.snapshot().children
                            .filter { $0.elementType == .menuItem && $0.isEnabled && !$0.title.isEmpty }.map(\.title) ?? []
                        : []
                    if try !afterPress(control.name, before: before, cropping: cropping, findings: &findings) {
                        unchanged.append(control.name)
                    }
                    for item in items {
                        let name = "\(control.name) › \(item)"
                        pressed.append(name)
                        let before = try lastLook ?? look()
                        control.element.click()
                        openMenu()?.menuItems[item].click()
                        if try !afterPress(name, before: before, cropping: cropping, findings: &findings) {
                            findings.append("\(name): changed nothing")
                        }
                    }
                }
            }
            for name in unchanged where !retried.contains(name) {
                retried.append(name)
                guard let control = try nextControl(where: { $0 == name }) else {
                    findings.append("\(name): changed nothing, and wasn't there to press again")
                    continue
                }
                let before = try lastLook ?? look()
                control.element.click()
                if try !afterPress(name, before: before, cropping: cropping, findings: &findings) {
                    findings.append("\(name): changed nothing")
                }
            }
        } while try nextControl(where: { !pressed.contains($0) }) != nil
        try endWalk(pressed: pressed, unchanged: retried, findings: findings)
    }

    /// A control in the main window, as the walk names and presses it.
    private struct Control {
        let name: String
        let type: XCUIElement.ElementType
        let element: XCUIElement
        let isOpenDisclosure: Bool
    }

    /// The first control in the main window whose name `wanted` picks.
    @MainActor private func nextControl(where wanted: (String) -> Bool) throws -> Control? {
        try controls(in: app.windows["main"]).first { wanted($0.name) }
    }

    /// The enabled controls in `window`, and not its own buttons in its title bar, which the menus'
    /// walk presses as File › Close, Window › Minimize and View › Enter Full Screen. Named by their
    /// kind and label, and their place among those of the same name.
    @MainActor private func controls(in window: XCUIElement) throws -> [Control] {
        var count: [String: Int] = [:]
        return Self.elements(of: try window.snapshot()).compactMap { element in
            guard let kind = Self.pressable[element.elementType], !element.identifier.hasPrefix("_XCUI:") else { return nil }
            let base = "\(kind) “\(element.label.isEmpty ? element.identifier : element.label)”"
            let index = count[base, default: 0]
            count[base] = index + 1
            guard element.isEnabled else { return nil }
            let query = window.descendants(matching: element.elementType)
                .matching(NSPredicate(format: "label == %@ AND identifier == %@", element.label, element.identifier))
            return Control(name: index == 0 ? base : "\(base) #\(index + 1)", type: element.elementType,
                           element: query.element(boundBy: index),
                           isOpenDisclosure: element.elementType == .disclosureTriangle && (element.value as? Int) == 1)
        }
    }

    /// The menu a press opened: the one whose items can be clicked.
    @MainActor private func openMenu() -> XCUIElement? {
        app.menus.allElementsBoundByIndex.first { $0.menuItems.firstMatch.isHittable }
    }

    // MARK: Leaks

    /// Nothing the app was used for leaks (#408): it opens photos, goes to the next, drags a slider,
    /// crops, saves, and opens and closes its other windows, twice, then stays open while
    /// `tools/test.sh`, outside this runner's sandbox, runs `leaks` on it. The two tell each other
    /// by Darwin notifications, as neither may read the other's files.
    @MainActor func testNothingLeaks() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEKTRA_LEAKS"] != nil, "only tools/test.sh can run `leaks`")
        // Where each block was allocated, for `leaks` to say, and freed blocks written over, so that
        // a pointer left in one doesn't hide a leak.
        try launch(environment: ["MallocStackLogging": "lite", "MallocScribble": "1"])
        defer { quit() }
        let window = app.windows["main"]
        for time in 1...2 {
            openInApp([try writePhoto(named: "Alone \(time).jpg")])
            waitTillDone(showing: "Alone \(time).jpg")
            showTab(.camera)
            dragExposure(from: 0.3, to: 0.6 + 0.1 * Double(time))
            waitTillDone()
            app.typeKey("k", modifierFlags: .command)
            XCTAssert(window.buttons["Rotate Left"].waitForExistence(timeout: 10), "crop mode")
            window.buttons["Rotate Left"].click()
            app.typeKey("k", modifierFlags: .command)
            XCTAssert(window.buttons["Rotate Left"].goesAway(within: 10), "out of crop mode")
            waitTillDone()
            let saved = fillSavePanel(name: "Saved \(time).jpg")
            app.typeKey(.return, modifierFlags: [])
            waitTillDone()
            XCTAssert(FileManager.default.fileExists(atPath: saved.path(percentEncoded: false)), "\(saved.lastPathComponent) saved")
            for (name, key, modifiers) in [("Log", "l", [.command, .option]), ("com_apple_SwiftUI_Settings_window", ",", .command)]
                as [(String, String, XCUIElement.KeyModifierFlags)] {
                app.typeKey(key, modifierFlags: modifiers)
                XCTAssert(app.windows[name].waitForExistence(timeout: 5), "\(name) open")
                app.typeKey("w", modifierFlags: .command)
                XCTAssert(app.windows[name].goesAway(within: 5), "\(name) closed")
            }
            openInApp(try (1...3).map { try writePhoto(named: "Together \(time).\($0).jpg") })
            waitTillDone(showing: "Together \(time).1.jpg")
            chooseFromViewMenu("Next Photo")
            waitTillDone(showing: "Together \(time).2.jpg")
        }
        Thread.sleep(forTimeInterval: 2)

        let checked = XCTDarwinNotificationExpectation(notificationName: "nainajnahO.Tests.SpektraMac.leaks-checked")
        notify_post("nainajnahO.Tests.SpektraMac.check-leaks")
        wait(for: [checked], timeout: 120)
    }

    // MARK: Accessibility

    /// The accessibility audit (missing labels, contrast, hit areas, clipped text…) of the main window
    /// with each settings tab showing, and of the Log and Settings windows, in light mode. Any
    /// finding fails the test.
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

    /// The audit of each settings tab with every group's options open, in light and in dark mode: a
    /// state the walk of the buttons reaches and the tabs' audit doesn't, with the options closed
    /// (#406). The walk's other states are menus, panels and the modes the other audits check.
    @MainActor func testAccessibilityAuditWithEveryOptionOpen() throws {
        var findings: [String] = []
        for appearance in ["light", "dark"] {
            try launch(appearance: appearance)
            defer { quit() }
            waitForRender()
            for tab in Tab.allCases {
                showTab(tab)
                // A group switched off by default, such as Lens diffusion, has its options greyed out.
                let closed = panel.disclosureTriangles.matching(NSPredicate(format: "label ENDSWITH ' options' AND value == 0 AND enabled == true"))
                for _ in 0..<10 where closed.count > 0 {
                    closed.firstMatch.click()
                }
                XCTAssertEqual(closed.count, 0, "\(appearance), \(tab) tab: every group's options open")
                // The pointer off the settings, and once the options have opened.
                app.windows["main"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).hover()
                Thread.sleep(forTimeInterval: 1)
                try app.performAccessibilityAudit { issue in
                    findings.append("\(appearance), \(tab) tab: \(Self.describe(issue))")
                    return true
                }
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
        // of 10 (#337). What failed them was their digits, which the audit misreads some of, so the
        // app writes midnight on every line for the tests; a time drawn faint still fails (#420).
        Thread.sleep(forTimeInterval: 2)
        // The Log window's own elements: the main window was audited while it was in front, and
        // behind the Log, macOS dims its title and subtitle below the contrast the audit wants, as
        // for any window that isn't key (#315). `performAccessibilityAudit` is the app's alone.
        try audit("Log window", within: app.windows["Log"])
        // SpektraMac › Settings… (#363): SwiftUI names its window by the scene.
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssert(settings.waitForExistence(timeout: 5), "the Settings window")
        Thread.sleep(forTimeInterval: 2)
        try audit("Settings window", within: settings)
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

    /// Launches the app, in `appearance` and with `environment` and `arguments` if given, and opens `photos` photos in
    /// it together, if any: the first of them shows.
    @MainActor func launch(appearance: String? = nil, photos: Int = 1, environment: [String: String] = [:],
                           arguments: [String] = []) throws {
        continueAfterFailure = true
        folder = URL.temporaryDirectory.appending(path: "SpektraMacUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app = XCUIApplication()
        // Without the windows it had open: each test ends the app (`terminate()`), and macOS would
        // open them again, such as the Log window the audit leaves open (#324).
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-UITesting", "YES"]
            + (appearance.map { ["-UITestAppearance", $0] } ?? []) + arguments
        app.launchEnvironment = environment
        app.launch()
        guard photos > 0 else {
            XCTAssert(app.windows["main"].appears(within: 30), "the window")
            return
        }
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
            .appears(within: seconds)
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
        XCTAssert(item.appears(within: 5), "Edit › Undo")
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
        // Named with its colour model too.
        app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", film + ", ")).firstMatch.click()
    }

    /// The film the photo has already, with the other colour model.
    @MainActor func chooseOtherColourModel() {
        let film = app.popUpButtons["Film"]
        let name = film.value as? String ?? ""
        film.click()
        let item = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", name + ", ")).firstMatch
        XCUIElement.perform(withKeyModifiers: .option) { item.click() }
    }

    @MainActor func choose(filmSize: String) {
        app.popUpButtons["Size"].click()
        app.menuItems[filmSize].click()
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
    @MainActor func toggle(_ group: String) -> XCUIElement? {
        XCTAssert(panel.buttons["Reset \(group)"].appears(within: 5), "Reset \(group)")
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

    /// The darkest and the lightest of `window` at `frame`, in the screen's points, from 0 to 1.
    @MainActor private func tones(of window: XCUIElement, in frame: CGRect) throws -> (darkest: Double, lightest: Double) {
        let image = try XCTUnwrap(NSBitmapImageRep(data: try pixels(of: window, in: frame))?.cgImage)
        var values = [UInt8](repeating: 0, count: image.width * image.height)
        try values.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                                  bytesPerRow: image.width, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (Double(try XCTUnwrap(values.min())) / 255, Double(try XCTUnwrap(values.max())) / 255)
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

extension XCUIElement {
    /// Whether it's there within `seconds`, looked for at once and then ten times a second.
    /// `waitForExistence` first looks after a second, even for what's there already. It's kept where
    /// that second is time to settle: before a measurement, an audit, a frame or a picture read, a
    /// key for a panel or window just opened, or a check that something isn't there.
    @MainActor func appears(within seconds: TimeInterval) -> Bool {
        isThere(true, within: seconds)
    }

    /// Whether it's gone within `seconds`, looked for as ``appears(within:)`` does.
    @MainActor func goesAway(within seconds: TimeInterval) -> Bool {
        isThere(false, within: seconds)
    }

    @MainActor private func isThere(_ there: Bool, within seconds: TimeInterval) -> Bool {
        let deadline = Date.now + seconds
        while exists != there {
            guard Date.now < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }
}
