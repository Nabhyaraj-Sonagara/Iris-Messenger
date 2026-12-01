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
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    AvatarView(kind: .person(name: name), key: contact?.deviceID ?? peerID, size: 64)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white, .tint)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(2))
                        .offset(x: 6, y: 4)
                }
                Text("Verify \(name)").font(.title2.weight(.semibold))
            }

            Group {
                if !SafetyCode.isAvailable {
                    Text("Safety codes aren't available in this build.").foregroundStyle(.red)
                } else if session == nil {
                    Label("Both Macs must be online to verify.", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                } else {
                    content
                }
            }
            .frame(minHeight: 110)

            DisclosureGroup("Device IDs") {
                VStack(alignment: .leading, spacing: 6) {
                    idRow("This Mac", viewModel.identity.peerID)
                    idRow(name, peerID)
                }
                .padding(.top, 6)
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Spacer()
                Button("Close") {
                    if state.isFinished { router.cancelVerify(peerID: peerID) }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                actions
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 460)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .idle:
            Text("You'll each see four emoji. Compare them in person or on a call. If they match, nobody is in between.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        case .committed, .awaitingReveal, .nonceSent:
            ProgressView("Exchanging codes…")
        case .done:
            if let code {
                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        ForEach(Array(code.enumerated()), id: \.offset) { _, emoji in
                            Text(emoji)
                                .font(.system(size: 44))
                                .frame(width: 76, height: 76)
                                .background(.quaternary.opacity(0.7),
                                            in: RoundedRectangle(cornerRadius: Metrics.cardRadius + 4, style: .continuous))
                        }
                    }
                    .textSelection(.enabled)
                    Text("Do both screens show the same four emoji, in the same order?")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        case .failed(.mismatch):
            Label("The codes didn't match. Don't trust this key.", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        case .failed(.timeout):
            Label("The other Mac didn't respond.", systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(.orange)
        case .failed(.disconnected):
            Label("Not connected.", systemImage: "wifi.slash")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .idle, .failed:
            Button(state == .idle ? "Show Codes" : "Try Again") {
                Task { await router.startVerify(peerID: peerID) }
            }
            .buttonStyle(.borderedProminent)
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
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else if let contact, isRequest {
                Button("They Match — Accept") {
                    viewModel.accept(contact)
                    finish()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button("They Match") {
                    router.markVerified(peerID: peerID)
                    finish()
                }
                .buttonStyle(.borderedProminent)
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
            Text(label).font(.caption)
            Spacer()
            Text(id).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}
