import SwiftUI

/// `/verify`: a commit-then-reveal safety code over the live session
/// (Technical Plan §2). Owns no verification state; it renders the
/// router's `verifications` and `codes`.
struct VerifyView: View {
    let peerID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(MessageRouter.self) private var router

    private var session: SessionInfo? { router.session(forPeer: peerID) }
    private var state: VerifyState { router.verifications[peerID] ?? .idle }
    private var code: [String]? { router.codes[peerID] }
    private var contact: Contact? { session.flatMap { router.fetchContact($0.deviceID) } }

    private var name: String {
        contact?.displayName ?? (session?.name.isEmpty == false ? session!.name : "this Mac")
    }

    /// This session's key is the contact's pending key.
    private var isPendingKey: Bool {
        guard let contact, let session else { return false }
        return contact.pendingPublicKey == session.publicKey
    }

    private var isRequest: Bool { contact?.isRequest == true }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
            Text("Verify \(name)").font(.title2.weight(.semibold))

            if !SafetyCode.isAvailable {
                Text("Safety codes unavailable in this build").foregroundStyle(.red)
            } else if session == nil {
                Text("Not connected").foregroundStyle(.secondary)
            } else {
                content
            }

            VStack(alignment: .leading, spacing: 4) {
                idRow("This Mac", viewModel.identity.peerID)
                idRow(name, peerID)
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button("Close") {
                    if state.isFinished { router.cancelVerify(peerID: peerID) }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                actions
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .idle:
            Text("Both Macs must be connected. Start, then compare the four emoji with the other person — in person or on a call.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        case .committed, .awaitingReveal, .nonceSent:
            ProgressView("Exchanging codes…")
        case .done:
            if let code {
                Text(code.joined(separator: "  "))
                    .font(.system(size: 48))
                    .textSelection(.enabled)
                Text("Do both screens show the same four emoji in the same order?")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .failed(.mismatch):
            Label("Codes did not match — do not trust this key", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        case .failed(.timeout):
            Label("The other Mac did not respond", systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(.orange)
        case .failed(.disconnected):
            Label("Not connected", systemImage: "wifi.slash")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .idle, .failed:
            Button(state == .idle ? "Start" : "Try Again") {
                Task { await router.startVerify(peerID: peerID) }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(session == nil || !SafetyCode.isAvailable)
        case .done:
            if let contact, isPendingKey {
                Button("Keep Old Key") {
                    Task { await router.keepOldKey(deviceID: contact.deviceID) }
                    finish()
                }
                Button("Accept New Key") {
                    router.acceptPendingKey(deviceID: contact.deviceID)
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            } else if let contact, isRequest {
                Button("Accept") {
                    viewModel.accept(contact)
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Mark as Verified") {
                    router.markVerified(peerID: peerID)
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            }
        default:
            EmptyView()
        }
    }

    private func finish() {
        router.cancelVerify(peerID: peerID)
        dismiss()
    }

    private func idRow(_ label: String, _ id: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(id).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
        }
    }
}
