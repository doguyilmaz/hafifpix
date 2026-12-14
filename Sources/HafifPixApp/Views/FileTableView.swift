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
                    .frame(maxWidth: .infinity, alignment: .center)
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
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                .help(entry.url.path)
            }
            .width(min: 150, ideal: 223)
            .customizationID("name")

            TableColumn(L("Size"), value: \.originalBytes) { entry in
                if entry.currentBytes != entry.originalBytes {
                    Text("\(Formatting.bytes(entry.originalBytes)) → \(Formatting.bytes(entry.currentBytes))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text(Formatting.bytes(entry.originalBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 100, ideal: 140)
            .customizationID("size")

            TableColumn(L("Savings"), value: \.savingsFraction) { entry in
                if entry.savedBytes > 0 {
                    Text(Formatting.savings(original: entry.originalBytes, new: entry.currentBytes))
                        .monospacedDigit()
                        .fontWeight(.medium)
                        .foregroundStyle(.green)
                } else if entry.currentBytes > entry.originalBytes {
                    Text("+\(Formatting.bytes(entry.currentBytes - entry.originalBytes))")
                        .foregroundStyle(.orange)
                } else {
                    Text("—")
                        .foregroundStyle(.tertiary)
                }
            }
            .width(min: 56, ideal: 70)
            .customizationID("savings")

            TableColumn(L("Details"), value: \.statusText) { entry in
                Text(entry.statusText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(entry.warning == nil ? statusColor(entry.status) : .orange)
                    .help(entry.statusText)
            }
            .width(min: 110, ideal: 165)
            .customizationID("status")
        }
        .overlay {
            if displayed.isEmpty && model.hasFilter {
                ContentUnavailableView(model.searchText.isEmpty ? L("No failed files") : L("No matching files"),
                                       systemImage: model.searchText.isEmpty ? "checkmark.circle" : "magnifyingglass")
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
                .foregroundStyle(.green)
        case .converted:
            Image(systemName: "arrow.right.circle.fill")
                .foregroundStyle(.blue)
        case .alreadyOptimal:
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .reverted:
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(.orange)
        case .skipped, .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
    }
}
