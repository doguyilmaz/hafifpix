import AppKit
import SwiftUI
import Testing
import HafifPixCore
@testable import HafifPixApp

@MainActor
struct AppearanceTests {
    @Test func profileMenuUsesItsLabelWidth() {
        _ = NSApplication.shared
        let model = AppModel(settings: OptimizationSettings())
        let host = NSHostingController(rootView: ProfileMenu().environment(model))
        let compact = host.sizeThatFits(in: CGSize(width: 1, height: 44))
        let wide = host.sizeThatFits(in: CGSize(width: 780, height: 44))
        #expect(compact.width > 1)
        #expect(wide.width == compact.width)
        #expect(wide.width <= 125)
    }

    @Test func compactWindowFitsInAllAppearances() throws {
        _ = NSApplication.shared
        let model = AppModel(settings: OptimizationSettings())
        let frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let cases: [(NSAppearance.Name, ColorScheme)] = [
            (.aqua, .light), (.darkAqua, .dark),
            (.accessibilityHighContrastAqua, .light), (.accessibilityHighContrastDarkAqua, .dark)
        ]
        for (name, scheme) in cases {
            let appearance = try #require(NSAppearance(named: name))
            window.appearance = appearance
            let view = NSHostingView(rootView: ContentView()
                .environment(model)
                .environment(\.colorScheme, scheme)
                .environment(\.appearsActive, true))
            view.frame = frame
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            let initial = try #require(window.initialFirstResponder)
            #expect(initial.acceptsFirstResponder)
            #expect(!initial.canBecomeKeyView)
            #expect(initial.frame.isEmpty)
            #expect(view.fittingSize.width <= frame.width)
            #expect(view.fittingSize.height <= frame.height)
        }
    }
}
