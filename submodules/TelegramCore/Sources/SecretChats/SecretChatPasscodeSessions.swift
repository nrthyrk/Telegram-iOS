import Foundation

/// Persistent ownership of device-local secret chats. Authentication is handled
/// by PasscodeCore; this model never contains a passcode or an encryption key.
public struct SecretChatPasscodeSessions: Codable, Equatable {
    public static let mainSessionId = "main"

    public enum Error: Swift.Error, Equatable {
        case invalidSession
        case invalidHierarchy
        case unauthorized
        case decoysExist
    }

    public struct Session: Codable, Equatable {
        public let id: String
        public let parentId: String
        public let name: String?
    }

    /// Account and peer IDs are both necessary: secret-chat IDs can collide
    /// between Telegram accounts on the same device.
    public struct Chat: Codable, Equatable, Hashable {
        public let accountId: Int64
        public let peerId: Int64

        public init(accountId: Int64, peerId: Int64) {
            self.accountId = accountId
            self.peerId = peerId
        }
    }

    private struct Ownership: Codable, Equatable {
        let chat: Chat
        let sessionId: String
    }

    public private(set) var activeSessionId: String = Self.mainSessionId
    public private(set) var sessions: [Session] = []
    private var ownership: [Ownership] = []
    /// A durable outbox: removing credentials does not lose remote termination
    /// work when offline or when the process exits during recursive deletion.
    public private(set) var pendingTerminations: [Chat] = []
    private var retiredChats: Set<Chat> = []

    public init() {
    }

    private enum CodingKeys: String, CodingKey {
        case activeSessionId, sessions, ownership, pendingTerminations, retiredChats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.activeSessionId = try container.decode(String.self, forKey: .activeSessionId)
        self.sessions = try container.decode([Session].self, forKey: .sessions)
        self.ownership = try container.decode([Ownership].self, forKey: .ownership)
        self.pendingTerminations = try container.decode([Chat].self, forKey: .pendingTerminations)
        self.retiredChats = try container.decode(Set<Chat>.self, forKey: .retiredChats)
        try self.validate()
    }

    private func contains(_ id: String) -> Bool {
        return id == Self.mainSessionId || self.sessions.contains(where: { $0.id == id })
    }

    private func validate() throws {
        let ids = Set(self.sessions.map(\.id))
        guard ids.count == self.sessions.count, !ids.contains(Self.mainSessionId), !ids.contains(""), self.contains(self.activeSessionId) else {
            throw Error.invalidHierarchy
        }
        let parents = Dictionary(uniqueKeysWithValues: self.sessions.map { ($0.id, $0.parentId) })
        for session in self.sessions {
            var path = Set<String>()
            var current = session.id
            while current != Self.mainSessionId {
                guard path.insert(current).inserted, let parent = parents[current] else {
                    throw Error.invalidHierarchy
                }
                current = parent
            }
        }
        guard Set(self.ownership.map(\.chat)).count == self.ownership.count,
              Set(self.pendingTerminations).count == self.pendingTerminations.count,
              self.ownership.allSatisfy({ self.contains($0.sessionId) }),
              Set(self.ownership.map(\.chat)).isDisjoint(with: self.retiredChats),
              Set(self.pendingTerminations).isSubset(of: self.retiredChats) else {
            throw Error.invalidHierarchy
        }
    }

    /// PIN authentication selects a realm. Biometrics must preserve the current realm.
    public mutating func activate(_ sessionId: String) throws {
        guard self.contains(sessionId) else { throw Error.invalidSession }
        self.activeSessionId = sessionId
    }

    public mutating func addDecoy(id: String, name: String? = nil) throws {
        guard !id.isEmpty, !self.contains(id) else { throw Error.invalidSession }
        self.sessions.append(Session(id: id, parentId: self.activeSessionId, name: name))
    }

    public func descendants(of sessionId: String) throws -> [Session] {
        guard self.contains(sessionId) else { throw Error.invalidSession }
        var parents: Set<String> = [sessionId]
        var result: [Session] = []
        // Iterate until no new descendants are found; persisted ordering need
        // not be topological and traversal must not recurse on the call stack.
        while true {
            let next = self.sessions.filter { parents.contains($0.parentId) && !parents.contains($0.id) }
            guard !next.isEmpty else { return result }
            result.append(contentsOf: next)
            parents.formUnion(next.map(\.id))
        }
    }

    public func managedDecoys() -> [Session] {
        return (try? self.descendants(of: self.activeSessionId)) ?? []
    }

    public var knownChats: Set<Chat> {
        return Set(self.ownership.map(\.chat)).union(self.retiredChats)
    }

    public func owner(of chat: Chat) -> String? {
        guard !self.retiredChats.contains(chat) else { return nil }
        // Chats predating this feature implicitly belong to the main passcode.
        return self.ownership.first(where: { $0.chat == chat })?.sessionId ?? Self.mainSessionId
    }

    public func canAccess(_ chat: Chat) -> Bool {
        return self.owner(of: chat) == self.activeSessionId
    }

    /// Bind when a new chat is created or an incoming invitation is accepted.
    /// Capture the session at the start of an outgoing request so a response
    /// arriving after the user changes sessions keeps the original owner.
    public mutating func bindNewChat(_ chat: Chat, to sessionId: String) throws {
        guard self.contains(sessionId), !self.retiredChats.contains(chat) else { throw Error.invalidSession }
        if let existing = self.ownership.first(where: { $0.chat == chat }) {
            guard existing.sessionId == sessionId else { throw Error.unauthorized }
            return
        }
        self.ownership.append(Ownership(chat: chat, sessionId: sessionId))
    }

    /// Deletes only a descendant of the authenticated session, never its parent,
    /// a sibling, or itself. Credentials must be removed with the same subtree.
    @discardableResult
    public mutating func deleteDecoy(_ sessionId: String) throws -> Set<String> {
        guard self.managedDecoys().contains(where: { $0.id == sessionId }) else { throw Error.unauthorized }
        let removed = Set([sessionId] + (try self.descendants(of: sessionId)).map(\.id))
        let deletedChats = self.ownership.filter { removed.contains($0.sessionId) }.map(\.chat)
        self.pendingTerminations.append(contentsOf: deletedChats)
        self.retiredChats.formUnion(deletedChats)
        self.ownership.removeAll(where: { removed.contains($0.sessionId) })
        self.sessions.removeAll(where: { removed.contains($0.id) })
        return removed
    }

    public mutating func acknowledgeTermination(_ chat: Chat) {
        self.pendingTerminations.removeAll(where: { $0 == chat })
    }

    public func requireMainPasscodeCanBeDisabled() throws {
        guard self.activeSessionId == Self.mainSessionId else { throw Error.unauthorized }
        guard self.sessions.isEmpty else { throw Error.decoysExist }
    }
}
