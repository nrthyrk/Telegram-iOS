import Foundation
import SwiftSignalKit

/// Injected by the passcode integration to avoid a TelegramCore → PasscodeCore
/// dependency. Ownership and credential changes share a Keychain transaction.
public enum SecretChatPasscodeSessionContext {
    public typealias UpdateData = (_ transform: (Data?) throws -> Data) throws -> Void
    private static let mutex = NSLock()
    private static var readData: (() throws -> Data?)?
    private static var updateData: UpdateData?
    private static var refreshers: [UUID: (@escaping () -> Void) -> Void] = [:]
    private static var notificationName: String?
    private static var transition: UInt64 = 0
    private static let changesPipe = ValuePipe<Void>()

    public static var changes: Signal<Void, NoError> {
        return .single(()) |> then(self.changesPipe.signal())
    }

    public static func configure(read: @escaping () throws -> Data?, update: @escaping UpdateData, notificationName: String? = nil) {
        self.mutex.lock()
        self.readData = read
        self.updateData = update
        let previousName = self.notificationName
        self.notificationName = notificationName
        self.mutex.unlock()
        if previousName != notificationName {
            if let previousName {
                CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, CFNotificationName(rawValue: previousName as CFString), nil)
            }
            if let notificationName {
                CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
                    SecretChatPasscodeSessionContext.notifyUpdated(broadcast: false)
                }, notificationName as CFString, nil, .deliverImmediately)
            }
        }
    }

    public static func decode(_ data: Data?) throws -> SecretChatPasscodeSessions {
        guard let data else { return SecretChatPasscodeSessions() }
        let state = try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: data)
        guard state.knownChats.allSatisfy({ EnginePeer.Id($0.peerId).namespace == Namespaces.Peer.SecretChat }) else { throw SecretChatPasscodeSessions.Error.invalidHierarchy }
        return state
    }

    public static func encode(_ state: SecretChatPasscodeSessions) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(state)
    }

    public static func snapshot() throws -> SecretChatPasscodeSessions {
        self.mutex.lock()
        let read = self.readData
        self.mutex.unlock()
        guard let read else { throw SecretChatPasscodeSessions.Error.invalidSession }
        return try self.decode(read())
    }

    public static func update(_ transform: (inout SecretChatPasscodeSessions) throws -> Void) throws {
        self.mutex.lock()
        let update = self.updateData
        self.mutex.unlock()
        guard let update else { throw SecretChatPasscodeSessions.Error.invalidSession }
        try update { data in
            var state = try self.decode(data)
            try transform(&state)
            return try self.encode(state)
        }
        self.notifyUpdated()
    }

    public static func registerRefresher(_ refresh: @escaping (@escaping () -> Void) -> Void) -> Disposable {
        let id = UUID()
        self.mutex.lock()
        self.refreshers[id] = refresh
        self.mutex.unlock()
        return ActionDisposable {
            self.mutex.lock()
            self.refreshers.removeValue(forKey: id)
            self.mutex.unlock()
        }
    }

    /// Main-thread authentication barrier: commit the owner, then wait for all
    /// loaded account databases to replace their visibility masks before unlock.
    public static func activate(_ sessionId: String, preservingCurrentSession: Bool = false, completion: @escaping (Result<Void, Swift.Error>) -> Void) {
        precondition(Thread.isMainThread)
        do {
            try self.update { state in
                if preservingCurrentSession, state.activeSessionId != sessionId { throw SecretChatPasscodeSessions.Error.invalidSession }
                try state.activate(sessionId)
            }
        }
        catch { completion(.failure(error)); return }
        self.mutex.lock()
        self.transition &+= 1
        let transition = self.transition
        let refreshers = Array(self.refreshers.values)
        self.mutex.unlock()
        var remaining = refreshers.count
        let finish: () -> Void = {
            self.mutex.lock()
            let current = self.transition == transition
            self.mutex.unlock()
            if current, (try? self.snapshot())?.activeSessionId == sessionId { completion(.success(())) }
            else { completion(.failure(SecretChatPasscodeSessions.Error.invalidSession)) }
        }
        if remaining == 0 { finish(); return }
        for refresh in refreshers {
            refresh {
                Queue.mainQueue().async {
                    remaining -= 1
                    if remaining == 0 { finish() }
                }
            }
        }
    }

    public static func notifyUpdated(broadcast: Bool = true) {
        Queue.mainQueue().async { self.changesPipe.putNext(()) }
        if broadcast {
            self.mutex.lock()
            let name = self.notificationName
            self.mutex.unlock()
            if let name {
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: name as CFString), nil, nil, true)
            }
        }
    }

    public static func chat(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> SecretChatPasscodeSessions.Chat {
        return .init(accountId: accountPeerId.toInt64(), peerId: peerId.toInt64())
    }

    /// Read errors deny access; an unavailable Keychain must never fall back to
    /// exposing another session's secret chats. Cloud chats remain unaffected.
    public static func canAccess(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> Bool {
        guard peerId.namespace == Namespaces.Peer.SecretChat else { return true }
        guard let state = try? self.snapshot() else { return false }
        return state.canAccess(self.chat(accountPeerId: accountPeerId, peerId: peerId))
    }
}
