import SwiftUI
import HafifPixCore

struct FileTableView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: Set<UUID>
    @Binding var quickLookURL: URL?

    private var rows: [AppModel.Entry] {
        let rows = model.visibleEntries
        return sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
    }
    // Persists the user's column widths and arrangement across launches.
    @SceneStorage("fileTableColumns") private var columnCustomization: TableColumnCustomization<AppModel.Entry>
    @State private var sortOrder: [KeyPathComparator<AppModel.Entry>] = []

    var body: some View {
        // Ideal widths must sum below the default window width: overflowing
        // triggers a horizontal scrollbar and drops the rounded inset row style.
        let displayed = rows
        Table(displayed, selection: $selection,
              sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumn(L("State"), value: \.statusRank) { entry in
                StatusIndicator(status: entry.warning == nil ? entry.status : .failed(entry.statusText))
                    .accessibilityLabel(entry.statusText)
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .center)
            }
            .width(53)
            .customizationID("state")
            .disabledCustomizationBehavior(.all)

            TableColumn(L("Name"), value: \.name, comparator: .localizedStandard) { entry in
                HStack(spacing: 6) {
                    if model.filenameCounts[entry.name, default: 0] > 1 {
                        Text(entry.url.deletingLastPathComponent().lastPathComponent + "/")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    Text(entry.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(entry.resultURL == entry.url ? entry.format.displayName : entry.resultURL.pathExtension.uppercased())
                        .font(.caption2.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                .help(entry.url.path)
            }
            .width(min: 150, ideal: 164)
            .customizationID("name")

            TableColumn(L("Size"), value: \.originalBytes) { entry in
                if entry.currentBytes != entry.originalBytes {
                    let original = Formatting.bytes(entry.originalBytes)
                    let current = Formatting.bytes(entry.currentBytes)
                    ViewThatFits(in: .horizontal) {
                        if original != current { Text("\(original) → \(current)").fixedSize() }
                        Text(current)
                    }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("\(entry.originalBytes.formatted()) B → \(entry.currentBytes.formatted()) B")
                } else {
                    Text(Formatting.bytes(entry.originalBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 100, ideal: 115)
            .customizationID("size")

            TableColumn(L("Savings"), value: \.savingsFraction) { entry in
                if entry.savedBytes > 0 {
                    Text(entry.savingsFraction, format: .percent.precision(.fractionLength(1)))
                        .monospacedDigit()
                        .fontWeight(.medium)
                        .modifier(ResultTint(color: .green))
                } else if entry.currentBytes > entry.originalBytes {
                    Text("+\(Formatting.bytes(entry.currentBytes - entry.originalBytes))")
                        .modifier(ResultTint(color: .orange))
                } else {
                    Text("—")
                        .foregroundStyle(.tertiary)
                }
            }
            .width(min: 56, ideal: 70)
            .customizationID("savings")

            TableColumn(L("Details"), value: \.statusText) { entry in
                HStack(spacing: 4) {
                    Text(entry.statusText)
                        .lineLimit(1)
                        .truncationMode(entry.hasError ? .tail : .middle)
                        .modifier(ResultTint(color: entry.warning == nil ? statusColor(entry.status) : .orange))
                        .help(entry.statusText)
                    if entry.hasError || entry.canCompare {
                        Spacer(minLength: 0)
                        Button {
                            if entry.hasError { model.message = entry.statusText }
                            else { model.compare(entry) }
                        } label: {
                            Label(entry.hasError ? L("Show Details") : L("Compare"),
                                  systemImage: entry.hasError ? "info.circle" : "rectangle.split.2x1")
                                .labelStyle(.iconOnly)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(entry.hasError ? L("Show Details") : L("Compare"))
                    }
                }
            }
            .width(min: 110, ideal: 120)
            .customizationID("status")
        }
        .tableColumnHeaders(displayed.isEmpty ? .hidden : .visible)
        .alternatingRowBackgrounds(displayed.isEmpty ? .disabled : .enabled)
        .overlay {
            if displayed.isEmpty && model.hasFilter {
                EmptyResultsView()
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            reveal(ids: ids)
        }
        .onKeyPress(.space) {
            if let id = selection.first,
               let entry = model.entry(id) {
                quickLookURL = entry.resultURL
                return .handled
            }
            return .ignored
        }
        .onKeyPress("b") {
            guard selection.count == 1, let id = selection.first, let entry = model.entry(id),
                  entry.canCompare else { return .ignored }
            model.compare(entry)
            return .handled
        }
        .onDeleteCommand {
            model.remove(ids: selection)
            selection.removeAll()
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<UUID>) -> some View {
        let selected = model.selected(ids)
        if !selected.isEmpty {
            rowActions(ids, selected: selected)
        }
    }

    @ViewBuilder
    private func rowActions(_ ids: Set<UUID>, selected: [AppModel.Entry]) -> some View {
        Button(L("Reveal in Finder")) { reveal(ids: ids) }
        Button(L("Preview")) {
            if let id = ids.first, let entry = model.entry(id) {
                quickLookURL = entry.resultURL
            }
        }
        if selected.count == 1, let entry = selected.first {
            if entry.resultURL != entry.url && !entry.sourceRemoved {
                Button(L("Original")) { quickLookURL = entry.url }
            }
            if entry.canCompare {
                Button(L("Compare")) { model.compare(entry) }.keyboardShortcut("b")
            }
            if entry.retryable || entry.warning != nil {
                Button(L("Show Details")) { model.message = entry.statusText }
                Button(L("Copy Details")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.statusText, forType: .string)
                }
            }
        }
        Divider()
        if selected.contains(where: \.busy) {
            Button(L("Cancel")) { model.cancel(ids: ids) }
        }
        Button(L("Optimize Again")) { model.again(ids: ids) }
            .disabled(!selected.contains { !$0.busy && !$0.sourceRemoved })
        Button(L("Remove Background")) {
            model.removeBackground(entryIDs: ids)
        }
        .disabled(!selected.contains { !$0.busy && !$0.sourceRemoved && $0.format != .svg })
        Divider()
        Button(L("Revert to Original")) {
            for id in ids { model.revert(entryID: id) }
        }
        .disabled(!selected.contains { $0.canRevert && !$0.busy })
        Button(L("Remove from List")) {
            model.remove(ids: ids)
            selection.subtract(ids)
        }
        .disabled(selected.contains(where: \.busy))
        Divider()
        Button(L("Copy Files")) {
            let urls = selected.filter(\.hasResult).map { $0.resultURL as NSURL }
            guard !urls.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls)
        }
        .disabled(!selected.contains(where: \.hasResult))
        Button(L("Copy Path")) {
            let paths = selected.map(\.resultURL.path)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
        }
    }

    private func reveal(ids: Set<UUID>) {
        let urls = model.selected(ids).map(\.resultURL)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private func statusColor(_ status: AppModel.Entry.DisplayStatus) -> Color {
        switch status {
        case .failed: .red
        case .optimized: .green
        case .converted: .blue
        case .reverted: .orange
        default: .secondary
        }
    }
}

struct EmptyResultsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let searching = !model.searchText.isEmpty
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 36, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: searching ? "magnifyingglass.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 23, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(2)
                        .background(.background, in: Circle())
                        .offset(x: 8, y: 6)
                }
                .padding(.bottom, 5)
                .accessibilityHidden(true)

            VStack(spacing: 5) {
                Text(searching ? L("No results for “\(model.searchText)”") : L("No failed files"))
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if searching {
                    Text(model.failuresOnly ? L("Only files with errors or warnings are included.")
                         : L("Try part of a filename or a file extension."))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)

            let title = model.failuresOnly
                ? (searching ? L("Search all files") : L("Show all files"))
                : L("Clear search")
            let action = Button(title) {
                if model.failuresOnly { model.failuresOnly = false }
                else { model.searchText = "" }
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
                action.buttonStyle(.glass)
            } else {
                action.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 24)
    }
}

struct ResultTint: ViewModifier {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let color: Color

    func body(content: Content) -> some View {
        let tint = scheme == .light ? color.mix(with: .black, by: 0.36) : color.mix(with: .white, by: 0.18)
        content.foregroundStyle(prominence == .increased || contrast == .increased ? Color.primary : tint)
    }
}

struct StatusIndicator: View {
    let status: AppModel.Entry.DisplayStatus

    var body: some View {
        switch status {
        case .pending:
            Image(systemName: "clock")
                .foregroundStyle(.tertiary)
        case .running:
            ProgressView()
                .controlSize(.small)
        case .optimized:
            Image(systemName: "checkmark.circle.fill")
                .modifier(ResultTint(color: .green))
        case .converted:
            Image(systemName: "arrow.right.circle.fill")
                .modifier(ResultTint(color: .blue))
        case .alreadyOptimal:
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .reverted:
            Image(systemName: "arrow.uturn.backward.circle")
                .modifier(ResultTint(color: .orange))
        case .skipped, .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .modifier(ResultTint(color: .yellow))
        }
    }
}
