import SwiftUI
import HafifPixCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label(L("General"), systemImage: "gearshape") }
            QualitySettingsView()
                .tabItem { Label(L("Quality"), systemImage: "dial.medium") }
            SpeedSettingsView()
                .tabItem { Label(L("Speed"), systemImage: "speedometer") }
            FilesSettingsView()
                .tabItem { Label(L("Files"), systemImage: "doc") }
            ToolsSettingsView()
                .tabItem { Label(L("Engines"), systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 560)
        .frame(height: 540)
    }
}

private struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(UpdaterModel.self) private var updater
    @State private var cliInstalled = CLIInstaller.isInstalled
    @State private var cliError: String?

    // Language codes must match the lproj folders. Names are endonyms on purpose:
    // a reader hunting for their language recognizes it in any UI language.
    private static let languages: [(code: String?, name: String)] = [
        (nil, ""), // placeholder; title resolved at render time (localized)
        ("en", "English"), ("tr", "Türkçe"), ("de", "Deutsch"), ("fr", "Français"),
        ("es", "Español"), ("ja", "日本語"), ("zh-Hans", "简体中文"),
    ]
    // Read the override from the app's own domain only: standard defaults
    // inherit the system-wide AppleLanguages (like "en-TR"), which would show
    // as an empty picker selection instead of "System Default".
    private static func languageOverride() -> String? {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: bundleID),
              let code = (domain["AppleLanguages"] as? [String])?.first else { return nil }
        // The macOS per-app language setting writes region-suffixed codes.
        if code.hasPrefix("zh") { return "zh-Hans" }
        return String(code.prefix(while: { $0 != "-" }))
    }

    private static let checkIntervals: [(seconds: TimeInterval, label: String)] = [
        (3600, L("Hourly")), (2 * 3600, L("Every 2 hours")),
        (6 * 3600, L("Every 6 hours")), (12 * 3600, L("Every 12 hours")),
        (24 * 3600, L("Daily")),
        (3 * 86400, L("Every 3 days")), (7 * 86400, L("Weekly")),
    ]

    private static let launchLanguage: String? = languageOverride()
    @State private var language: String? = languageOverride()

    var body: some View {
        @Bindable var model = model
        @Bindable var updater = updater
        Form {
            Section(L("Language")) {
                HStack {
                    Picker(L("Language"), selection: $language) {
                        ForEach(Self.languages, id: \.code) { option in
                            Text(option.code == nil ? L("System Default") : option.name)
                                .tag(option.code)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: language) { _, newValue in
                        if let newValue {
                            UserDefaults.standard.set([newValue], forKey: "AppleLanguages")
                        } else {
                            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
                        }
                    }
                    Spacer()
                    // Same row, right side; reserved slot so it never reflows.
                    Button(L("Relaunch Now")) { relaunch() }
                        .opacity(language != Self.launchLanguage ? 1 : 0)
                        .disabled(language == Self.launchLanguage)
                }
            }

            Section(L("Command line tool")) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "hafif")
                            .font(.body.monospaced())
                        Text(CLIInstaller.managedByBrew ? L("Managed by Homebrew") : cliInstalled
                             ? L("Installed in /usr/local/bin")
                             : L("Use hafif from Terminal and scripts"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !CLIInstaller.managedByBrew {
                        Button(cliInstalled ? L("Uninstall") : L("Install")) { toggleCLI() }
                    }
                }
            }

            Section(L("Updates")) {
                Picker(L("Check for updates"), selection: Binding(
                    get: { updater.checkInterval }, set: { updater.setCheckInterval($0) }
                )) {
                    Text(L("Manually")).tag(nil as TimeInterval?)
                    ForEach(Self.checkIntervals, id: \.seconds) { option in
                        Text(option.label).tag(Optional(option.seconds))
                    }
                    if let interval = updater.checkInterval,
                       !Self.checkIntervals.contains(where: { $0.seconds == interval }) {
                        Text(L("Custom")).tag(Optional(interval))
                    }
                }
                Toggle(L("Automatically download and install updates"), isOn: $updater.automaticallyDownloadsUpdates)
                    .disabled(updater.checkInterval == nil)
            }
        }
        .formStyle(.grouped)
        .alert(L("Command Line Tool"), isPresented: Binding(
            get: { cliError != nil },
            set: { if !$0 { cliError = nil } }
        )) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text(cliError ?? "")
        }
    }

    private func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", #"sleep 0.4; /usr/bin/open "$1""#, "relaunch", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    private func toggleCLI() {
        do {
            if cliInstalled {
                try CLIInstaller.uninstall()
            } else {
                try CLIInstaller.install()
            }
            cliInstalled = CLIInstaller.isInstalled
        } catch let error as CLIInstaller.CLIError {
            // A cancelled auth dialog has no message; stay silent.
            cliError = error.errorDescription
        } catch {
            cliError = error.localizedDescription
        }
    }
}

