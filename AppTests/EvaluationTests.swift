import AppKit
import Observation
import OSLog
import SpektraEngine
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import SpektraMac

extension PhotoModelTests {
    /// What each action makes SwiftUI evaluate again, and what the engine renders: the menus, the
    /// window's body, its toolbar, the settings panel and the photo strip (#403). Every smoothness
    /// regression so far was one of them evaluated again at each step of a slider or as a photo opened
    /// (#148, #386, #390), and was found by feel.
    ///
    /// The window is the app's ``ContentView`` in a window of the test's own, with its toolbar, and a
    /// model of the test's own, so a run leaves the app's settings and Open Recent as they were. Its
    /// views log each evaluation of their body while ``Evaluations/areLogged``, with SwiftUI's
    /// `_logChanges()`, read back from the process's own log. SwiftUI's instrument names the views too,
    /// but only those made after the recording starts, in a recording of every process on the Mac. The
    /// menus are `Commands`, which can't log: they count as evaluated when a property of the model they
    /// read changes, as SwiftUI's Observation tracks it.
    ///
    /// Where the issue sets no rule, a test holds an action to the most it evaluated in 25 runs when the
    /// test was written, and one more: whether two of the model's changes land in one update of the
    /// window or two depends on timing, which moved each count by one. More is a regression to look
    /// at, fewer a ceiling to lower. What none of them evaluated stays at none.
    ///
    /// It's a suite in ``PhotoModelTests``, so that its tests run one at a time with that suite's, as
    /// its model has an engine of its own on the one GPU too: beside them, a photo there wasn't
    /// decoded within the 50 ms its test gives it (#443).
    @Suite
    final class EvaluationTests {
        private let folder = URL.temporaryDirectory.appending(path: "EvaluationTests-\(UUID().uuidString)")
        private let suite: String
        private let defaults: UserDefaults
        private let model: PhotoModel
        private let window: NSWindow
        /// Copy Look's, rather than the Mac's own.
        private let pasteboard = NSPasteboard(name: NSPasteboard.Name("EvaluationTests-\(UUID().uuidString)"))

