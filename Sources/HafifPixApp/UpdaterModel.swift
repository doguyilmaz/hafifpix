import SwiftUI
import Combine
import Sparkle

/// Sparkle 2 wrapper. The updater starts with the app and honors the
/// auto-check / auto-download preferences (persisted by Sparkle itself).
@MainActor
@Observable
final class UpdaterModel {
    private let controller: SPUStandardUpdaterController
    private var cancellables = Set<AnyCancellable>()

    private(set) var canCheckForUpdates = false

    private(set) var checkInterval: TimeInterval?

    func setCheckInterval(_ interval: TimeInterval?) {
        let updater = controller.updater
        guard let interval else {
            updater.automaticallyChecksForUpdates = false
            return
        }
        updater.updateCheckInterval = interval
        if !updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = true }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(controller.updater.publisher(for: \.updateCheckInterval))
            .sink { [weak self] enabled, interval in
                self?.checkInterval = enabled ? interval : nil
            }
            .store(in: &cancellables)
        controller.updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] value in
                self?.canCheckForUpdates = value
            }
            .store(in: &cancellables)
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
