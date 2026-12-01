import SwiftUI

/// `/verify`: a commit-then-reveal safety code over the live session
/// (Technical Plan §2). Owns no verification state; it renders the
/// router's `verifications` and `codes`.
struct VerifyView: View {
    let peerID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(IrisViewModel.self) private var viewModel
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
            VStack(spacing: Space.s1) {
                Image(systemName: isPendingKey ? "exclamationmark.shield.fill" : "lock.shield")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(isPendingKey ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.tint))
                    .padding(.bottom, Space.s1)
                Text("Encryption with \(name)").serif(.titleSerif)
                Text(String(peerID.prefix(8)))
                    .font(.irisMonoCaption)
                    .foregroundStyle(.secondary)
            }

            Group {
                if !SafetyCode.isAvailable {
                    Text("Safety codes aren't available in this build.").foregroundStyle(Palette.danger)
                } else if session == nil {
                    Text("Both Macs must be online to compare codes.")
                        .font(.irisCallout)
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
            .font(.irisCallout)
            .foregroundStyle(.secondary)

            HStack(spacing: Space.s2) {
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
        .padding(Space.s6)
        .frame(width: 460)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .idle:
            Text(isPendingKey
                 ? "\(name) has a new security key. Compare four emoji in person or on a call before you accept it."
                 : "Messages with \(name) are end-to-end encrypted. To be sure nobody is in between, compare four emoji in person or on a call.")
                .font(.irisCallout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        case .committed, .awaitingReveal, .nonceSent:
            ProgressView("Exchanging codes…")
        case .done:
            if let code {
                VStack(spacing: Space.s3) {
                    HStack(spacing: Space.s2) {
                        ForEach(Array(code.enumerated()), id: \.offset) { _, emoji in
                            Text(emoji)
                                .font(.system(size: 44))
                                .frame(width: 76, height: 76)
                                .background(Palette.surfaceSunken,
                                            in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                                        .stroke(Palette.hairline, lineWidth: 1)
                                }
                        }
                    }
                    .textSelection(.enabled)
                    Text("Do both screens show the same four emoji, in the same order?")
                        .font(.irisCallout)
                        .foregroundStyle(.secondary)
                }
            }
        case .failed(.mismatch):
            Label("The codes didn't match. Don't trust this key.", systemImage: "exclamationmark.shield.fill")
                .foregroundStyle(Palette.danger)
        case .failed(.timeout):
            Label("The other Mac didn't respond.", systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(Palette.warning)
        case .failed(.disconnected):
            Label("Not connected.", systemImage: "circle.dotted")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .idle, .failed:
            Button(state == .idle ? "Compare Codes" : "Try Again") {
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