        init() async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            suite = folder.appending(path: "Settings.plist").path
            defaults = try #require(UserDefaults(suiteName: suite))
            model = PhotoModel(defaults: defaults, addsToRecentPhotos: false, pasteboard: pasteboard)
            let content = NSHostingView(rootView: ContentView().environment(model))
            // The toolbar is the window's, as it is in the app's own window.
            content.sceneBridgingOptions = [.toolbars, .title]
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 760),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = content
            window.makeKeyAndOrderFront(nil)
            Evaluations.areLogged = true
            try await until { !model.films.isEmpty }
        }

        isolated deinit {
            Evaluations.areLogged = false
            window.close()
            pasteboard.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        // MARK: A slider

        /// A held slider's step renders one preview, and evaluates none of the menus, the window, the
        /// toolbar or the strip: each of them read the controls once (#148, #386). After the drag's first
        /// step, which shows the window's subtitle going from the screen size to the preview's.
        @Test(.tags(.logic)) func sliderStepEvaluatesNoneButTheSettings() async throws {
            try await open(2)
            model.isAdjusting = true
            let first = model.log.count
            model.controls.printExposure += 0.1
            try await until { messages(since: first).contains(where: isPreview) }
            let step = try await evaluations { model.controls.printExposure += 0.1 } until: { $0.contains(where: isPreview) }
            #expect(!step.menus && step.window == 0 && step.toolbar == 0 && step.strip == 0, "\(step)")
            #expect(step.renders.count(where: isPreview) == 1, "\(step.renders)")
            model.isAdjusting = false
        }

        /// A slider dragged and let go: a preview at most at each step, then the finished render once,
        /// and none of the menus, the toolbar or the strip. The window's subtitle says what shows: the
        /// preview at the first step, then rendering, then the finished render.
        @Test(.tags(.logic)) func sliderDrag() async throws {
            try await open(2)
            let drag = try await evaluations {
                model.isAdjusting = true
                for _ in 0..<5 {
                    let before = model.log.count
                    model.controls.printExposure += 0.1
                    try await until { messages(since: before).contains(where: isPreview) }
                }
                model.isAdjusting = false
            } until: { $0.contains(where: isFinished) && $0.contains(where: isStrips) }
            #expect(!drag.menus && drag.toolbar == 0 && drag.strip == 0, "\(drag)")
            #expect(drag.window <= 5, "\(drag)")
            #expect(drag.renders.count(where: isPreview) <= 5, "\(drag.renders)")
            #expect(drag.renders.count(where: isFinished) == 1, "\(drag.renders)")
        }

        // MARK: Photos

        /// Opening photos, two together, so the strip shows: none of the menus (#390). The window
        /// twice, as the first photo puts Crop in the toolbar and the second the strip; the settings
        /// once, for the strips' thumbnails, which come in one change; the strip as it's made and laid
        /// out. The window's title and the line under it follow what it says (``WindowTitle``), and
        /// the toolbar's Crop is greyed out until the photo's original arrives (``ContentView/CropToggle``),
        /// each in a view of its own. Before #390, the menus at each of three changes, and the window
        /// 7 times.
        @Test(.tags(.logic)) func openingPhotos() async throws {
            let urls = try [photo(1), photo(2)]
            let opening = try await evaluations { model.open(urls) } until: { $0.contains(where: isStrips) }
            // The strip and its row show, so a test that finds them unevaluated means something.
            #expect(opening.strip >= 1 && opening.views["Row", default: 0] >= 1, "\(opening.views)")
            #expect(!opening.menus && opening.isAtMost((window: 2, toolbar: 0, settings: 1, strip: 2)), "\(opening)")
            #expect(opening.title <= 5 && opening.crop <= 2, "\(opening)")
            #expect(opening.renders.count(where: isPreview) == 1, "\(opening.renders)")
        }

        /// The next of the photos opened together: none of the menus, the window or the toolbar, and
        /// the settings twice, as the photo opens and for the strips' thumbnails (#390). Before, the
        /// menus, and the window 6 times.
        @Test(.tags(.logic)) func nextPhoto() async throws {
            try await open(2)
            let next = try await evaluations { model.step(by: 1) } until: { $0.contains(where: isStrips) }
            #expect(!next.menus && next.isAtMost((window: 0, toolbar: 0, settings: 2, strip: 0)), "\(next)")
            #expect(next.title <= 5 && next.crop <= 3, "\(next)")
            // The strip's row of thumbnails, which would go through all the photos again: 4,000 held
            // the app up for seconds.
            #expect(next.views["Row", default: 0] == 0, "\(next.views)")
        }

        // MARK: The window

        /// Crop mode, and leaving it.
        @Test(.tags(.logic)) func crop() async throws {
            try await open(1)
            let crop = try await evaluations {
                model.beginCropping()
                try await settle()
                model.cancelCropping()
            } until: { _ in !model.isCropping }
            #expect(crop.isAtMost((window: 4, toolbar: 4, settings: 0, strip: 0)), "\(crop)")
        }

        /// A drag of the crop's frame, whose first step makes Crop say Done and Reset work: no step
        /// evaluates the menus, the window, its settings or the crop's pickers, or draws either
        /// straightening tape again, and Crop's evaluated for the first alone (#430). Before, each step
        /// evaluated the window and drew both tapes.
        @Test(.tags(.logic)) func cropDrag() async throws {
            try await open(1)
            model.beginCropping()
            try await settle()
            let start = try await evaluations {
                model.cropSelection = model.cropSelection.insetBy(dx: 40, dy: 40)
            } until: { _ in true }
            #expect(!start.menus && start.isAtMost((window: 0, toolbar: 0, settings: 0, strip: 0)), "\(start)")
            // Counted here, so finding none in the rest of the drag means something.
            #expect(start.crop >= 1 && start.pickers == 0 && start.tapes == 0, "\(start)")
            let drag = try await evaluations {
                for _ in 0..<5 {
                    model.cropSelection = model.cropSelection.insetBy(dx: 10, dy: 10)
                    try await Task.sleep(for: .milliseconds(50))
                }
            } until: { _ in true }
            #expect(!drag.menus && drag.isAtMost((window: 0, toolbar: 0, settings: 0, strip: 0)), "\(drag)")
            #expect(drag.crop == 0 && drag.pickers == 0 && drag.tapes == 0, "\(drag)")
            #expect(drag.renders.isEmpty, "\(drag.renders)")
            // So are the tapes and the pickers.
            let turn = try await evaluations { model.straighten(to: 5) } until: { _ in true }
            // One tape on each side, in the ink that shows: drawing the other too made a turn miss frames (#430).
            #expect(turn.tapes == 2, "\(turn)")
            let shape = try await evaluations { model.chooseCropShape(.square) } until: { _ in true }
            #expect(shape.pickers >= 1, "\(shape)")
        }

        /// Undo of a slider's change: a preview and the finished render, as the change did, and none of
        /// the menus, the toolbar or the strip. The window's subtitle follows the renders.
        @Test(.tags(.logic)) func undo() async throws {
            try await open(2)
            let undoManager = try #require(model.undoManager, "The window has no undo manager")
            let before = model.log.count
            undoManager.beginUndoGrouping()
            model.controls.printExposure += 0.1
            undoManager.endUndoGrouping()
            try await until { messages(since: before).contains(where: isStrips) }
            try await settle()
            let undo = try await evaluations { undoManager.undo() } until: { $0.contains(where: isStrips) }
            #expect(!undo.menus && undo.toolbar == 0 && undo.strip == 0, "\(undo)")
            #expect(undo.isAtMost((window: 4, toolbar: 0, settings: 5, strip: 0)), "\(undo)")
        }

        // MARK: Settings

        /// Another of the inspector's tabs, chosen on its switch in the toolbar: the window once, as
        /// it keeps which tab shows, and the settings once, for the tab's own. None of the toolbar or
        /// the strip, and nothing is rendered.
        ///
        /// In a window of a SwiftUI scene, added to the app for the test: which tab shows is kept for
        /// a window's scene (`@SceneStorage`), and in the other tests' window, which has none, choosing
        /// one changes nothing.
        @Test(.tags(.logic)) func settingsTab() async throws {
            window.contentView = nil
            // Its own each time, as a scene can't be taken out of the app again.
            let id = "EvaluationTests-\(UUID().uuidString)"
            let scene = NSHostingSceneRepresentation { [model] in
                Window("EvaluationTests", id: id) {
                    ContentView().environment(model)
                }
                .defaultSize(width: 1100, height: 760)
                .restorationBehavior(.disabled)
            }
            NSApp.addSceneRepresentation(scene)
            scene.environment.openWindow(id: id)
            defer { scene.environment.dismissWindow(id: id) }
            let urls = try [photo(1), photo(2)]
            let opening = try await evaluations { model.open(urls) } until: { $0.contains(where: isStrips) }
            // The strip shows, so a test that finds it unevaluated means something.
            #expect(opening.strip >= 1, "\(opening)")

            let shown = try #require(NSApp.windows.first { $0.identifier?.rawValue == id }?.contentView?.superview)
            let tabs = try #require(segmentedControls(in: shown).first { $0.segmentCount == SettingsCategory.allCases.count })
            for tab in SettingsCategory.allCases.indices where tab != tabs.selectedSegment {
                let choice = try await evaluations {
                    tabs.selectedSegment = tab
                    tabs.sendAction(tabs.action, to: tabs.target)
                } until: { _ in true }
                // Evaluated at all, the settings show the tab chosen.
                #expect(choice.settings == 1, "\(choice)")
                #expect(!choice.menus && choice.isAtMost((window: 1, toolbar: 0, settings: 1, strip: 0)), "\(choice)")
                #expect(choice.renders.isEmpty, "\(choice.renders)")
            }
        }

        /// The segmented controls in `view`.
        private func segmentedControls(in view: NSView) -> [NSSegmentedControl] {
            ((view as? NSSegmentedControl).map { [$0] } ?? []) + view.subviews.flatMap(segmentedControls)
        }

        /// Choosing where photos open, in the Settings window: it changes no photo, so it evaluates
        /// none of the menus, the window, the toolbar or the strip, and renders nothing (#363).
        @Test(.tags(.logic)) func startingExposure() async throws {
            try await open(1)
            let choice = try await evaluations { model.startingExposure = .centreWeighted } until: { _ in true }
            #expect(!choice.menus && choice.window == 0 && choice.toolbar == 0 && choice.strip == 0, "\(choice)")
            #expect(choice.isAtMost((window: 0, toolbar: 0, settings: 1, strip: 0)), "\(choice)")
            #expect(choice.renders.isEmpty, "\(choice.renders)")
        }

        /// Choosing the colour model films are offered with, in the Settings window: it changes no
        /// photo either, so it evaluates only the settings and renders nothing (#465).
        @Test(.tags(.logic)) func defaultColourModel() async throws {
            try await open(1)
            let choice = try await evaluations { model.defaultColourModel = .athanor } until: { _ in true }
            #expect(!choice.menus && choice.window == 0 && choice.toolbar == 0 && choice.strip == 0, "\(choice)")
            #expect(choice.isAtMost((window: 0, toolbar: 0, settings: 1, strip: 0)), "\(choice)")
            #expect(choice.renders.isEmpty, "\(choice.renders)")
        }

        /// The other colour model, as the film menu sets it: as another size of film.
        @Test(.tags(.logic)) func colourModel() async throws {
            try await open(2)
            let choice = try await evaluations {
                model.controls = model.controls.choosing(colourModel: .athanor)
            } until: { $0.contains(where: isStrips) }
            #expect(!choice.menus && choice.toolbar == 0 && choice.strip == 0, "\(choice)")
            #expect(choice.isAtMost((window: 4, toolbar: 0, settings: 5, strip: 0)), "\(choice)")
            #expect(choice.renders.count(where: isFinished) == 1, "\(choice.renders)")
        }

        /// Another size of film, as its menu sets it: a preview and the finished render, as Undo of a
        /// slider's change does, within Undo's counts, and none of the menus, the toolbar or the strip.
        @Test(.tags(.logic)) func filmSize() async throws {
            try await open(2)
            let choice = try await evaluations {
                model.controls = model.controls.choosing(filmSize: .sixBySeven)
            } until: { $0.contains(where: isStrips) }
            #expect(!choice.menus && choice.toolbar == 0 && choice.strip == 0, "\(choice)")
            #expect(choice.isAtMost((window: 4, toolbar: 0, settings: 5, strip: 0)), "\(choice)")
            #expect(choice.renders.count(where: isFinished) == 1, "\(choice.renders)")
        }

        // MARK: Looks

        /// Copy Look changes nothing on screen, so it evaluates nothing again. Paste Look of another
        /// look renders a preview and the finished render, as Undo of a slider's change does, within
        /// Undo's counts, and evaluates none of the menus, the toolbar or the strip (#371).
        @Test(.tags(.logic)) func copyAndPasteLook() async throws {
            try await open(1)
            let copy = try await evaluations { model.copyLook() } until: { $0.contains { $0.hasPrefix("Copied the look") } }
            #expect(!copy.menus && copy.isAtMost((window: 0, toolbar: 0, settings: 0, strip: 0)), "\(copy)")
            let before = model.log.count
            model.controls.grainSize += 0.2
            try await until { messages(since: before).contains(where: isStrips) }
            try await settle()
            let paste = try await evaluations { model.pasteLook() } until: { $0.contains(where: isStrips) }
            #expect(!paste.menus && paste.toolbar == 0 && paste.strip == 0, "\(paste)")
            #expect(paste.isAtMost((window: 4, toolbar: 0, settings: 5, strip: 0)), "\(paste)")
        }

        // MARK: Saving

        /// Save Back of the TIFF the photo opened from renders at full resolution, which nothing on
        /// screen shows: the window's subtitle says what it's doing, and the menus grey out Save while
        /// it's under way. The window was evaluated 3 times in each of 25 runs, as the subtitle said it
        /// was rendering, then writing, then what the canvas shows. None of the toolbar, the settings or
        /// the strip (#371).
        @Test(.tags(.logic)) func saveBack() async throws {
            let url = try photo(1, as: .tiff, recorded: false)
            let before = model.log.count
            model.open([url])
            try await until { messages(since: before).contains(where: isStrips) }
            let saving = try await evaluations { model.saveBack() } until: { $0.contains { $0.hasPrefix("Saved back to") } }
            #expect(saving.isAtMost((window: 4, toolbar: 0, settings: 0, strip: 0)), "\(saving)")
        }

        // MARK: Counting

        /// What an action made SwiftUI evaluate again, and what the engine rendered.
        struct Evaluated: CustomStringConvertible {
            /// Whether a property of the model that the menus read changed.
            var menus = false
            /// Each view's evaluations, by its type's name.
            var views: [String: Int] = [:]
            /// What SwiftUI said changed, for each evaluation.
            var changes: [String] = []
            var renders: [String] = []

            var window: Int { views["ContentView", default: 0] }
            var toolbar: Int { views["ShowPicker", default: 0] + views["MoreButton", default: 0] }
            var settings: Int { views["SettingsPanel", default: 0] }
            var strip: Int { views["PhotoStrip", default: 0] }
            /// The window's title and the line under it, Edit › Copy's photo and the toolbar's Crop:
            /// each in a view of its own, so what they show doesn't evaluate the window (#390).
            var title: Int { views["WindowTitle", default: 0] }
            var copy: Int { views["CopiesFinishedPhoto", default: 0] }
            var crop: Int { views["ContentView.CropToggle", default: 0] }

            /// Crop mode's straightening tapes, one on each side, and both inks' while they fade.
            var tapes: Int { views["StraighteningRuler.Tape", default: 0] }

            /// Crop mode's pickers: what a drag moves, and the shapes.
            var pickers: Int { views["CropControls", default: 0] }

            /// Whether the window, the toolbar, the settings panel and the strip were each evaluated
            /// no more than `most` times.
            func isAtMost(_ most: (window: Int, toolbar: Int, settings: Int, strip: Int)) -> Bool {
                window <= most.window && toolbar <= most.toolbar && settings <= most.settings && strip <= most.strip
            }

            var description: String {
                "menus \(menus), window \(window), toolbar \(toolbar), settings \(settings), strip \(strip), "
                    + "title \(title), copy \(copy), crop \(crop), tapes \(tapes), pickers \(pickers), renders \(renders): \(changes)"
            }
        }

        /// Runs `action`, waits until the Log's messages since it satisfy `done` and the window has
        /// updated, and counts what was evaluated in the meantime.
        private func evaluations(during action: () async throws -> Void,
                                 until done: ([String]) -> Bool) async throws -> Evaluated {
            try await settle()
            let menus = Mutex(false)
            withObservationTracking {
                evaluate(AppCommands(model: model))
                evaluate(ViewCommands(model: model))
            } onChange: {
                menus.withLock { $0 = true }
            }
            // The log's clock was 12 ms behind this one, which left out what the action evaluated at once.
            // Nothing is evaluated in the last of the wait before it (``settle()``).
            let start = Date.now.addingTimeInterval(-0.1)
            let logged = model.log.count
            try await action()
            try await until { done(messages(since: logged)) }
            try await settle()

            var evaluated = Evaluated(menus: menus.withLock { $0 }, renders: messages(since: logged))
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let entries = try store.getEntries(at: store.position(date: start), matching:
                NSPredicate(format: "subsystem == 'com.apple.SwiftUI' AND category == 'Changed Body Properties'"))
            for case let entry as OSLogEntryLog in entries where entry.date >= start {
                // "ContentView: _model changed."
                let name = String(entry.composedMessage.prefix { $0 != ":" })
                evaluated.views[name, default: 0] += 1
                evaluated.changes.append(entry.composedMessage)
            }
            return evaluated
        }

        /// Evaluates `commands`' body, as SwiftUI does. Through `any Commands`, not inlined: with their
        /// own types, the test target doesn't link, as SwiftUI doesn't export a part of them.
        @inline(never) private func evaluate(_ commands: any Commands) {
            _ = commands.body
        }

        /// Lets SwiftUI update the window for what's changed, and the log catch up.
        private func settle() async throws {
            try await Task.sleep(for: .milliseconds(300))
        }

        // MARK: Helpers

        /// Opens `count` photos, the first showing, once its renders are done.
        private func open(_ count: Int) async throws {
            let urls = try (1...count).map { try photo($0) }
            let before = model.log.count
            model.open(urls)
            try await until { messages(since: before).contains(where: isStrips) }
        }

        /// Photo `number`, of 1200 × 800 in the test's folder, as `type`: a gradient, a little
        /// different for each, as a photo's edit is kept by its contents. Written as Save writes one,
        /// `recorded`, or else as a camera or another app does, which Save Back may write over.
        private func photo(_ number: Int, as type: UTType = .jpeg, recorded: Bool = true) throws -> URL {
            let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let shade = Double(number) / 10
            let colours = [CGColor(srgbRed: 0.05, green: 0.1, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.95, green: 0.7, blue: shade, alpha: 1)]
            let gradient = try #require(CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: nil))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1200, y: 800), options: [])
            let url = folder.appending(path: "\(number)").appendingPathExtension(for: type)
            let image = try #require(context.makeImage())
            if recorded {
                let record = EditRecord(software: "EvaluationTests", summary: "", keywords: [], controls: Controls())
                try image.write(to: url, as: type, metadata: nil, record: record)
            } else {
                let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(destination, image, nil)
                try #require(CGImageDestinationFinalize(destination))
            }
            return url
        }

        private func messages(since start: Int) -> [String] {
            model.log.dropFirst(start).map(\.message)
        }

        private func isPreview(_ message: String) -> Bool {
            message.hasPrefix("Rendered preview") || message.hasPrefix("Showed the kept screen size")
        }

        /// The render that follows a preview once things are still: the canvas's size, or the whole
        /// photo where the canvas shows it no smaller.
        private func isFinished(_ message: String) -> Bool {
            message.hasPrefix("Rendered screen size") || message.hasPrefix("Rendered full resolution")
        }

        /// The strips are the last of a photo's renders.
        private func isStrips(_ message: String) -> Bool {
            message.contains("thumbnails in")
        }

        /// What the Log said last, when a wait timed out.
        private struct TimedOut: Error {
            let log: [String]
        }

        private func until(timeout: Duration = .seconds(30), _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + timeout
            while !condition() {
                guard ContinuousClock.now < deadline else { throw TimedOut(log: model.log.suffix(8).map(\.message)) }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }
}
