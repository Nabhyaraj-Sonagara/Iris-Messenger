import AppKit

/// AppKit hooks. Holds the app model so later phases can act on quit
/// (rooms end when their creator quits).
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?
}
