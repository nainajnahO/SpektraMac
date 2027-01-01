import AppKit
import SpektraEngine
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import SpektraMac

/// Where the Exposure strip draws its dots (``ExposureStrip/dots(of:within:leading:)``): a dot for
/// each run of readings near enough that their dots would touch, which a click on it puts the
/// exposure on, so the exposure's line lands on the dot (#359). It's at the reading of the mark a
/// photo opens at if that's one of them (#364, #363), and otherwise at its first mark's: the
/// exposure on a dot is on a mark's reading, which a crop moves it with.
struct ExposureStripTests {
    @Test(.tags(.logic)) func nearReadingsShareADotAtTheFirstsReading() {
        // People and Faces 0.2 stops apart, Objects 0.3 over Faces: a run of three, as each is
        // within 0.4 stops of the one before, its dot on Objects, the first of them. As shot far
        // from them.
        let readings: [(mark: MeteringMark, ev: Double)] = [(.asShot, -2), (.people, 0.5), (.faces, 0.3), (.objects, 0.8)]
        let dots = ExposureStrip.dots(of: readings, within: 0.4, leading: .asShot)
        #expect(dots.map(\.marks) == [[.asShot], [.objects, .people, .faces]])
        #expect(dots[0].value == -2)
        #expect(dots[1].value == 0.8)
    }

    @Test(.tags(.logic)) func aDotWithTheStartingMarkIsAtItsReading() {
        // Centre-weighted 0.3 over As shot and Objects 0.2 over that: one run, its dot on the mark a
        // photo opens at. Faces far from them, at its own.
        let readings: [(mark: MeteringMark, ev: Double)] = [(.objects, 0.5), (.asShot, 0), (.centreWeighted, 0.3), (.faces, 2)]
        let asShot = ExposureStrip.dots(of: readings, within: 0.4, leading: .asShot)
        #expect(asShot.map(\.marks) == [[.asShot, .centreWeighted, .objects], [.faces]])
        #expect(asShot.map(\.value) == [0, 2])
        let centreWeighted = ExposureStrip.dots(of: readings, within: 0.4, leading: .centreWeighted)
        #expect(centreWeighted.map(\.marks) == asShot.map(\.marks))
        #expect(centreWeighted.map(\.value) == [0.3, 2])
    }
}

extension PhotoModelTests {
    /// The settings from the keyboard, with the focus put on a control as Full Keyboard Access puts
    /// it (#357): on the AppKit element that stands in for the control (``SliderElement``), which
    /// takes the control's keys, and has its actions, itself, whether Keyboard navigation, or an
    /// assistive app, is on or not. On the Exposure strip, Option with an arrow key puts the
    /// exposure on the next mark, or the one before; its value says the mark it's on, and
    /// VoiceOver's actions what each mark meters.
    ///
    /// The settings panel is in a window of the test's own, with a model of the test's own. It's a
    /// suite in ``PhotoModelTests``, as ``EvaluationTests`` is, so that its photo opens in turn with
    /// that suite's.
    @Suite
    final class KeyboardTests {
        private let folder = URL.temporaryDirectory.appending(path: "KeyboardTests-\(UUID().uuidString)")
        private let suite: String
        private let defaults: UserDefaults
        private let model: PhotoModel
        private let window: NSWindow

        init() async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            suite = folder.appending(path: "Settings.plist").path
            defaults = try #require(UserDefaults(suiteName: suite))
            model = PhotoModel(defaults: defaults, addsToRecentPhotos: false)
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 290, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            try await until { !model.films.isEmpty }
        }

