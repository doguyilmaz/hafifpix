import SwiftUI
import HafifPixCore

struct StatusBarView: View {
    @Environment(AppModel.self) private var model
    let selection: Set<UUID>
    // Keyed by entry id + byte size so re-optimized files recompute but
    // reselecting a file never flickers.
    @State private var dimensionsCache: [String: String] = [:]

    var body: some View {
        let summary = statusText
        HStack(spacing: 10) {
            if model.scanCount > 0 || model.preview != nil {
                ProgressView().controlSize(.small)
            } else if model.totals.active > 0 {
                ProgressView(value: Double(model.entries.count - model.totals.active),
                             total: Double(max(1, model.entries.count)))
                    .frame(width: 82)
            }

            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(summary)

            if model.isBusy {
                if model.totals.active > 0 || model.paused {
                    Button { model.togglePause() } label: {
                        Label(model.paused ? L("Resume Queue") : L("Pause Queue"),
                              systemImage: model.paused ? "play.fill" : "pause.fill")
                    }
                    .labelStyle(.iconOnly)
                    .help(model.paused ? L("Resume Queue") : L("Pause Queue"))
                }
                Button(L("Cancel")) { model.cancel() }
            } else if model.visibleTotals.failed + model.visibleTotals.cancelled > 0 {
                Button(L("Retry")) { model.again(failedOnly: true) }
            }
            Spacer(minLength: 8)

            selectionDetail

            if !ToolRegistry.missingTools.isEmpty {
                let count = ToolRegistry.missingTools.count
                Label {
                    Text(L("\(count) engines unavailable"))
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                .font(.caption)
                .help(L("Missing: \(ToolRegistry.missingTools.map(\.rawValue).joined(separator: ", "))"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private var selectedEntries: [AppModel.Entry] {
        model.selected(selection)
    }

    @ViewBuilder
    private var selectionDetail: some View {
        let selected = selectedEntries
        if selected.count == 1, let entry = selected.first {
            let cacheKey = "\(entry.jobID.raw)-\(entry.currentBytes)-\(entry.resultURL.lastPathComponent)"
            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.resultURL])
                } label: {
                    Text((entry.resultURL.path as NSString).abbreviatingWithTildeInPath)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .buttonStyle(.plain)
                .help(L("Reveal in Finder"))
                .frame(maxWidth: 380, alignment: .trailing)
                .layoutPriority(-1)

                // Rightmost and never cleared, so it doesn't shift or flicker.
                if let dimensions = dimensionsCache[cacheKey] {
                    Text(dimensions)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .task(id: cacheKey) {
                guard dimensionsCache[cacheKey] == nil else { return }
                let url = entry.resultURL
                let info = await Task.detached { ImageIOCodec.info(of: url) }.value
                if let info {
                    if dimensionsCache.count >= 128 { dimensionsCache.removeAll(keepingCapacity: true) }
                    dimensionsCache[cacheKey] = "\(info.width)×\(info.height)"
                }
            }
        } else if selected.count > 1 {
            let total = selected.reduce(Int64(0)) { $0 + $1.currentBytes }
            Text(L("\(selected.count) files · \(Formatting.bytes(total))"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
    }

    private var statusText: String {
        let totals = model.isBusy ? model.totals : model.visibleTotals
        if model.preview != nil { return L("Preview") }
        if model.scanCount > 0 { return "\(L("Scanning…")) \(model.found) · \(L("Skipped")) \(model.scanSkipped)" }
        if model.paused { return L("Paused") + " · " + String(totals.active) }
        if totals.active > 0 { return L("Optimizing… \(totals.active) files remaining") }
        var pieces: [String] = []
        if model.hasFilter { pieces.append("\(model.visibleCount) / \(model.entries.count)") }
        if totals.failed + totals.warnings > 0 { pieces.append("\(L("Failed")) \(totals.failed + totals.warnings)") }
        if totals.cancelled > 0 { pieces.append("\(L("Cancelled")) \(totals.cancelled)") }
        if totals.copied > 0 { pieces.append("\(L("Copies")) \(totals.copied) (+\(Formatting.bytes(totals.added)))") }
        if totals.saved > 0 { pieces.append(L("Saved \(Formatting.bytes(totals.saved))")) }
        if totals.unchanged > 0 { pieces.append(L("Already optimized (\(totals.unchanged) files)")) }
        let skipped = totals.skipped + (model.hasFilter ? 0 : model.ignored)
        if skipped > 0 { pieces.append("\(L("Skipped")) \(skipped)") }
        if totals.reverted > 0 { pieces.append("\(L("Reverted to original")) \(totals.reverted)") }
        return pieces.isEmpty ? L("Ready") : pieces.joined(separator: " · ")
    }
}
