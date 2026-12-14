import SwiftUI
import UniformTypeIdentifiers
import HafifPixCore

extension FocusedValues {
    @Entry var findFiles: (() -> Void)?
}

@main
struct HafifPixApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @FocusedValue(\.findFiles) private var findFiles
    @State private var updater = UpdaterModel()

    init() {
        // Hand the model to the delegate once, from the App initializer,
        // instead of a global static assigned from a view's onAppear (which
        // never fires reliably and cannot be a menu-bar/windowless app).
        appDelegate.model = model
    }

    var body: some Scene {
        Window("HafifPix", id: "main") {
            ContentView()
                .environment(model)
                .environment(updater)
        }
        .defaultSize(width: 780, height: 480)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L("Check for Updates…")) {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(after: .textEditing) {
                Button(L("Find files")) { findFiles?() }
                    .keyboardShortcut("f")
                    .disabled(findFiles == nil)
            }
            CommandGroup(replacing: .newItem) {
                Button(L("Open…")) {
                    model.openFromMenu()
                }
                .keyboardShortcut("o")
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button(L("Optimize Again")) {
                    model.again()
                }
                .keyboardShortcut("r")
                .disabled(model.visibleCount == 0 || model.isBusy)

                Button(L("Review Before Saving…")) {
                    model.openReview()
                }
                .disabled(model.isBusy)
                .keyboardShortcut("o", modifiers: [.command, .shift])
                Button(L("Paste Images")) { model.pasteImages() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button(model.watchedFolder == nil ? L("Watch Folder…") : L("Stop Watching")) {
                    if model.watchedFolder == nil { model.chooseFolder(watch: true) }
                    else { model.watcher = nil; model.watchedFolder = nil }
                }
                Button(L("Export Results…")) { model.exportResults() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.isBusy || model.visibleCount == 0)
                Button(model.paused ? L("Resume Queue") : L("Pause Queue")) { model.togglePause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!model.paused && model.totals.active == 0)
                Button(L("Cancel")) { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isBusy)
                Button(L("Clear List")) {
                    model.clear()
                }
                .keyboardShortcut("k")
                .disabled(model.visibleCount == model.visibleTotals.active)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once from the App initializer. Any file-open events that arrive
    /// before that (unlikely, but possible) are buffered and flushed on
    /// assignment so nothing is dropped.
    var model: AppModel? {
        didSet {
            guard let model, !pendingURLs.isEmpty else { return }
            let urls = pendingURLs
            pendingURLs = []
            model.add(urls: urls)
        }
    }
    private var pendingURLs: [URL] = []

    private func deliver(_ urls: [URL]) {
        if let model {
            model.add(urls: urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    nonisolated func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            NSApp.servicesProvider = self
        }
    }

    nonisolated func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            deliver(urls)
        }
    }

    nonisolated func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        Task {
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Finder Services entry: "Optimize with HafifPix".
    @objc nonisolated func optimizeFiles(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let items = pboard.readObjects(forClasses: [NSURL.self]) as? [URL], !items.isEmpty else {
            return
        }
        MainActor.assumeIsolated {
            NSApp.activate(ignoringOtherApps: true)
            deliver(items)
        }
    }
}

extension NSSavePanel {
    func present(_ completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let parent = NSApp.keyWindow ?? NSApp.mainWindow else {
            begin(completionHandler: completion)
            return
        }
        guard parent.sheetParent == nil, parent.attachedSheet == nil else { return }
        beginSheetModal(for: parent, completionHandler: completion)
    }
}

extension AppModel {
    func openReview() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageFormat.allCases.filter { $0 != .svg }.map(\.utType)
        panel.present { [weak self] response in
            if response == .OK, let url = panel.url { self?.review(url) }
        }
    }


    func openFromMenu() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ImageFormat.allCases.map(\.utType) + [.folder]
        panel.message = L("Choose images or folders to optimize")
        panel.present { [weak self] response in
            guard response == .OK else { return }
            self?.add(urls: panel.urls)
        }
    }
}
