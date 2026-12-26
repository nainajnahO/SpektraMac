import OSLog
import SpektraEngine
import SwiftUI

@main
struct SpektraMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var model: PhotoModel { delegate.model }

    // Nothing in `body` reads the controls, as nothing in the window's does (``ContentView``): a
    // change to them would evaluate the menus and both windows again at every step of a slider
    // (#386).
    var body: some Scene {
        Window("SpektraMac", id: "main") {
            ContentView()
                .environment(model)
        }
        .defaultSize(width: 1100, height: 760)
        // Launched by the UI tests, at its default size and place, which it doesn't keep: a saved
        // window size changes what the accessibility audit finds (#337).
        .restorationBehavior(AppDelegate.isUITesting ? .disabled : .automatic)
        .commands { AppCommands(model: model) }

        // A window of its own: the settings have the main window's inspector.
        Window("Log", id: "log") {
            LogView()
                .environment(model)
        }
        .defaultSize(width: 420, height: 480)
        .restorationBehavior(AppDelegate.isUITesting ? .disabled : .automatic)
        // Window › Log: the Log has no button in the main window.
        .keyboardShortcut("l", modifiers: [.command, .option])

        // SpektraMac › Settings… (⌘,).
        Settings {
            SettingsWindow()
                .environment(model)
        }
    }
}

/// The menus' commands, but for the View menu's (``ViewCommands``). Of their own rather than in the
/// scene's body, so a change to what they read evaluates them alone, not the windows too, and the
/// tests can check what they read (#403). Nothing here reads the controls (#386), nor what changes
/// as a photo opens: the items that show it read it in views of their own (``SaveItems``), so an
/// opening doesn't evaluate every menu again (#390).
struct AppCommands: Commands {
    let model: PhotoModel

    var body: some Commands {
        // Nothing here prints.
        CommandGroup(replacing: .printItem) {}
        CommandGroup(after: .newItem) {
            Button("Open…", systemImage: "folder") { model.isImporting = true }
                .keyboardShortcut("o", modifiers: .command)
            OpenRecentMenu(model: model)
            Divider()
            SaveItems(model: model)
        }
        // After Edit's Copy and Paste, which copy the finished photo: a look is every setting but the
        // exposure, and Photos' Copy and Paste Edits have these shortcuts.
        CommandGroup(after: .pasteboard) {
            Divider()
            Group {
                Button("Copy Look", systemImage: "doc.on.doc") { model.copyLook() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Paste Look", systemImage: "doc.on.clipboard") { model.pasteLook() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            .disabled(!model.canUsePresets)
        }
        InspectorCommands()
        ViewCommands(model: model)
        // The user guide on GitHub: there's no help book.
        CommandGroup(replacing: .help) {
            Link("SpektraMac Help", destination: URL(string: "https://github.com/nainajnahO/SpektraMac/blob/main/docs/guide.md")!)
                .keyboardShortcut("?", modifiers: .command)
                // Launched by the UI tests, an alert names the page rather than the browser opening it:
                // nobody is there to close it (#406).
                .transformEnvironment(\.openURL) { openURL in
                    guard AppDelegate.isUITesting else { return }
                    openURL = OpenURLAction { url in
                        model.failure = PhotoModel.Failure(title: "SpektraMac Help", message: url.absoluteString)
                        return .handled
                    }
                }
        }
        CommandMenu("Image") {
            ImageItems(model: model)
        }
        CommandMenu("Preset") {
            Group {
                Button("Open Preset…") { model.isImportingPreset = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Save Preset…") { model.savePreset() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                MakeDefaultButton(model: model)
                Button("Restore Factory Defaults") { model.restoreFactoryDefaults() }
            }
            .disabled(!model.canUsePresets)
        }
    }
}

/// Whether the window's views log each evaluation of their body, with what changed it (SwiftUI's
/// `_logChanges()`): only while the evaluation tests count them (#403), as each costs a log entry.
enum Evaluations {
    static var areLogged = false
}

/// Preset › Make Default for the film, in a view of its own: its title reads the film from the
/// controls, and read in the scene's body, every step of a slider evaluated the menus and the
/// windows again (#386), as Print | Film once did the toolbar (``ShowPicker``). Read in
/// ``AppCommands``' body, it would evaluate all the menus again (`EvaluationTests`).
private struct MakeDefaultButton: View {
    let model: PhotoModel

    var body: some View {
        Button("Make Default for \(model.filmName)") { model.makeDefaultForFilm() }
    }
}

/// File › Open Recent: the photo just opened goes first in it.
private struct OpenRecentMenu: View {
    let model: PhotoModel

    var body: some View {
        Menu("Open Recent", systemImage: "clock") {
            ForEach(model.recentPhotos, id: \.self) { url in
                Button(url.lastPathComponent) { model.open(url) }
            }
            Divider()
            Button("Clear Menu") { model.clearRecentPhotos() }
                .disabled(model.recentPhotos.isEmpty)
        }
    }
}

/// File's items for the photo open, greyed out while it opens or saves. In a view of their own, as
/// ``OpenRecentMenu`` and the other menus' items below are: read in ``AppCommands``' body, the
/// three changes of an opening ("Opening…", the photo, its original) evaluated every menu again
/// (#390).
private struct SaveItems: View {
    let model: PhotoModel

    var body: some View {
        Button("Save…", systemImage: "square.and.arrow.down") { model.save() }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!model.canSave)
        Button("Save Back to Original", systemImage: "arrow.uturn.backward.square") { model.saveBack() }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(!model.canSaveBack)
        Button("Export LUT…", systemImage: "cube") { model.exportLUT() }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!model.canExportLUT)
        Button("Cancel", systemImage: "xmark.circle") { model.cancel() }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.canCancel)
    }
}

