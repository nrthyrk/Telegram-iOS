import Foundation
import XCTest
@testable import TelegramCore

final class SecretChatPasscodeSessionsTests: XCTestCase {
    private func chat(_ peer: Int64, account: Int64 = 1) -> SecretChatPasscodeSessions.Chat {
        return .init(accountId: account, peerId: peer)
    }

    func testDecoyNamesSurviveRoundTripWithoutStoringPasscodes() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A", name: "Travel")
        let data = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: data)
        XCTAssertEqual(restored.managedDecoys().first?.name, "Travel")
        XCTAssertEqual(restored.knownChats, [])
    }

    func testExistingChatsBelongOnlyToMain() throws {
        var state = SecretChatPasscodeSessions()
        XCTAssertTrue(state.canAccess(self.chat(1)))
        try state.addDecoy(id: "A")
        try state.activate("A")
        XCTAssertFalse(state.canAccess(self.chat(1)))
    }

    func testEachPasscodeOwnsOnlyItsChatsAcrossAccounts() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        try state.activate("A")
        try state.bindNewChat(self.chat(1), to: state.activeSessionId)
        XCTAssertTrue(state.canAccess(self.chat(1)))
        XCTAssertFalse(state.canAccess(self.chat(1, account: 2)))
        try state.activate(SecretChatPasscodeSessions.mainSessionId)
        XCTAssertFalse(state.canAccess(self.chat(1)))
        XCTAssertTrue(state.canAccess(self.chat(1, account: 2)))
    }

    func testNestedDecoysCannotManageAncestorsOrSiblings() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        try state.addDecoy(id: "B")
        try state.activate("A")
        try state.addDecoy(id: "AA")
        XCTAssertEqual(state.managedDecoys().map(\.id), ["AA"])
        XCTAssertThrowsError(try state.deleteDecoy("B"))
        XCTAssertThrowsError(try state.deleteDecoy("A"))
        XCTAssertThrowsError(try state.deleteDecoy(SecretChatPasscodeSessions.mainSessionId))
    }

    func testRecursiveDeletionSurvivesRestartAndCannotRevealChatsAsMain() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        try state.addDecoy(id: "B")
        try state.activate("A")
        try state.bindNewChat(self.chat(1), to: "A")
        try state.addDecoy(id: "AA")
        try state.activate("AA")
        try state.bindNewChat(self.chat(2), to: "AA")
        try state.activate(SecretChatPasscodeSessions.mainSessionId)
        XCTAssertEqual(try state.deleteDecoy("A"), Set(["A", "AA"]))
        state = try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(Set(state.pendingTerminations), Set([self.chat(1), self.chat(2)]))
        XCTAssertEqual(state.managedDecoys().map(\.id), ["B"])
        for chat in state.pendingTerminations { state.acknowledgeTermination(chat) }
        XCTAssertTrue(state.pendingTerminations.isEmpty)
        XCTAssertFalse(state.canAccess(self.chat(1)))
        XCTAssertFalse(state.canAccess(self.chat(2)))
        XCTAssertThrowsError(try state.activate("AA"))
        XCTAssertThrowsError(try state.bindNewChat(self.chat(1), to: SecretChatPasscodeSessions.mainSessionId))
    }

    func testOutgoingRequestKeepsCapturedSessionAndNeverReassigns() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        try state.activate("A")
        let capturedSession = state.activeSessionId
        try state.activate(SecretChatPasscodeSessions.mainSessionId)
        try state.bindNewChat(self.chat(1), to: capturedSession)
        XCTAssertFalse(state.canAccess(self.chat(1)))
        XCTAssertThrowsError(try state.bindNewChat(self.chat(1), to: state.activeSessionId))
        try state.activate("A")
        XCTAssertTrue(state.canAccess(self.chat(1)))
    }

    func testLastUsedSessionSurvivesRestartForIncomingInvitations() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        try state.activate("A")
        state = try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(state.activeSessionId, "A")
        try state.bindNewChat(self.chat(7), to: state.activeSessionId)
        XCTAssertTrue(state.canAccess(self.chat(7)))
        // Reopening the remembered realm preserves its private chats.
        try state.activate(state.activeSessionId)
        XCTAssertTrue(state.canAccess(self.chat(7)))
    }

    func testDisablingPasscodeRequiresMainWithNoDecoys() throws {
        var state = SecretChatPasscodeSessions()
        XCTAssertNoThrow(try state.requireMainPasscodeCanBeDisabled())
        try state.addDecoy(id: "A")
        XCTAssertThrowsError(try state.requireMainPasscodeCanBeDisabled())
        try state.activate("A")
        XCTAssertThrowsError(try state.requireMainPasscodeCanBeDisabled())
        try state.activate(SecretChatPasscodeSessions.mainSessionId)
        try state.deleteDecoy("A")
        XCTAssertNoThrow(try state.requireMainPasscodeCanBeDisabled())
    }

    func testCorruptedHierarchyFailsClosed() throws {
        var state = SecretChatPasscodeSessions()
        try state.addDecoy(id: "A")
        let bytes = try JSONEncoder().encode(state)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object["sessions"] = [["id": "A", "parentId": "A"]]
        XCTAssertThrowsError(try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: JSONSerialization.data(withJSONObject: object)))
        object["sessions"] = [["id": "A", "parentId": "missing"]]
        XCTAssertThrowsError(try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: JSONSerialization.data(withJSONObject: object)))
        object["sessions"] = [["id": "A", "parentId": "main"], ["id": "A", "parentId": "main"]]
        XCTAssertThrowsError(try JSONDecoder().decode(SecretChatPasscodeSessions.self, from: JSONSerialization.data(withJSONObject: object)))
    }
}
