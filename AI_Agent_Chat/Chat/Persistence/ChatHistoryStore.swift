import Foundation

nonisolated protocol ChatHistoryStore: Sendable {
    func load() async throws -> ConversationSnapshot?
    func save(_ snapshot: ConversationSnapshot) async throws
}

actor FileChatHistoryStore: ChatHistoryStore {
    private let url: URL
    private var savedRevision = -1

    init(url: URL) { self.url = url }

    func load() async throws -> ConversationSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let snapshot = try JSONDecoder().decode(ConversationSnapshot.self, from: Data(contentsOf: url))
        guard snapshot.schemaVersion == 1 else {
            throw CocoaError(.coderReadCorrupt)
        }
        savedRevision = snapshot.revision
        return snapshot
    }

    func save(_ snapshot: ConversationSnapshot) async throws {
        guard snapshot.revision > savedRevision else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        savedRevision = snapshot.revision
    }
}