        isolated deinit {
            window.close()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        /// The photo is a gradient: As shot reads it at 0, and Centre-weighted a hair over, so they
        /// share one dot, on As shot, once the strip is measured.
        @Test(.tags(.logic)) func optionArrowsPutTheExposureOnAMark() async throws {
            try await show(.camera)
            let strip = try element("Exposure")
            let names = ["As shot", "Centre-weighted"].formatted(.list(type: .and))
            try await until { strip.accessibilityValueDescription() == "\(0.0.formatted(ExposureStrip.stops)) EV, on \(names)" }
            try await focus(strip)

            try await set(\.exposureEV, to: 2, shownBy: strip)
            try press(.left, option: true)
            try await until { model.exposureEV == 0 }
            try await set(\.exposureEV, to: -2, shownBy: strip)
            try press(.right, option: true)
            try await until { model.exposureEV == 0 }
            // Without Option, the arrow steps it a tenth of a stop.
            try press(.right)
            try await until { abs(model.exposureEV - 0.1) < 1e-9 }

            let actions = Set(strip.accessibilityCustomActions()?.map(\.name) ?? [])
            #expect(actions == ["As shot, the exposure the camera chose",
                                "Centre-weighted, meters the whole frame, the centre counting most"], "\(actions)")
        }

        /// A slider takes the focus as the strip does: its arrow keys move it to the next line of its
        /// ruler, and Return opens its typing box, whose field takes the focus. VoiceOver lists Type
        /// Value, which opens it too.
        @Test(.tags(.logic)) func sliderTakesTheFocus() async throws {
            try await show(.print)
            let slider = try element("Amount")
            #expect(slider.accessibilityCustomActions()?.map(\.name) == ["Type Value"])
            try await focus(slider)
            let before = model.controls.glareAmount
            try press(.right)
            try await until { model.controls.glareAmount > before }
            try press(.return)
            try await until { window.firstResponder is NSText }
        }

        /// Return keeps the crop, as Done does, while the photo has the keyboard (#412). While a ratio or
        /// an angle is typed, the first Return sets it and gives the keyboard back to the photo, with crop
        /// mode still on, also held long enough to repeat, and a second keeps the crop (#482).
        @Test(.tags(.logic), arguments: [CropField.ratio, .angle], [false, true])
        func returnKeepsTheCrop(afterTypingIn field: CropField, held isHeld: Bool) async throws {
            let content = NSHostingView(rootView: ContentView().environment(model))
            content.sceneBridgingOptions = [.toolbars, .title]
            window.setContentSize(CGSize(width: 1100, height: 760))
            window.contentView = content
            let before = model.log.count
            model.open([try photo()])
            try await until { model.log.dropFirst(before).contains { $0.message.contains("thumbnails in") } }

            model.beginCropping()
            // The crop's fields are made once the canvas has laid out crop mode.
            try await until { typingField(.ratio) != nil && typingField(.angle) != nil }
            // To Custom's field, and from it to the angle's, each once SwiftUI has the focus there, a turn
            // after AppKit: Custom is chosen as its field takes it, and the ratio suggested goes as it leaves.
            let ratio = try #require(typingField(.ratio))
            #expect(window.makeFirstResponder(ratio))
            try await until { model.cropShape == .custom && !ratio.stringValue.isEmpty }
            if field == .angle {
                #expect(window.makeFirstResponder(try #require(typingField(.angle))))
                try await until { ratio.stringValue.isEmpty }
            }
            // Typed again until the field keeps it: SwiftUI fills the field as it takes the focus.
            let typed = field == .ratio ? "4:5" : "3"
            try await until {
                guard let editor = window.firstResponder as? NSTextView else { return false }
                if editor.string == typed { return true }
                editor.selectAll(nil)
                editor.insertText(typed, replacementRange: editor.selectedRange())
                return false
            }

            try press(.return)
            if isHeld {
                for _ in 1...5 {
                    try await Task.sleep(for: .milliseconds(30))
                    try press(.return, isARepeat: true)
                }
            }
            try await until { !(window.firstResponder is NSText) }
            // Ending, crop mode is still on until the engine has the crop.
            try #require(model.isCropping && !model.isLeavingCropMode, "the field's Return leaves crop mode on")
            switch field {
            case .ratio: #expect(model.typedCropRatio == CGSize(width: 4, height: 5))
            case .angle: #expect(model.markedFraming.angle == 3)
            }

            // Pressed until it's taken: SwiftUI has the focus on the photo a turn after the field is left.
            try await until {
                try press(.return)
                return !model.isCropping
            }
            // Kept once the engine has cropped the photo: 640 × 800 is 4:5 of the photo's 1200 × 800.
            switch field {
            case .ratio: try await until { model.photo?.framing.crop?.size == CGSize(width: 640, height: 800) }
            case .angle: try await until { model.photo?.framing.angle == 3 }
            }
        }

        // MARK: Helpers

        /// A field typed in, in crop mode.
        enum CropField { case ratio, angle }

        /// A key as the keyboard sends it: its code, its characters, and the flags an arrow key carries.
        private enum Key {
            case left, right, `return`

            var code: UInt16 {
                switch self {
                case .left: 123
                case .right: 124
                case .return: 36
                }
            }

            var characters: String {
                switch self {
                case .left: "\u{F702}"
                case .right: "\u{F703}"
                case .return: "\r"
                }
            }

            var flags: NSEvent.ModifierFlags { self == .return ? [] : [.numericPad, .function] }
        }

        /// Presses `key` in the window as the keyboard does, with Option if `option`, or
        /// again as it's held if `isARepeat`.
        private func press(_ key: Key, option: Bool = false, isARepeat: Bool = false) throws {
            let characters = key.characters
            let flags = option ? key.flags.union(.option) : key.flags
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, characters: characters,
                                                      charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: key.code))
            window.sendEvent(event)
        }

        /// Puts the focus on `element` as Full Keyboard Access does: it takes the keyboard focus.
        private func focus(_ element: SliderElement.Element) async throws {
            element.setAccessibilityFocused(true)
            try await until { window.firstResponder === element }
        }

        /// Sets the model's `property` to `value`, once `element` shows it: the keys act on the value
        /// the control shows.
        private func set(_ property: ReferenceWritableKeyPath<PhotoModel, Double>, to value: Double,
                         shownBy element: SliderElement.Element) async throws {
            model[keyPath: property] = value
            try await until { element.accessibilityValue() as? Double == value }
        }

        /// The settings panel on `category`'s tab, with a photo open, once its renders are done.
        private func show(_ category: SettingsCategory) async throws {
            window.contentView = NSHostingView(rootView: SettingsPanel(category: category).environment(model))
            let before = model.log.count
            model.open([try photo()])
            try await until { model.log.dropFirst(before).contains { $0.message.contains("thumbnails in") } }
        }

        /// The element that stands in for the control named `title`.
        private func element(_ title: String) throws -> SliderElement.Element {
            func find(in view: NSView) -> SliderElement.Element? {
                if let element = view as? SliderElement.Element, element.accessibilityLabel() == title {
                    return element
                }
                return view.subviews.lazy.compactMap(find).first
            }
            return try #require(window.contentView.flatMap(find), "the \(title) control")
        }

        /// The field for Custom's ratio, or one for the angle beside a tape, which shows a degree sign.
        /// SwiftUI names them for assistive apps on elements of their own, not on the fields' views.
        private func typingField(_ field: CropField) -> NSTextField? {
            func find(in view: NSView) -> NSTextField? {
                if let found = view as? NSTextField, found.isEditable, found.stringValue.contains("°") == (field == .angle) {
                    return found
                }
                return view.subviews.lazy.compactMap(find).first
            }
            return window.contentView.flatMap(find)
        }

        /// A photo of 1200 × 800 in the test's folder: a gradient from dark blue to light orange.
        private func photo() throws -> URL {
            let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let colours = [CGColor(srgbRed: 0.05, green: 0.1, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1)]
            let gradient = try #require(CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: nil))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1200, y: 800), options: [])
            let url = folder.appending(path: "Photo.jpg")
            let record = EditRecord(software: "KeyboardTests", summary: "", keywords: [], controls: Controls())
            try #require(context.makeImage()).write(to: url, as: .jpeg, metadata: nil, record: record)
            return url
        }

        /// The line of the wait that timed out, and what the Log said last.
        private struct TimedOut: Error {
            let line: Int
            let log: [String]
        }

        private func until(timeout: Duration = .seconds(30), line: Int = #line, _ condition: () throws -> Bool) async throws {
            let deadline = ContinuousClock.now + timeout
            while try !condition() {
                guard ContinuousClock.now < deadline else { throw TimedOut(line: line, log: model.log.suffix(8).map(\.message)) }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }
}
