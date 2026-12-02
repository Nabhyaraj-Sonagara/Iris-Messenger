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
        let viewModel: IrisViewModel
        let attachments: AttachmentStore
        let rooms: RoomStore
        let places: PlaceEngine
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

    /// Set by `IrisApp` so `/updates` reaches Sparkle.
    @ObservationIgnored weak var updater: UpdateChecking?

    init(paths: AppPaths = .live, keyStore: KeyStore = KeychainKeyStore()) {
        self.paths = paths
        self.keyStore = keyStore
    }

    var services: Services? {
        if case .running(let services) = phase { return services }
        return nil
    }

    func boot() async {
        if Self.writeFixtureStoreIfRequested() { exit(0) }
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
                                                attachments: attachments, ui: nil,
                                                edits: MessageEdits(file: paths.edits))
        let rooms = RoomStore()
        let viewModel = IrisViewModel(identity: identity, router: router,
                                         conversations: conversations, attachments: attachments,
                                         rooms: rooms)
        conversations.ui = viewModel
        conversations.rooms = rooms
        router.conversations = conversations
        router.ui = viewModel
        router.rooms = rooms
        let places = PlaceEngine(router: router, archive: PlaceArchive(paths: paths))
        router.places = places
        viewModel.attach(places)
        let actions = LiveActions(conversations: conversations, router: router)
        let mainContext = container.mainContext
        viewModel.services = AppServices(
            chat: actions, trust: actions, updates: updater ?? NoUpdates(),
            contacts: { (try? mainContext.fetch(FetchDescriptor<Contact>())) ?? [] })
        await session.setFileApprover(router)
        router.start()
        do {
            try await session.start()
        } catch {
            // Listening failed; discovery and outgoing dials still work.
            viewModel.showError("Iris couldn't listen for connections.")
        }
        phase = .running(Services(container: container, identity: identity, session: session,
                                  router: router, conversations: conversations,
                                  viewModel: viewModel, attachments: attachments, rooms: rooms,
                                  places: places))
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

    /// Release step 11: `--iris-write-fixture-store <dir>` writes a v2
    /// store with 2 contacts and 5 messages into `<dir>` and quits, so the
    /// first SchemaV2 → V3 migration has a real store to test against.
    static func writeFixtureStoreIfRequested(arguments: [String] = CommandLine.arguments) -> Bool {
        guard let index = arguments.firstIndex(of: "--iris-write-fixture-store"),
              arguments.indices.contains(index + 1) else { return false }
        let paths = AppPaths(base: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
        do {
            let container = try StoreSetup.openContainer(paths: paths)
            let context = container.mainContext
            let me = "fixture-local-device"
            for (n, name) in ["Ana", "Ben"].enumerated() {
                let deviceID = "fixture-\(name.lowercased())-device"
                let contact = Contact(deviceID: deviceID, publicKey: Data(repeating: UInt8(n + 1), count: 32),
                                      deviceName: name)
                context.insert(contact)
                let conversation = Conversation(id: Conversation.directID(me, deviceID), kind: .direct,
                                                memberIDs: [me, deviceID])
                context.insert(conversation)
                for i in 0..<(n == 0 ? 3 : 2) {
                    let message = Message(conversationID: conversation.id, senderID: i % 2 == 0 ? me : deviceID,
                                          lamport: i + 1, text: "fixture \(name) \(i)", status: .delivered)
                    context.insert(message)
                }
            }
            try context.save()
        } catch {
            FileHandle.standardError.write(Data("fixture store failed: \(error)\n".utf8))
        }
        return true
    }

    /// Quit: end the rooms this Mac created (at most ~1 s), then stop.
    func prepareToQuit() async {
        guard let services else { return }
        await services.places.leave()
        await services.conversations.endAllRooms()
    }

    func shutdown() async {
        guard let services else { return }
        services.router.stop()
        await services.session.stop()
    }
}

/// Stand-in until the updater is attached.
@MainActor
final class NoUpdates: UpdateChecking {
    func checkForUpdates() {}
}
