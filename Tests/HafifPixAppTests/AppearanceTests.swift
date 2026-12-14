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

    @Test func comparisonDividerTracksTheVisibleImage() {
        let portrait = ComparisonViewport(image: CGSize(width: 200, height: 380), offset: .zero)
        #expect(portrait.divider(at: 0.25) == 280)
        #expect(portrait.fraction(at: 280) == 0.25)
        #expect(portrait.maskWidth(at: 0.25) == 50)

        let zoomed = ComparisonViewport(image: CGSize(width: 2640, height: 1520),
                                        offset: CGPoint(x: 1500, y: 900))
        #expect(zoomed.divider(at: 0.5) == 330)
        #expect(zoomed.maskWidth(at: 0.5) == 1830)
        #expect(zoomed.fraction(at: 495) == 0.75)
        #expect(zoomed.maskWidth(at: 0) == 0)
        #expect(zoomed.maskWidth(at: 1) == 2640)
    }

    @Test func emptyResultsFitLongSearchAndFailureFilter() {
        _ = NSApplication.shared
        for (query, failures) in [("", true), ("lake", false), (String(repeating: "wide-name-", count: 50), true)] {
            let model = AppModel(settings: OptimizationSettings())
            model.searchText = query
            model.failuresOnly = failures
            let host = NSHostingController(rootView: EmptyResultsView().environment(model))
            let size = host.sizeThatFits(in: CGSize(width: 640, height: 300))
            #expect(size.width <= 468)
            #expect(size.height > 0 && size.height <= 200)
        }
    }

    @Test func resultsTableFitsMinimumWidth() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 640, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let files = FileTableView(selection: .constant([]), quickLookURL: .constant(nil))
            .environment(AppModel(settings: OptimizationSettings()))
        let host = NSHostingView(rootView: files)
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        func findTable(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = findTable(in: child) { return table }
            }
            return nil
        }

        let table = try #require(findTable(in: host))
        #expect(table.numberOfColumns == 5)
        #expect(table.rect(ofColumn: 4).maxX <= frame.width)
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
