import Foundation
import Observation
import Sparkle

/// Wraps Sparkle's standard updater (Technical Plan §12). The updater only
/// starts when Info.plist carries a real `SUPublicEDKey`, so local builds
/// without release keys never show Sparkle errors.
@MainActor
@Observable
final class Updater: UpdateChecking {
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    let isConfigured: Bool

    var automaticallyChecksForUpdates: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates }
    }

    init(bundle: Bundle = .main) {
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        isConfigured = !key.trimmingCharacters(in: .whitespaces).isEmpty
        controller = SPUStandardUpdaterController(startingUpdater: isConfigured,
                                                  updaterDelegate: nil,
                                                  userDriverDelegate: nil)
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
    }

    var canCheckForUpdates: Bool { isConfigured }

    func checkForUpdates() {
        guard isConfigured else { return }
        controller.checkForUpdates(nil)
    }
}
