import SwiftUI
import ImageIO
import HafifPixCore

struct Comparison: Identifiable {
    let id = UUID()
    let before: URL
    let after: URL
    var draft: PreparedCopy?
}

struct ComparisonViewport {
    static let size = CGSize(width: 660, height: 380)
    let image: CGSize
    let offset: CGPoint

    var visibleWidth: CGFloat { min(image.width, Self.size.width) }
    var visibleHeight: CGFloat { min(image.height, Self.size.height) }
    var inset: CGFloat { (Self.size.width - visibleWidth) / 2 }

    func divider(at fraction: CGFloat) -> CGFloat { inset + visibleWidth * fraction }

    func fraction(at x: CGFloat) -> CGFloat {
        min(1, max(0, (x - inset) / visibleWidth))
    }

    func maskWidth(at fraction: CGFloat) -> CGFloat {
        if fraction <= 0 { return 0 }
        if fraction >= 1 { return image.width }
        return min(image.width, max(0, offset.x + visibleWidth * fraction))
    }
}

struct ComparisonView: View {
    let item: Comparison
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var scale = 1.0
    @State private var revision: PreparedCopy?
    @State private var rendering: Task<Void, Never>?
    @State private var profileName: String?
    private var draft: PreparedCopy? { revision ?? item.draft }
    private var output: URL { draft?.output ?? item.after }
    private var working: Bool { saving || rendering != nil }
    @State private var split = 0.5
    @State private var scroll = ScrollPosition()
    @State private var offset = CGPoint.zero
    @State private var panStart: CGPoint?
    @State private var movingSplit = false
    @State private var before: CGImage?
    @State private var after: CGImage?
    @State private var details: [String] = []
    @State private var failed = false
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(L("Original"))
                Spacer()
                if let draft {
                    Menu(profileName ?? draft.settings.activeProfile?.title ?? L("Custom")) {
                        ForEach(OptimizationSettings.Profile.allCases, id: \.self) { profile in
                            Button(profile.title) {
                                var settings = draft.settings
                                settings.apply(profile)
                                refresh(settings, name: profile.title)
                            }
                        }
                        ForEach(model.profiles) { profile in
                            Button(profile.name) {
                                if let settings = profile.applying(to: draft.settings) {
                                    refresh(settings, name: profile.name)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 145, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(working)
                    if rendering != nil { ProgressView().controlSize(.small) }
                }
                if let draft, draft.originalBytes > 0 {
                    let delta = Double(draft.outputBytes - draft.originalBytes) / Double(draft.originalBytes)
                    Text(delta, format: .percent.precision(.fractionLength(1)).sign(strategy: .always()))
                        .font(.callout.monospacedDigit())
                        .modifier(ResultTint(color: delta > 0 ? .orange : delta < 0 ? .green : .secondary))
                        .fixedSize()
                }
                Text(output.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    .help(output.lastPathComponent)
            }
            if let before, let after {
                HStack {
                    ForEach(details.indices, id: \.self) { i in
                        if i > 0 { Spacer() }
                        Text(details[i]).lineLimit(1).help(details[i])
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                let size = ComparisonViewport.size
                let fit = min(size.width / CGFloat(before.width), size.height / CGFloat(before.height))
                let width = CGFloat(before.width) * fit * scale
                let height = CGFloat(before.height) * fit * scale
                let viewport = ComparisonViewport(image: CGSize(width: width, height: height), offset: offset)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .leading) {
                        Image(decorative: after, scale: 1).resizable()
                        Image(decorative: before, scale: 1).resizable()
                            .mask(alignment: .leading) { Rectangle().frame(width: viewport.maskWidth(at: split)) }
                    }
                    .frame(width: width, height: height)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("viewport"))
                        .onChanged { drag in
                            let divider = viewport.divider(at: split)
                            if scale > 1 && !movingSplit && (panStart != nil || abs(drag.startLocation.x - divider) > 18) {
                                let start = panStart ?? offset
                                panStart = start
                                scroll.scrollTo(x: max(0, min(width - size.width, start.x - drag.translation.width)),
                                                y: max(0, min(height - size.height, start.y - drag.translation.height)))
                            } else {
                                movingSplit = true
                                split = viewport.fraction(at: drag.location.x)
                            }
                        }
                        .onEnded { _ in panStart = nil; movingSplit = false })
                    .help(L("Drag to compare"))
                    .frame(minWidth: size.width, minHeight: size.height)
                }
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .leading) {
                    if split > 0 && split < 1 {
                        Rectangle().fill(.white).frame(width: 2, height: viewport.visibleHeight).shadow(radius: 1)
                            .overlay {
                                Image(systemName: "arrow.left.and.right")
                                    .padding(6).background(.regularMaterial, in: Circle()).fixedSize()
                            }
                            .offset(x: viewport.divider(at: split) - 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .clipped()
                .coordinateSpace(name: "viewport")
                .scrollPosition($scroll)
                .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, value in offset = value }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button(L("Show original")) { split = 1 }
                    Slider(value: $split, in: 0...1) { Text(L("Compare")) }.labelsHidden()
                    Button(L("Show result")) { split = 0 }
                    Divider().frame(height: 20)
                    Button(L("Fit")) { scale = 1; split = 0.5 }
                    Slider(value: $scale, in: 1...4) { Text(L("Zoom")) }.frame(width: 160)
                }
            } else {
                Group {
                    if failed {
                        Label(L("Cannot read the original file"), systemImage: "exclamationmark.triangle")
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: ComparisonViewport.size.width, height: ComparisonViewport.size.height + 61)
            }
            if let errorText {
                Text(errorText).foregroundStyle(.red).lineLimit(3).help(errorText)
            }
            if let draft {
                HStack {
                    Text(draft.original.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .help(draft.original.lastPathComponent)
                    Spacer()
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(L("Save a copy")) {
                        saving = true
                        Task {
                            do {
                                let saved = try await draft.save()
                                NSWorkspace.shared.activateFileViewerSelecting([saved])
                                dismiss()
                            } catch {
                                errorText = error.localizedDescription
                                saving = false
                            }
                        }
                    }.keyboardShortcut(.defaultAction).disabled(after == nil || rendering != nil)
                }
                .disabled(saving)
                .interactiveDismissDisabled(saving)
            } else {
                Button(L("OK")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: ComparisonViewport.size.width)
        .padding(20)
        .neutralInitialFocus()
        .onDisappear { rendering?.cancel() }
        .task(id: output) {
            let reuseOriginal = before != nil
            let urls = reuseOriginal ? [output] : [item.before, output]
            let images = await Task.detached {
                urls.compactMap { url -> (CGImage, String)? in
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? Int,
                          let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
                    let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                    var parts = [rotated ? "\(height)×\(width)" : "\(width)×\(height)", Formatting.bytes(url.fileSize)]
                    if properties[kCGImagePropertyExifDictionary] != nil { parts.append("EXIF") }
                    if properties[kCGImagePropertyGPSDictionary] != nil { parts.append("GPS") }
                    if let profile = properties[kCGImagePropertyProfileName] as? String { parts.append(profile) }
                    guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceThumbnailMaxPixelSize: 2640,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true
                    ] as CFDictionary) else { return nil }
                    return (preview, parts.joined(separator: " · "))
                }
            }.value
            guard !Task.isCancelled else { return }
            if reuseOriginal, let image = images.first {
                after = image.0
                details[1] = image.1
            } else if images.count == 2 {
                details = images.map { $0.1 }
                before = images[0].0
                after = images[1].0
            } else { failed = true }
        }
    }

    private func refresh(_ settings: OptimizationSettings, name: String) {
        guard let initial = item.draft, !working else { return }
        errorText = nil
        rendering = Task {
            defer { rendering = nil }
            do {
                let next = try await initial.preview(using: settings)
                try Task.checkCancellation()
                after = nil
                failed = false
                revision = next
                profileName = name
            } catch {
                if !Task.isCancelled { errorText = error.localizedDescription }
            }
        }
    }
}
