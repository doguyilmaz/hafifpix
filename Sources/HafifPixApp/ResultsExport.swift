import AppKit
import UniformTypeIdentifiers

enum ResultsExport {
    private static func quoted(_ value: String) -> String {
        let safe = value.trimmingCharacters(in: .whitespacesAndNewlines).first.map { "=+-@".contains($0) } == true
            ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func csv(_ entries: [AppModel.Entry]) -> Data {
        var report = Data("input,output,status,input_bytes,output_bytes,details\r\n".utf8)
        for entry in entries {
            let status: String
            switch entry.status {
            case .pending, .running: continue
            case .cancelled: status = "cancelled"
            case .converted: status = entry.warning == nil ? "copied" : "warning"
            case .optimized: status = "optimized"
            case .reverted: status = "reverted"
            case .alreadyOptimal: status = "unchanged"
            case .failed: status = "failed"
            case .skipped: status = "skipped"
            }
            let hasOutput = entry.hasResult
            let output = hasOutput ? quoted(entry.resultURL.path) : ""
            let bytes = hasOutput ? String(entry.currentBytes) : ""
            let fields = [quoted(entry.url.path), output, status, String(entry.originalBytes), bytes, quoted(entry.statusText)]
            report.append(contentsOf: (fields.joined(separator: ",") + "\r\n").utf8)
        }
        return report
    }
}

extension AppModel {
    func exportResults() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "HafifPix.csv"
        let rows = visibleEntries
        panel.present { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await Task.detached(priority: .utility) {
                        try ResultsExport.csv(rows).write(to: url, options: .atomic)
                    }.value
                } catch { self?.message = error.localizedDescription }
            }
        }
    }
}
