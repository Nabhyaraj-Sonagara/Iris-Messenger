import Foundation
import SwiftData
import Observation

/// Owns startup and the object graph (design item 17). Startup failures
/// show `RecoveryView` instead of crashing, and recovery boots again in
/// the same process.
@MainActor
@Observable
final class AppModel {

    enum RecoveryKind {
        case store(Error)
        case identity(Error)
    }

    struct Services {
        let container: ModelContainer
        let identity: Identity
        let session: SessionManager
        let router: MessageRouter
        let conversations: ConversationService
        let viewModel: LanLinkViewModel
        let attachments: AttachmentStore
    }

    enum Phase {
        case starting
        case running(Services)
        case failed(RecoveryKind)
    }

    private(set) var phase: Phase = .starting
    let paths: AppPaths
    @ObservationIgnored private let keyStore: KeyStore
    @ObservationIgnored private var booting = false

    init(paths: AppPaths = .live, keyStore: KeyStore = KeychainKeyStore()) {
        self.paths = paths
        self.keyStore = keyStore
    }

    var services: Services? {
        if case .running(let services) = phase { return services }
        return nil
    }

    func boot() async {
        guard !booting, services == nil else { return }
        booting = true
        defer { booting = false }
        phase = .starting

        let attachments = AttachmentStore(paths: paths)
        attachments.removeLeftoverIncoming()
        let container: ModelContainer
        do {
            try StoreSetup.moveV1StoreIfPresent(paths: paths)
            container = try StoreSetup.openContainer(paths: paths)
        } catch {
            phase = .failed(.store(error))
            return
        }
        let identity: Identity
        do {
            identity = try Identity.load(from: keyStore)
        } catch {
            phase = .failed(.identity(error))
            return
        }

        let session = SessionManager(identity: identity, attachments: attachments)
        let context = container.mainContext
        let router = MessageRouter(transport: session, context: context, identity: identity,
                                   attachments: attachments)
        let conversations = ConversationService(context: context, identity: identity, router: router,
                                                attachments: attachments, ui: nil)
        let viewModel = LanLinkViewModel(identity: identity, router: router,
                                         conversations: conversations, attachments: attachments)
        conversations.ui = viewModel
        router.conversations = conversations
        router.ui = viewModel
        await session.setFileApprover(router)
        router.start()
        do {
            try await session.start()
        } catch {
            // Listening failed; discovery and outgoing dials still work.
            viewModel.showError("LanLink couldn't listen for connections.")
        }
        phase = .running(Services(container: container, identity: identity, session: session,
                                  router: router, conversations: conversations,
                                  viewModel: viewModel, attachments: attachments))
    }

    func retry() async {
        await boot()
    }

    /// Moves the v2 store to a backup and boots again (no relaunch).
    func startFresh() async {
        do {
            try StoreSetup.backUpV2Store(paths: paths)
        } catch {
            phase = .failed(.store(error))
            return
        }
        await boot()
    }

    /// Deletes the stored key so `boot()` creates a new identity.
    func createNewIdentity() async {
        do {
            try keyStore.delete()
        } catch {
            phase = .failed(.identity(error))
            return
        }
        await boot()
    }

    func shutdown() async {
        guard let services else { return }
        services.router.stop()
        await services.session.stop()
    }
}
