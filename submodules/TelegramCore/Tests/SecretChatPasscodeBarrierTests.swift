import Foundation
import XCTest
@testable import TelegramCore

final class SecretChatPasscodeBarrierTests: XCTestCase {
    private final class Storage {
        var data: Data?
    }

    private func configure() throws -> Storage {
        let storage = Storage()
        var tree = SecretChatPasscodeSessions()
        try tree.addDecoy(id: "A")
        storage.data = try SecretChatPasscodeSessionContext.encode(tree)
        SecretChatPasscodeSessionContext.configure(read: { storage.data }, update: { storage.data = try $0(storage.data) })
        return storage
    }

    func testUnlockWaitsForEveryAccountVisibilityCommit() throws {
        let storage = try self.configure()
        var commits: [() -> Void] = []
        let first = SecretChatPasscodeSessionContext.registerRefresher { commits.append($0) }
        let second = SecretChatPasscodeSessionContext.registerRefresher { commits.append($0) }
        defer { first.dispose(); second.dispose() }
        let finished = self.expectation(description: "all accounts masked")
        var completions = 0
        SecretChatPasscodeSessionContext.activate("A") { result in
            if case .failure = result { XCTFail("valid activation failed") }
            completions += 1
            finished.fulfill()
        }
        XCTAssertEqual(commits.count, 2)
        XCTAssertEqual(completions, 0)
        XCTAssertEqual(try SecretChatPasscodeSessionContext.decode(storage.data).activeSessionId, "A")
        commits[0]()
        DispatchQueue.main.async {
            XCTAssertEqual(completions, 0, "unlock completed before the second database")
            commits[1]()
        }
        self.wait(for: [finished], timeout: 2)
        XCTAssertEqual(completions, 1)
    }

    func testNewerAuthenticationInvalidatesOlderPendingUnlock() throws {
        let storage = try self.configure()
        var commits: [() -> Void] = []
        let registration = SecretChatPasscodeSessionContext.registerRefresher { commits.append($0) }
        defer { registration.dispose() }
        let stale = self.expectation(description: "old authentication rejected")
        let current = self.expectation(description: "main authentication accepted")
        SecretChatPasscodeSessionContext.activate("A") { result in
            if case .success = result { XCTFail("stale decoy authentication unlocked") }
            stale.fulfill()
        }
        SecretChatPasscodeSessionContext.activate("main") { result in
            if case .failure = result { XCTFail("current authentication failed") }
            current.fulfill()
        }
        commits[1]()
        commits[0]()
        self.wait(for: [stale, current], timeout: 2)
        XCTAssertEqual(try SecretChatPasscodeSessionContext.decode(storage.data).activeSessionId, "main")
    }

    func testBiometricsPreservesDecoyAndRejectsSwitchingToMain() throws {
        let storage = try self.configure()
        var tree = try SecretChatPasscodeSessionContext.decode(storage.data)
        try tree.activate("A")
        storage.data = try SecretChatPasscodeSessionContext.encode(tree)
        var accepted = false
        SecretChatPasscodeSessionContext.activate("A", preservingCurrentSession: true) { result in
            if case .success = result { accepted = true }
        }
        XCTAssertTrue(accepted)
        var rejected = false
        SecretChatPasscodeSessionContext.activate("main", preservingCurrentSession: true) { result in
            if case .failure = result { rejected = true }
        }
        XCTAssertTrue(rejected)
        XCTAssertEqual(try SecretChatPasscodeSessionContext.decode(storage.data).activeSessionId, "A")
    }

    func testSessionChangeDuringBiometricsFailsClosed() throws {
        let storage = try self.configure()
        var tree = try SecretChatPasscodeSessionContext.decode(storage.data)
        try tree.activate("A")
        storage.data = try SecretChatPasscodeSessionContext.encode(tree)
        var commit: (() -> Void)?
        let registration = SecretChatPasscodeSessionContext.registerRefresher { commit = $0 }
        defer { registration.dispose() }
        let rejected = self.expectation(description: "changed biometric realm rejected")
        SecretChatPasscodeSessionContext.activate("A", preservingCurrentSession: true) { result in
            if case .success = result { XCTFail("biometrics exposed a different session") }
            rejected.fulfill()
        }
        // Simulate a different process changing the owner during the barrier.
        try tree.activate("main")
        storage.data = try SecretChatPasscodeSessionContext.encode(tree)
        try XCTUnwrap(commit)()
        self.wait(for: [rejected], timeout: 2)
    }

    func testInvalidPasscodeSessionDoesNotChangeStoredOwner() throws {
        let storage = try self.configure()
        let before = storage.data
        var rejected = false
        SecretChatPasscodeSessionContext.activate("deleted") { result in
            if case .failure = result { rejected = true }
        }
        XCTAssertTrue(rejected)
        XCTAssertEqual(storage.data, before)
    }
}
