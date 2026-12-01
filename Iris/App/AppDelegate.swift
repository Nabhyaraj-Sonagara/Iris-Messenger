import AppKit

/// AppKit hooks. On quit, private rooms this Mac created are ended for
/// everyone (`roomEnd`) and a place Room is left properly, so hosting
/// passes on at once; waiting at most 1 s.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app, let services = app.services,
              !services.rooms.rooms.isEmpty || services.places.isInside else { return .terminateNow }
        Task { @MainActor in
            // Whichever finishes first: the roomEnd sends, or 1 s.
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await app.prepareToQuit() }
                group.addTask { try? await Task.sleep(for: .seconds(1)) }
                await group.next()
                group.cancelAll()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
