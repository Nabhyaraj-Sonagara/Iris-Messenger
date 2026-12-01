import SwiftUI
import AppKit

/// Shown instead of crashing when the store or identity can't load.
struct RecoveryView: View {
    let app: AppModel
    let kind: AppModel.RecoveryKind

    @State private var confirmingNewIdentity = false
    @State private var working = false

    var body: some View {
        VStack(spacing: 16) {
            IrisMark(size: 56)
            switch kind {
            case .store(let error):
                Text("Iris can't open its message store").serif(.titleSerif)
                Text(error.localizedDescription)
                    .font(.irisCallout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                    Button("Reveal Data Folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([app.paths.base])
                    }
                    Button("Start Fresh (keeps a backup copy)") {
                        run { await app.startFresh() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            case .identity(let error):
                Text("Iris can't read its identity key").serif(.titleSerif)
                Text(error.localizedDescription)
                    .font(.irisCallout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    Button("Retry") { run { await app.retry() } }
                        .keyboardShortcut(.defaultAction)
                    Button("Create a New Identity…") { confirmingNewIdentity = true }
                }
            }
        }
        .disabled(working)
        .padding(Space.s8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
        .confirmationDialog("Create a new identity?", isPresented: $confirmingNewIdentity) {
            Button("Create New Identity", role: .destructive) { run { await app.createNewIdentity() } }
        } message: {
            Text("Your contacts will see a key-change warning for this Mac and must verify you again.")
        }
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        working = true
        Task {
            await action()
            working = false
        }
    }
}
