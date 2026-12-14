import SwiftUI
import QuickLook
import HafifPixCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<UUID>()
    @State private var isDropTargeted = false
    @FocusState private var searchFocused: Bool
    @State private var quickLookURL: URL?

    var body: some View {
        @Bindable var model = model
        ZStack {
            if model.entries.isEmpty {
                DropZoneView(isTargeted: isDropTargeted) {
                    openPanel()
                }
            } else {
                FileTableView(selection: $selection, quickLookURL: $quickLookURL)
                    .searchable(text: $model.searchText, placement: .toolbar, prompt: Text(L("Find files")))
                    .searchFocused($searchFocused)
                    .focusedSceneValue(\.findFiles) { searchFocused = true }
            }

            if isDropTargeted && !model.entries.isEmpty {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(6)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: model.searchText) { selection.removeAll() }
        .onChange(of: model.failuresOnly) { selection.removeAll() }
        .onChange(of: model.failuresOnly) { selection.removeAll() }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls: urls)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBarView(selection: selection)
        }
        .quickLookPreview($quickLookURL)
        .sheet(item: $model.comparison) { ComparisonView(item: $0) }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                ProfileMenu().layoutPriority(1)
                summary
                Spacer(minLength: 0)
                if model.settings.makesCopy {
                    Menu {
                        Button(L("Choose Folder…")) { model.chooseFolder(watch: false) }
                        if let destination = model.settings.outputDirectory {
                            Button(L("Show in Finder")) { NSWorkspace.shared.open(destination) }
                            Button(L("Next to original")) { model.settings.outputDirectory = nil }
                            Toggle(L("Keep folder structure"), isOn: $model.settings.keepFolders)
                        }
                        Divider()
                        Toggle(L("Save only smaller copies"), isOn: $model.settings.onlySmaller)
                    } label: {
                        Label(model.settings.outputDirectory?.lastPathComponent ?? L("Output"),
                              systemImage: model.settings.onlySmaller ? "folder.badge.minus" : "folder")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: 125, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                    .help(model.settings.outputDirectory?.path ?? L("Next to original"))
                }
                if let folder = model.watchedFolder {
                    Button { model.watcher = nil; model.watchedFolder = nil } label: {
                        Label(folder.lastPathComponent, systemImage: "eye").labelStyle(.iconOnly)
                    }.help(L("Stop Watching") + " · " + folder.path)
                }
                if model.settings.convertTarget == .none {
                    Picker(L("Originals"), selection: $model.settings.writeCopy) {
                        Text(L("Save a copy")).tag(true)
                        Text(L("Overwrite")).tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(model.settings.outputDirectory != nil)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .modifier(ControlBarStyle())
        }
        .frame(minWidth: 640, minHeight: 400)
        .alert(L("Details"), isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button(L("OK"), role: .cancel) {}
        } message: { Text(model.message ?? "") }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    openPanel()
                } label: {
                    Label(L("Add Images"), systemImage: "plus")
                }
                .help(L("Add images or folders (⌘O)"))

                if !model.entries.isEmpty {
                    Button {
                        model.again()
                    } label: {
                        Label(L("Again"), systemImage: "arrow.clockwise")
                    }
                    .disabled(model.visibleCount == 0 || model.isBusy)
                    .help(L("Re-run optimization with current settings (⌘R)"))

                    Button {
                        selection.removeAll()
                        model.clear()
                    } label: {
                        Label(L("Clear"), systemImage: "xmark.circle")
                    }
                    .disabled(model.entries.count == model.totals.active)
                    .help(L("Clear the list (⌘K)"))

                    if model.failuresOnly || model.totals.failed + model.totals.warnings > 0 {
                        Button { model.failuresOnly.toggle() } label: {
                            Label(model.failuresOnly ? L("Show all files") : L("Show only failures"),
                                  systemImage: model.failuresOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        }
                        .help(model.failuresOnly ? L("Show all files") : L("Show only failures"))
                    }
                }
            }
            if #available(macOS 26, *) {
                ToolbarSpacer(.fixed)
            }
            ToolbarItem {
                SettingsLink {
                    Label(L("Settings"), systemImage: "gearshape")
                }
                .help(L("Open settings (⌘,)"))
            }
        }
        .neutralInitialFocus()
        .navigationTitle("HafifPix")
    }

    private var summary: some View {
        let settings = model.settings
        let converting = settings.convertTarget != .none
        let removing = converting && settings.convertRemovesOriginal
        let unprotected = !settings.makesCopy && settings.backupMode == .none
        let risky = removing || unprotected
        let compact = removing ? OptimizationSettings.BackupMode.trash.displayName
            : unprotected ? L("No backup")
            : converting ? settings.convertTarget.displayName
            : settings.compressionTitle
        return HStack(spacing: 4) {
            if risky { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            ViewThatFits(in: .horizontal) {
                Text(settings.summary(includeOutput: !settings.makesCopy || converting)).fixedSize()
                Text(compact).fixedSize()
                if !converting && !unprotected && !settings.lossyEnabled {
                    Text(L("Lossless"))
                }
            }
        }
        .font(.callout)
        .lineLimit(1)
        .help(settings.summaryLine)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settings.summaryLine)
        .foregroundStyle(risky ? Color.primary : .secondary)
    }

    private func openPanel() {
        model.openFromMenu()
    }
}

extension View {
    func neutralInitialFocus() -> some View {
        self.background {
            InitialWindowFocus()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Start on the window without adding a stop to the keyboard navigation loop.
private struct InitialWindowFocus: NSViewRepresentable {
    final class Anchor: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}
