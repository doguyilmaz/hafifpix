import SwiftUI

struct ControlBarStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        } else {
            content
                .background(Color(nsColor: .windowBackgroundColor))
                .overlay(alignment: .bottom) { Divider() }
        }
    }
}

struct DropZoneView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let isTargeted: Bool
    let onBrowse: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: isTargeted ? "arrow.down.to.line.compact" : "photo.on.rectangle.angled")
                .font(.system(size: 54, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .frame(width: 108, height: 92)
                .background(Color.accentColor.opacity(isTargeted ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 24))
                .overlay {
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(Color.accentColor.opacity(isTargeted ? 1 : 0.45),
                                      style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                }
                .scaleEffect(isTargeted && !reduceMotion ? 1.08 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isTargeted)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(L("Drop images or folders here")).font(.title3.weight(.semibold))
                Text(verbatim: "PNG · JPEG · GIF · SVG · WebP · HEIC · AVIF")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if #available(macOS 26, *), active, !reduceTransparency, contrast == .standard {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 12) {
                        browse.buttonStyle(.glass).fontWeight(.semibold)
                        review.buttonStyle(.glass)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    browse.buttonStyle(.borderedProminent)
                    review.buttonStyle(.bordered)
                }
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var browse: some View {
        Button(action: onBrowse) {
            Label {
                Text(L("Browse…"))
            } icon: {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
            }
        }
    }

    private var review: some View {
        Button { model.openReview() } label: {
            Label(L("Review Before Saving…"), systemImage: "rectangle.split.2x1")
        }
        .disabled(model.isBusy)
    }
}
