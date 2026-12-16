import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class PasscodeChatVisibilityTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let hidden = MessageHistoryTableFixture.peerId(12001)
    private let visible = MessageHistoryTableFixture.peerId(12002)
    private let tag = PeerSummaryCounterTags(rawValue: 1)

    override func setUp() {
        super.setUp()
        let seed = MessageHistoryTableFixture.makeSeedConfiguration(indexedPeerNamespaces: [self.hidden.namespace], summaryTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) })
        self.fixture = PostboxFixture(name: "PasscodeChatVisibilityTests", seedConfiguration: seed)
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.hidden, title: "Hidden Person"), FixturePeer(id: self.visible, title: "Visible Person")], update: { _, peer in peer })
            for id in [self.hidden, self.visible] {
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                let _ = transaction.addMessages([self.message(id, 1)], location: .Random)
            }
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func message(_ peer: PeerId, _ id: Int32) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: PostboxFixture.messageNamespace, id: id), timestamp: 1000 + id, text: "needle", flags: [.Incoming])
    }

    private func ids(_ view: ChatListView) -> Set<PeerId> {
        return Set(view.entries.compactMap { entry in
            if case let .MessageEntry(row) = entry { return row.index.messageIndex.id.peerId }
            return nil
        })
    }

    func testSwitchingMasksRefreshesLiveListsWithoutChangingPinsOrFolders() throws {
        self.fixture.transaction { $0.setPinnedItemIds(groupId: .root, itemIds: [.peer(self.hidden)]) }
        let original = self.fixture.transaction { $0.getPeerChatListInclusion(self.hidden) }
        let recorder = self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, count: 20, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        XCTAssertEqual(self.ids(try XCTUnwrap(recorder.waitForValues(count: 1).last)), Set([self.hidden, self.visible]))
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([self.hidden]) }
        XCTAssertEqual(self.ids(try XCTUnwrap(recorder.waitForValues(count: 2).last)), [self.visible])
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([self.message(self.hidden, 2)], location: .Random)
        }
        XCTAssertFalse(self.ids(try XCTUnwrap(recorder.values.last)).contains(self.hidden), "a hidden incoming message reinserted its row")
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([self.visible]) }
        XCTAssertEqual(self.ids(try XCTUnwrap(recorder.values.last)), [self.hidden])
        let restored = self.fixture.transaction { $0.getPeerChatListInclusion(self.hidden) }
        XCTAssertEqual(original, restored)
    }

    func testHiddenRowsDoNotConsumeTheVisiblePaginationWindow() throws {
        let baseline = self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, count: 2, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        let expected = self.ids(try XCTUnwrap(baseline.waitForValues(count: 1).last))
        XCTAssertFalse(expected.isEmpty)
        let hiddenIds = (13000 ..< 13030).map { MessageHistoryTableFixture.peerId(Int64($0)) }
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal(hiddenIds.map { FixturePeer(id: $0, title: "Private") }, update: { _, peer in peer })
            for id in hiddenIds {
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                let _ = transaction.addMessages([self.message(id, 100)], location: .Random)
            }
            transaction.setPrivacyHiddenChatIds(Set(hiddenIds))
        }
        let recorder = self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, count: 2, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        XCTAssertEqual(self.ids(try XCTUnwrap(recorder.waitForValues(count: 1).last)), expected)
    }

    func testNewlyIndexedPrivatePeerUsesPolicyBeforeItsFirstMessage() throws {
        let later = MessageHistoryTableFixture.peerId(14001)
        let recorder = self.fixture.observe(.unreadCounts(items: [.total(nil)]), as: UnreadMessageCountsView.self)
        let _ = recorder.waitForValues(count: 1)
        self.fixture.transaction { transaction in
            transaction.setPrivacyHiddenChatIds([], isPeerVisible: { $0 != later })
            transaction.updatePeersInternal([FixturePeer(id: later, title: "Later Private")], update: { _, peer in peer })
            transaction.updatePeerChatListInclusion(later, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(later, 1)], location: .Random)
            transaction.resetIncomingReadStates([later: [PostboxFixture.messageNamespace: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 1, count: 1, markedUnread: false)]])
        }
        XCTAssertEqual(self.fixture.transaction { $0.searchPeers(query: "Later", predicate: nil).count }, 0)
        for entry in try XCTUnwrap(recorder.values.last).entries {
            if case let .total(_, state) = entry {
                XCTAssertEqual(state.count(for: .raw, in: .messages, with: self.tag), 0)
            }
        }
    }

    func testExplicitFolderPinsCannotBypassMask() throws {
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([self.hidden]) }
        let predicate = ChatListFilterPredicate(includePeerIds: [self.hidden, self.visible], excludePeerIds: [], pinnedPeerIds: [self.hidden, self.visible], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
        let recorder = self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, filterPredicate: predicate, count: 20, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        XCTAssertEqual(self.ids(try XCTUnwrap(recorder.waitForValues(count: 1).last)), [self.visible])
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([self.message(self.hidden, 2)], location: .Random)
        }
        XCTAssertFalse(self.ids(try XCTUnwrap(recorder.values.last)).contains(self.hidden))
    }

    func testHiddenPeersAndMessagesAreRemovedFromLocalSearch() {
        let before = self.fixture.transaction { $0.searchMessages(peerId: self.hidden, query: "needle", tags: nil).count }
        XCTAssertEqual(before, 1)
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([self.hidden]) }
        XCTAssertEqual(self.fixture.transaction { $0.searchMessages(peerId: self.hidden, query: "needle", tags: nil).count }, 0)
        XCTAssertEqual(self.fixture.transaction { $0.searchPeers(query: "Hidden", predicate: nil).count }, 0)
        XCTAssertEqual(self.fixture.transaction { $0.searchPeers(query: "Visible", predicate: nil).count }, 1)
    }

    func testPrivacyMaskDoesNotRemoveAnotherOwnersTemporaryHide() throws {
        let index = try XCTUnwrap(self.fixture.transaction { $0.addChatHidden(peerId: self.hidden) })
        self.fixture.transaction { transaction in
            transaction.setPrivacyHiddenChatIds([self.hidden, self.visible])
            transaction.setPrivacyHiddenChatIds([])
        }
        XCTAssertEqual(self.fixture.transaction { $0.isChatHidden(self.hidden) }, true)
        XCTAssertEqual(self.fixture.transaction { $0.isChatHidden(self.visible) }, false)
        self.fixture.transaction { $0.removeChatHidden(peerId: self.hidden, index: index) }
        XCTAssertEqual(self.fixture.transaction { $0.isChatHidden(self.hidden) }, false)
    }

    func testUnreadTotalsFollowMaskWithoutMarkingHiddenChatsRead() throws {
        self.fixture.transaction { transaction in
            transaction.resetIncomingReadStates([self.hidden: [PostboxFixture.messageNamespace: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 3, count: 3, markedUnread: false)]])
        }
        let recorder = self.fixture.observe(.unreadCounts(items: [.total(nil)]), as: UnreadMessageCountsView.self)
        func count(_ view: UnreadMessageCountsView) -> Int32 {
            for entry in view.entries {
                if case let .total(_, state) = entry { return state.count(for: .raw, in: .messages, with: self.tag) }
            }
            return -1
        }
        XCTAssertEqual(count(try XCTUnwrap(recorder.waitForValues(count: 1).last)), 3)
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([self.hidden]) }
        XCTAssertEqual(count(try XCTUnwrap(recorder.waitForValues(count: 2).last)), 0)
        self.fixture.transaction { $0.setPrivacyHiddenChatIds([]) }
        XCTAssertEqual(count(try XCTUnwrap(recorder.waitForValues(count: 3).last)), 3)
    }
}
