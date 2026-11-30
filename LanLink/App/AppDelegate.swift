import AppKit

/// AppKit hooks. On quit, rooms this Mac created are ended for everyone
/// (`roomEnd`), waiting at most 1 s.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app, app.services?.rooms.rooms.isEmpty == false else { return .terminateNow }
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
