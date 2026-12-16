import XCTest
import LocalAuthentication
@testable import PasscodeCore

private final class DecoyTestStorage: PasscodeStorage {
    var items: [String: Data] = [:]
    var rejectWrite = false
    var credentialLocked = false
    var rejectCredentialWrite = false
    var rejectMetadataWrite = false
    var failAfterCredentialWrite = false
    func read(_ account: String, context: LAContext?) throws -> Data? {
        if self.credentialLocked && (account == "credential" || account == "device") { throw PasscodeError.unavailable }
        return self.items[account]
    }
    func write(_ data: Data, account: String, biometric: Bool) throws {
        if self.rejectWrite || (self.rejectCredentialWrite && account == "credential") || (self.rejectMetadataWrite && account == "application-sessions") { throw PasscodeError.unavailable }
        self.items[account] = data
        if self.failAfterCredentialWrite && account == "credential" { throw PasscodeError.unavailable }
    }
    func remove(_ account: String) throws { self.items[account] = nil }
}

@available(macOS 10.15, *)
final class DecoyPasscodeCredentialTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func makeStore(_ storage: DecoyTestStorage = DecoyTestStorage()) throws -> PasscodeCredentialStore {
        let store = PasscodeCredentialStore(storage: storage, iterations: { PasscodeCrypto.minimumIterations })
        _ = try store.setPasscode("1234", kind: .digits4, session: nil)
        return store
    }

    func testDecoyScreenAuthorizationSurvivesParentClosingAndRepeatedEdits() throws {
        let store = try self.makeStore()
        let unlock = try store.verifyApplicationPasscode("1234", scope: .appUnlock)
        XCTAssertThrowsError(try store.retainApplicationSettingsSession(unlock))
        XCTAssertThrowsError(try store.verify("1234", scope: .appUnlock, lifetime: .settingsScreen))
        let parent = try store.verify("1234", scope: .settings)
        let screen = try store.retainApplicationSettingsSession(parent)
        parent.invalidate()
        XCTAssertTrue(screen.isValid)
        XCTAssertNil(screen.expiresAt)
        let first = try store.addDecoyPasscode("5678", session: screen, transform: { _, _ in Data([1]) })
        let second = try store.addDecoyPasscode("6789", session: screen, transform: { _, _ in Data([2]) })
        try store.removeDecoyPasscode(first, session: screen, transform: { _, _ in Data([3]) })
        try store.removeDecoyPasscode(second, session: screen, transform: { _, _ in Data([4]) })
        XCTAssertTrue(screen.isValid)
        XCTAssertEqual(try store.applicationSessionsData(), Data([4]))
        PasscodeSession.setApplicationAvailable(false)
        XCTAssertFalse(screen.isValid)
        XCTAssertThrowsError(try store.retainApplicationSettingsSession(screen))
    }

    func testRetainedDecoyScreenKeepsItsRealmAndCannotManageSiblings() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        let a = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data() })
        let b = try store.addDecoyPasscode("6789", session: main, transform: { _, _ in Data() })
        let parent = try store.verifyApplicationPasscode("5678", scope: .settings)
        let screen = try store.retainApplicationSettingsSession(parent)
        parent.invalidate()
        XCTAssertEqual(screen.secretChatSessionId, a)
        let child = try store.addDecoyPasscode("7890", session: screen, transform: { _, _ in Data([1]) })
        try store.removeDecoyPasscode(child, session: screen, transform: { _, _ in Data([2]) })
        XCTAssertThrowsError(try store.removeDecoyPasscode(b, session: screen, transform: { _, _ in Data() }))
        XCTAssertThrowsError(try store.disablePasscode(session: screen))
        screen.invalidate()
        XCTAssertThrowsError(try store.addDecoyPasscode("7890", session: screen, transform: { _, _ in Data() }))
    }

    func testDecoyUnlockCannotAuthorizeWalletOrChangeMainPasscode() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        let id = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) })
        let decoy = try store.verifyApplicationPasscode("5678", scope: .settings)
        XCTAssertEqual(decoy.secretChatSessionId, id)
        XCTAssertThrowsError(try store.verify("5678", scope: .resource(namespace: "wallet")))
        XCTAssertThrowsError(try store.verifyApplicationPasscode("5678", scope: .resource(namespace: "wallet")))
        XCTAssertThrowsError(try store.validate(decoy))
        XCTAssertThrowsError(try store.setPasscode("9999", kind: .digits4, session: decoy))
        XCTAssertThrowsError(try store.disablePasscode(session: decoy))
        XCTAssertEqual(try store.verifyApplicationPasscode("1234", scope: .appUnlock).secretChatSessionId, "main")
    }

    func testDuplicateCodesAndMainPasscodeRemovalAreRejected() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        XCTAssertThrowsError(try store.addDecoyPasscode("1234", session: main, transform: { _, _ in Data() }))
        _ = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) })
        XCTAssertThrowsError(try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data() }))
        XCTAssertThrowsError(try store.setPasscode("5678", kind: .digits4, session: main))
        XCTAssertThrowsError(try store.disablePasscode(session: main))
        XCTAssertEqual(try store.applicationSessionsData(), Data([1]))
    }

    func testNestedDecoysDeleteRecursivelyAndCannotDeleteSiblings() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        let a = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) })
        let b = try store.addDecoyPasscode("6789", session: main, transform: { _, _ in Data([2]) })
        let parent = try store.verifyApplicationPasscode("5678", scope: .settings)
        let child = try store.addDecoyPasscode("7890", session: parent, transform: { _, _ in Data([3]) })
        XCTAssertThrowsError(try store.removeDecoyPasscode(b, session: parent, transform: { _, _ in Data() }))
        XCTAssertThrowsError(try store.removeDecoyPasscode(a, session: parent, transform: { _, _ in Data() }))
        try store.removeDecoyPasscode(a, session: main, transform: { _, removed in
            XCTAssertEqual(removed, Set([a, child]))
            return Data([4])
        })
        XCTAssertThrowsError(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
        XCTAssertThrowsError(try store.verifyApplicationPasscode("7890", scope: .appUnlock))
        XCTAssertEqual(try store.verifyApplicationPasscode("6789", scope: .appUnlock).secretChatSessionId, b)
        XCTAssertEqual(try store.applicationSessionsData(), Data([4]))
    }

    func testKnownDecoyDoesNotResetMainPasscodeBruteForceCounter() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        _ = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data() })
        for _ in 0 ..< 6 {
            XCTAssertThrowsError(try store.verifyApplicationPasscode("9999", scope: .appUnlock))
            if try store.cooldownRemaining() == 0 {
                XCTAssertNoThrow(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
            }
        }
        XCTAssertGreaterThan(try store.cooldownRemaining(), 0)
        XCTAssertThrowsError(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
    }

    func testDecoyCreationCannotBypassMainGuessRateLimit() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        _ = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data() })
        let parent = try store.verifyApplicationPasscode("5678", scope: .settings)
        for _ in 0 ..< 6 {
            // Even a rejected duplicate probes whether this is a main PIN.
            XCTAssertThrowsError(try store.addDecoyPasscode("1234", session: parent, transform: { _, _ in Data() }))
        }
        XCTAssertGreaterThan(try store.cooldownRemaining(), 0)
        XCTAssertThrowsError(try store.addDecoyPasscode("9999", session: parent, transform: { _, _ in Data() }))
    }

    func testDeletedDecoyUnlockTokenIsRejectedAtPresentationBoundary() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        let id = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data() })
        let token = try store.verifyApplicationPasscode("5678", scope: .appUnlock)
        XCTAssertNoThrow(try store.validateApplicationUnlock(token))
        try store.removeDecoyPasscode(id, session: main, transform: { _, _ in Data() })
        XCTAssertThrowsError(try store.validateApplicationUnlock(token))
    }

    func testMissingCanonicalMetadataDoesNotExposeDecoyChatsAsMain() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        let main = try store.verify("1234", scope: .settings)
        _ = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) })
        try store.updateApplicationSessionsData { _ in Data([2]) }
        storage.items["application-sessions"] = nil
        XCTAssertThrowsError(try store.applicationSessionsData(), "a stale checkpoint can lose newer secret-chat owners")
    }

    func testLockedDeviceCanUpdateOwnershipWithoutReadingCredentialOrDeviceKey() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        try store.updateApplicationSessionsData { _ in Data([1]) }
        storage.credentialLocked = true
        XCTAssertEqual(try store.applicationSessionsData(), Data([1]))
        try store.updateApplicationSessionsData { previous in
            XCTAssertEqual(previous, Data([1]))
            return Data([2])
        }
        XCTAssertEqual(try store.applicationSessionsData(), Data([2]))
        XCTAssertThrowsError(try store.verifyApplicationPasscode("1234", scope: .appUnlock))
    }

    func testInterruptedMetadataCommitFailsClosedWhileLockedAndRecoversWhenUnlocked() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        let main = try store.verify("1234", scope: .settings)
        try store.updateApplicationSessionsData { _ in Data([1]) }
        storage.rejectMetadataWrite = true
        XCTAssertThrowsError(try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([2]) }))
        XCTAssertNotNil(storage.items["application-sessions-pending"])
        storage.rejectMetadataWrite = false
        storage.credentialLocked = true
        XCTAssertThrowsError(try store.applicationSessionsData(), "an unresolved deletion/creation must not fall back to the previous session")
        storage.credentialLocked = false
        XCTAssertEqual(try store.applicationSessionsData(), Data([2]))
        XCTAssertNil(storage.items["application-sessions-pending"])
        XCTAssertNoThrow(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
    }

    func testMetadataRollsBackWhenCredentialWriteFailsBeforeCommit() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        let main = try store.verify("1234", scope: .settings)
        try store.updateApplicationSessionsData { _ in Data([1]) }
        storage.rejectCredentialWrite = true
        XCTAssertThrowsError(try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([2]) }))
        storage.rejectCredentialWrite = false
        XCTAssertEqual(try store.applicationSessionsData(), Data([1]))
        XCTAssertNil(storage.items["application-sessions-pending"])
        XCTAssertThrowsError(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
    }

    func testErrorAfterCommittedCredentialWriteRecoversMatchingMetadata() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        let main = try store.verify("1234", scope: .settings)
        try store.updateApplicationSessionsData { _ in Data([1]) }
        storage.failAfterCredentialWrite = true
        XCTAssertThrowsError(try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([2]) }))
        storage.failAfterCredentialWrite = false
        XCTAssertEqual(try store.applicationSessionsData(), Data([2]))
        XCTAssertNoThrow(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
    }

    func testBackgroundBindingsArePreservedByNextCredentialMutation() throws {
        let store = try self.makeStore()
        let main = try store.verify("1234", scope: .settings)
        _ = try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) })
        try store.updateApplicationSessionsData { _ in Data([2]) }
        _ = try store.addDecoyPasscode("6789", session: main, transform: { previous, _ in
            XCTAssertEqual(previous, Data([2]))
            return Data([3])
        })
        XCTAssertEqual(try store.applicationSessionsData(), Data([3]))
    }

    func testFailedCommitDoesNotSeparateCredentialsFromOwnership() throws {
        let storage = DecoyTestStorage()
        let store = try self.makeStore(storage)
        let main = try store.verify("1234", scope: .settings)
        let previous = storage.items["credential"]
        storage.rejectWrite = true
        XCTAssertThrowsError(try store.addDecoyPasscode("5678", session: main, transform: { _, _ in Data([1]) }))
        storage.rejectWrite = false
        XCTAssertEqual(storage.items["credential"], previous)
        XCTAssertNil(try store.applicationSessionsData())
        XCTAssertThrowsError(try store.verifyApplicationPasscode("5678", scope: .appUnlock))
    }
}