/// The Image menu: the toolbar's Crop, ⌘K as in Preview, off keeping the crop; and the turns as
/// Preview's, in crop mode of the part marked, otherwise of the photo at once.
private struct ImageItems: View {
    let model: PhotoModel

    var body: some View {
        Toggle("Crop", isOn: Binding { model.isCropping } set: { crops in
            if crops { model.beginCropping() } else { model.endCropping() }
        })
        .keyboardShortcut("k")
        .disabled(!model.canCrop)
        Divider()
        Button("Rotate Left") { model.turn(left: 1) }
            .keyboardShortcut("l")
            .disabled(!model.canTurn)
        Button("Rotate Right") { model.turn(left: -1) }
            .keyboardShortcut("r")
            .disabled(!model.canTurn)
    }
}

/// View › Show Original, as a click on the photo. Photos shows the original while M is held; a menu
/// command switches.
private struct ShowOriginalItem: View {
    let model: PhotoModel

    var body: some View {
        Toggle("Show Original", isOn: Binding { model.showsOriginal } set: { model.showsOriginal = $0 })
            .keyboardShortcut("m", modifiers: [])
            .disabled(model.original == nil || model.isCropping)
    }
}

/// View › Previous Photo and Next Photo, through the photos opened together, as ← and → on the
/// canvas. With ⌘: unmodified, the arrows would be taken from the sliders and the fields.
private struct StepItems: View {
    let model: PhotoModel

    var body: some View {
        Button("Previous Photo") { model.step(by: -1) }
            .keyboardShortcut("[")
            .disabled(!model.canStep(by: -1))
        Button("Next Photo") { model.step(by: 1) }
            .keyboardShortcut("]")
            .disabled(!model.canStep(by: 1))
    }
}

/// View › Sort By: the order of the photos opened together, under Finder's names for its own:
/// which of them a folder has there, an app isn't told.
private struct SortByPicker: View {
    let model: PhotoModel

    var body: some View {
        Picker("Sort By", selection: Binding { model.photoOrder } set: { model.sortPhotos(by: $0) }) {
            ForEach(PhotoOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .disabled(!model.canSortPhotos)
    }
}

/// The View menu's commands for what the toolbar and the canvas do: Print or Film, the settings'
/// tabs, zooming and the original. (Hiding the settings is ``InspectorCommands``'.) Nothing here
/// reads what changes as a photo opens, as in ``AppCommands``: the original and the photos to step
/// through are read in views of their own (``ShowOriginalItem``, ``StepItems``) (#390).
struct ViewCommands: Commands {
    let model: PhotoModel
    @FocusedValue(\.settingsCategory) private var category
    @FocusedValue(\.showsSettings) private var showsSettings
    @FocusedValue(\.canvasZoom) private var canvasZoom
    @FocusedValue(\.showsThumbnails) private var showsThumbnails

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            // Choosing the one showing changes nothing.
            Toggle("Print", isOn: Binding { !model.showsFilm } set: { _ in
                if model.showsFilm { model.controls.scanFilm = false }
            })
                .keyboardShortcut("1")
                .disabled(model.isSlideFilm || model.showsOriginal || model.isCropping)
            Toggle("Film", isOn: Binding { model.showsFilm } set: { _ in
                if !model.showsFilm { model.controls.scanFilm = true }
            })
                .keyboardShortcut("2")
                .disabled(model.showsOriginal || model.isCropping)
            Divider()
            ForEach(Array(SettingsCategory.allCases.enumerated()), id: \.element) { index, tab in
                // Choosing a tab shows the settings, if they're hidden.
                Toggle("\(tab.rawValue) Settings", isOn: Binding { showsSettings?.wrappedValue == true && category?.wrappedValue == tab } set: { _ in
                    category?.wrappedValue = tab
                    showsSettings?.wrappedValue = true
                })
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                .disabled(category == nil)
            }
            Divider()
            Button("Zoom In") { canvasZoom?.zoomIn?() }
                .keyboardShortcut("+")
                .disabled(canvasZoom?.zoomIn == nil)
            Button("Zoom Out") { canvasZoom?.zoomOut?() }
                .keyboardShortcut("-")
                .disabled(canvasZoom?.zoomOut == nil)
            Button("Zoom to Fit") { canvasZoom?.fit?() }
                .keyboardShortcut("0")
                .disabled(canvasZoom?.fit == nil)
            Divider()
            ShowOriginalItem(model: model)
            Divider()
            StepItems(model: model)
            // The toolbar's strip of them, while there are photos for it: the one way to hide it.
            Toggle("Show Thumbnails", isOn: Binding { showsThumbnails?.wrappedValue == true } set: {
                showsThumbnails?.wrappedValue = $0
            })
                .disabled(showsThumbnails == nil)
            SortByPicker(model: model)
            Divider()
        }
    }
}

