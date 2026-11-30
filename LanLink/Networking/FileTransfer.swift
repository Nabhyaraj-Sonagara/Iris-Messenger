import Foundation

/// Sender side of one file transfer (Technical Plan §6). Used only on the
/// session queue. `sendPayload` is the connection's paced send, injected so
/// tests can drive it without a socket.
final class FileStreamer: @unchecked Sendable {
    typealias SendPayload = (SecurePayload, ((Bool) -> Void)?) -> Bool

    let id: UUID
    let peerID: String
    private let url: URL
    private let name: String
    private let template: SecurePayload
    private let queue: DispatchQueue
    private let sendPayload: SendPayload
    private let replyTimeout: TimeInterval
    private let ackTimeout: TimeInterval
    var onProgress: ((Double) -> Void)?
    private var completion: ((FileSendResult) -> Void)?

    private enum Phase { case idle, awaitingReply, streaming, awaitingAck, finished }
    private var phase: Phase = .idle
    private var handle: FileHandle?
    private var totalChunks = 0
    private(set) var chunksSent = 0

    init(id: UUID, peerID: String, url: URL, name: String, template: SecurePayload,
         queue: DispatchQueue,
         replyTimeout: TimeInterval = FileTransferConfig.replyTimeout,
         ackTimeout: TimeInterval = FileTransferConfig.ackTimeout,
         sendPayload: @escaping SendPayload,
         completion: @escaping (FileSendResult) -> Void) {
        self.id = id
        self.peerID = peerID
        self.url = url
        self.name = name
        self.template = template
        self.queue = queue
        self.replyTimeout = replyTimeout
        self.ackTimeout = ackTimeout
        self.sendPayload = sendPayload
        self.completion = completion
    }

    var isFinished: Bool { phase == .finished }

    func start() {
        guard phase == .idle else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = attributes?[.size] as? Int
        guard let size, size > 0, let handle = try? FileHandle(forReadingFrom: url) else {
            finish(.failed)
            return
        }
        self.handle = handle
        totalChunks = max(1, (size + FileTransferConfig.chunkSize - 1) / FileTransferConfig.chunkSize)
        var header = template
        header.fileName = name
        header.fileSize = size
        header.totalChunks = totalChunks
        header = SecurePayload(copying: header, kind: .fileStart, id: id)
        phase = .awaitingReply
        guard sendPayload(header, nil) else { finish(.failed); return }
        queue.asyncAfter(deadline: .now() + replyTimeout) { [weak self] in
            guard let self, self.phase == .awaitingReply else { return }
            self.finish(.failed)
        }
    }

    func handleReply(_ decision: FileDecisionWire) {
        guard phase == .awaitingReply else { return }
        switch decision {
        case .accept:
            phase = .streaming
            sendChunk(0)
        case .refuse:
            finish(.refused)
        case .alreadyHave:
            finish(.alreadyHad)
        }
    }

    func handleAck() {
        guard phase == .awaitingAck || phase == .streaming else { return }
        finish(.delivered)
    }

    func connectionClosed() {
        finish(.failed)
    }

    private func sendChunk(_ index: Int) {
        guard phase == .streaming else { return }
        if index == totalChunks {
            phase = .awaitingAck
            onProgress?(1)
            queue.asyncAfter(deadline: .now() + ackTimeout) { [weak self] in
                guard let self, self.phase == .awaitingAck else { return }
                self.finish(.failed)
            }
            return
        }
        let data: Data
        do {
            data = try handle?.read(upToCount: FileTransferConfig.chunkSize) ?? Data()
        } catch {
            finish(.failed)
            return
        }
        guard !data.isEmpty else { finish(.failed); return }
        let payload = SecurePayload(kind: .fileChunk, id: id, chunkIndex: index, chunk: data)
        let accepted = sendPayload(payload) { [weak self] processed in
            guard let self else { return }
            guard processed else { self.finish(.failed); return }
            self.chunksSent = index + 1
            self.onProgress?(Double(index + 1) / Double(self.totalChunks))
            self.sendChunk(index + 1)
        }
        if !accepted { finish(.failed) }
    }

    private func finish(_ result: FileSendResult) {
        guard phase != .finished else { return }
        phase = .finished
        try? handle?.close()
        handle = nil
        let done = completion
        completion = nil
        done?(result)
    }
}

/// Receiver side of one transfer, created only after the router accepted
/// the `fileStart` and `fileReply(accept)` was sent.
final class FileAssembler: @unchecked Sendable {
    enum Step: Equatable {
        case progress(Double)
        case complete(URL)
        case failed
    }

    let id: UUID
    let peerID: String
    let name: String
    let size: Int
    let totalChunks: Int
    private(set) var lastChunkAt: Date
    private var nextChunk = 0
    private var written = 0
    private var handle: FileHandle?
    private let store: AttachmentStore

    /// Validates the announced size and chunk count against `maxBytes`.
    init?(fileStart payload: SecurePayload, peerID: String, maxBytes: Int,
          store: AttachmentStore, now: Date = Date()) {
        guard payload.kind == .fileStart,
              let name = payload.fileName,
              let size = payload.fileSize, size > 0, size <= maxBytes,
              let totalChunks = payload.totalChunks, totalChunks >= 1,
              totalChunks <= size,   // no empty chunks; bounds the chunk count
              let handle = try? store.beginIncoming(id: payload.id) else { return nil }
        self.id = payload.id
        self.peerID = peerID
        self.name = AttachmentStore.sanitized(name)
        self.size = size
        self.totalChunks = totalChunks
        self.store = store
        self.handle = handle
        self.lastChunkAt = now
    }

    func append(_ payload: SecurePayload, now: Date = Date()) -> Step {
        guard let index = payload.chunkIndex, let chunk = payload.chunk,
              index == nextChunk,
              written + chunk.count <= size,
              let handle else {
            discard()
            return .failed
        }
        do {
            try handle.write(contentsOf: chunk)
        } catch {
            discard()
            return .failed
        }
        written += chunk.count
        nextChunk += 1
        lastChunkAt = now
        guard nextChunk == totalChunks else {
            return .progress(Double(nextChunk) / Double(totalChunks))
        }
        try? handle.close()
        self.handle = nil
        guard written == size, let url = try? store.finishIncoming(id: id, name: name) else {
            discard()
            return .failed
        }
        return .complete(url)
    }

    func isStalled(now: Date) -> Bool {
        now.timeIntervalSince(lastChunkAt) > FileTransferConfig.stallTimeout
    }

    func discard() {
        try? handle?.close()
        handle = nil
        store.discardIncoming(id: id)
    }
}

extension SecurePayload {
    /// A copy of `other` with a different kind and id.
    init(copying other: SecurePayload, kind: PayloadKind, id: UUID) {
        self.init(kind: kind, id: id, text: other.text, isWhisper: other.isWhisper,
                  sentAt: other.sentAt, echo: other.echo, fileName: other.fileName,
                  fileSize: other.fileSize, totalChunks: other.totalChunks,
                  chunkIndex: other.chunkIndex, chunk: other.chunk,
                  fileDecision: other.fileDecision, isTyping: other.isTyping,
                  conversationID: other.conversationID, lamport: other.lamport,
                  epoch: other.epoch, transcript: other.transcript, deviceID: other.deviceID,
                  name: other.name, roster: other.roster, epochs: other.epochs,
                  commit: other.commit, nonce: other.nonce)
    }
}
