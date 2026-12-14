import AppKit
import SwiftUI
import Testing
import HafifPixCore
@testable import HafifPixApp

@MainActor
struct AppearanceTests {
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
            #expect(view.fittingSize.width <= frame.width)
            #expect(view.fittingSize.height <= frame.height)
        }
    }
}