/// Owns the model, so the app can ask before quitting during a save, and keep the settings for the
/// next launch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Launched by the UI tests (`-UITesting YES`), the app starts from the film's defaults, in
    /// settings of its own emptied at each launch, with its windows at their default size, and
    /// leaves its photos out of Open Recent and their edits unkept, unless the test names a file for
    /// them (`-UITestEdits <name>`, in its temporary folder), and its log's times are all
    /// midnight (``PhotoModel/LogEntry/time``): a test build from Xcode shares
    /// the installed app's container (`tools/test.sh`'s has a bundle id of its own), and a run
    /// leaves its settings as they were (#337).
    static let isUITesting = UserDefaults.standard.bool(forKey: "UITesting")

    let model: PhotoModel = {
        guard AppDelegate.isUITesting else { return PhotoModel(editsFile: PhotoModel.editsFile) }
        // Nil only for the app's own domain or the global one.
        let defaults = UserDefaults(suiteName: "UITesting")!
        defaults.removePersistentDomain(forName: "UITesting")
        let edits = UserDefaults.standard.string(forKey: "UITestEdits").map { URL.temporaryDirectory.appending(path: $0) }
        return PhotoModel(defaults: defaults, addsToRecentPhotos: false, editsFile: edits)
    }()

    /// The UI tests' audit checks the app in each appearance, whatever the Mac's
    /// (`-UITestAppearance light` or `dark`): passed as `-AppleInterfaceStyle`, it has no effect.
    func applicationWillFinishLaunching(_ notification: Notification) {
        switch UserDefaults.standard.string(forKey: "UITestAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        model.makeHomeFolder()
        // In place of AppKit's handler, which hands the photos to SwiftUI: before passing them on
        // to `application(_:open:)`, SwiftUI closed the main window and opened it again for each
        // of them, about 0.1 s apiece on the main thread, half a minute for 300 (#429).
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openDocuments(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass),
                                                     andEventID: AEEventID(kAEOpenDocuments))
    }

    /// Photos sent by Finder's Open With and the Dock icon (the app's document types), in an Open
    /// Documents event. The main window comes to the front to show them, as it did through SwiftUI,
    /// and opens if it was closed or the photos launched the app.
    @objc private func openDocuments(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        // A list of files, or one file alone.
        guard let files = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?
            .coerce(toDescriptorType: DescType(typeAEList)) else { return }
        let urls = (0..<files.numberOfItems).compactMap { files.atIndex($0 + 1)?.fileURLValue }
        model.receive(urls)
        // SwiftUI keeps the window when it's closed, named by the scene's id.
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        // None when the photos launched the app: SwiftUI opens its window at launch only for an
        // Open Application event, which a launch by photos doesn't send. It opens it when asked to
        // reopen, as by a click on the Dock icon: once the launch is done, the app asks itself.
        // Tried first: `.defaultLaunchBehavior(.presented)` on the scene, and calling
        // `applicationShouldHandleReopen` on SwiftUI's delegate, opened nothing (macOS 27.2).
        let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                            eventID: AEEventID(kAEReopenApplication),
                                            targetDescriptor: .currentProcess(),
                                            returnID: AEReturnID(kAutoGenerateReturnID),
                                            transactionID: AETransactionID(kAnyTransactionID))
        DispatchQueue.main.async {
            do {
                _ = try reopen.sendEvent(options: .noReply, timeout: TimeInterval(kAEDefaultTimeout))
            } catch {
                Logger(subsystem: "nainajnahO.SpektraMac", category: "app")
                    .error("Couldn't open the window for the photos: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let phase = model.savePhase else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit while saving?"
        alert.informativeText = "\(phase) If you quit now, the photo isn't saved."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.storeSettings()
        model.keepEdit()
    }
}
