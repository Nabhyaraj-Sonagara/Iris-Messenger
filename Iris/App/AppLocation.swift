import AppKit

/// Where this copy of Iris is running from. Iris runs from any folder
/// (Applications, Downloads, the desktop). One case needs a word of
/// explanation: an app opened straight from a browser download is run by
/// macOS from a hidden, read-only copy ("App Translocation") until it's
/// moved with Finder. Messaging works there, but Open at Login would point
/// at a copy that disappears.
enum AppLocation {
    static var bundleURL: URL { Bundle.main.bundleURL }

    /// macOS is running a temporary copy of a downloaded app.
    static var isTranslocated: Bool {
        bundleURL.path.contains("/AppTranslocation/")
    }

    /// "Applications", "Downloads", … for Settings.
    static var folderName: String {
        if isTranslocated { return "a temporary copy" }
        let folder = bundleURL.deletingLastPathComponent()
        return FileManager.default.displayName(atPath: folder.path)
    }

    static func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }
}