private struct QualitySettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(L("Enable lossy minification"), isOn: $model.settings.lossyEnabled)
                Text(L("Makes files much smaller, but may subtly change how images look."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L("Quality targets")) {
                QualitySlider(label: "JPEG", value: $model.settings.jpegQuality, range: 50...99)
                QualitySlider(label: "PNG", value: $model.settings.pngQuality, range: 40...100)
                QualitySlider(label: "GIF", value: $model.settings.gifQuality, range: 40...100)
                QualitySlider(label: "WebP", value: $model.settings.webpQuality, range: 40...100)
            }
            .disabled(!model.settings.lossyEnabled)

            Section(L("Metadata")) {
                Toggle(L("Strip PNG metadata"), isOn: $model.settings.stripPNGMetadata)
                Toggle(L("Strip JPEG metadata"), isOn: $model.settings.stripJPEGMetadata)
                Toggle(L("Strip WebP metadata"), isOn: $model.settings.stripWebPMetadata)
                Text(L("Keep metadata for orientation, copyright and color information."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct QualitySlider: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text(verbatim: label)
                .frame(minWidth: 54, alignment: .leading)
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Int($0.rounded()) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: 1
            )
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: "\(value)%"))
            Text(verbatim: "\(value)%")
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SpeedSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section(L("Optimization level")) {
                Picker(L("Level"), selection: $model.settings.level) {
                    ForEach(OptimizationSettings.Level.allCases, id: \.self) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(levelDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L("Parallelism")) {
                Stepper(value: $model.settings.maxConcurrentJobs, in: 0...OptimizationSettings.jobLimit) {
                    HStack {
                        Text(L("Simultaneous files"))
                        Spacer()
                        Text(model.settings.maxConcurrentJobs == 0
                             ? "\(L("Automatic")) (\(model.settings.effectiveConcurrency))"
                             : "\(model.settings.maxConcurrentJobs)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var levelDescription: String {
        switch model.settings.level {
        case .fast: L("Lower CPU use for large batches.")
        case .normal: L("Balanced effort: the sweet spot for everyday use.")
        case .extra: L("Exhaustive compression trials. Noticeably slower on big images.")
        case .insane: L("Adds Zopfli deflate to PNGs. Can take minutes per image, saves the last few percent.")
        }
    }
}

private struct FilesSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section(L("Writing files")) {
                Toggle(L("Preserve file permissions and attributes"), isOn: $model.settings.preservePermissions)
                Toggle(L("Preserve file creation and modification dates"), isOn: $model.settings.preserveDates)
                HStack {
                    Button(L("Output Folder…")) { model.chooseFolder(watch: false) }
                    if let folder = model.settings.outputDirectory {
                        Text(folder.path).lineLimit(1).truncationMode(.head)
                        Button(L("Reset")) { model.settings.outputDirectory = nil }
                    } else {
                        Text(L("Next to original")).foregroundStyle(.secondary)
                    }
                }
                if model.settings.outputDirectory != nil {
                    Toggle(L("Keep folder structure"), isOn: $model.settings.keepFolders)
                        .help(L("Keep subfolders inside the output folder."))
                }
                if model.settings.makesCopy {
                    Toggle(L("Save only smaller copies"), isOn: $model.settings.onlySmaller)
                    if model.settings.onlySmaller {
                        Stepper(value: $model.settings.minimumSavingsPercent, in: 0...99) {
                            HStack {
                                Text(L("Minimum savings"))
                                Spacer()
                                Text("\(model.settings.minimumSavingsPercent)%").monospacedDigit()
                            }
                        }
                        Text(L("Skip copies that are the same size or larger. Background removal always saves a PNG."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Picker(L("Originals"), selection: $model.settings.backupMode) {
                        ForEach(OptimizationSettings.BackupMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }
                Text(L("Copies use -hafif. Only overwritten files can be reverted during this session."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("Target file size"), isOn: Binding(
                    get: { model.settings.targetKB != nil },
                    set: { model.settings.targetKB = $0 ? 250 : nil }
                ))
                if let kb = model.settings.targetKB {
                    TextField("KB", value: Binding(get: { kb }, set: { model.settings.targetKB = max(1, min(1_000_000, $0)) }), format: .number)
                }
            }
            Section(L("Resize")) {
                Toggle(L("Fit images within a maximum size"), isOn: $model.settings.resizeEnabled)
                if model.settings.resizeEnabled {
                    HStack {
                        Text(L("Longest side"))
                        TextField(
                            L("Pixels"),
                            value: Binding(get: { model.settings.maxDimension }, set: { model.settings.maxDimension = min(100_000, max(16, $0)) }),
                            format: .number
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        Text(verbatim: "px")
                            .foregroundStyle(.secondary)
                    }
                    Text(L("Larger images are downscaled before compression. Animations are resized too (GIF)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker(L("Convert images to"), selection: $model.settings.convertTarget) {
                    ForEach(OptimizationSettings.ConvertTarget.allCases, id: \.self) { target in
                        if target != .avif || ImageIOCodec.supportsAVIFEncoding {
                            Text(target.displayName).tag(target)
                        }
                    }
                }
                if model.settings.convertTarget != .none {
                    if model.settings.convertTarget != .png {
                        QualitySlider(label: L("Quality"), value: $model.settings.convertQuality, range: 40...100)
                            .disabled(!model.settings.lossyEnabled)
                    }
                    if !model.settings.lossyEnabled && [.jpeg, .heic, .avif].contains(model.settings.convertTarget) {
                        Text(L("Enable lossy compression for JPEG, HEIC or AVIF")).foregroundStyle(.orange)
                    }
                    Toggle(L("Move original to Trash when converted file is smaller"), isOn: $model.settings.convertRemovesOriginal)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ToolsSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                ForEach(OptimizationSettings.ToolID.allCases, id: \.self) { tool in
                    let external = ExternalTool(rawValue: tool == .jpegli ? "cjpegli" : tool.rawValue)
                    let missing = external.map { ToolRegistry.url(for: $0) == nil } ?? false
                    let inactive = tool == .zopfli && (model.settings.level != .insane || !model.settings.isEnabled(.oxipng))
                    Toggle(isOn: toolBinding(tool, model: model)) {
                        HStack {
                            Text(tool.displayName)
                            if missing { Text(L("Unavailable")).foregroundStyle(.orange) }
                            else if inactive { Text(L("Inactive")).foregroundStyle(.secondary) }
                            else if let external, let version = ToolRegistry.versions[external.rawValue] {
                                Text(version).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.disabled(missing || inactive)
                }
            } header: {
                Text(L("Engines"))
            } footer: {
                Text(L("Only smaller verified results can replace originals."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func toolBinding(_ tool: OptimizationSettings.ToolID, model: AppModel) -> Binding<Bool> {
        Binding(
            get: { model.settings.isEnabled(tool) && (tool != .jpegli || ToolRegistry.url(for: .cjpegli) != nil) },
            set: { enabled in
                if enabled {
                    model.settings.disabledTools.remove(tool)
                } else {
                    model.settings.disabledTools.insert(tool)
                }
            }
        )
    }
}
