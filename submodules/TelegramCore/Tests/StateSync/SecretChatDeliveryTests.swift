import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// Exercise the real encrypted and decrypted operation logs across separate Postbox transactions.
final class SecretChatDeliveryTests: StateSyncTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
    private let oldKey = SecretChatKey(fingerprint: 11, key: MemoryBuffer(data: Data(repeating: 1, count: 256)), validity: .indefinite, useCount: 0)
    private let nextKey = SecretChatKey(fingerprint: 22, key: MemoryBuffer(data: Data(repeating: 2, count: 256)), validity: .indefinite, useCount: 0)
    private var localRole: SecretChatRole = .participant

    private func seedChat(role: SecretChatRole = .participant) {
        self.localRole = role
        let user = self.seedUserChat(200)
        self.fixture.seedPeers([TelegramSecretChat(id: self.chatId, creationDate: self.baseDate, regularPeerId: user, accessHash: 1, role: role, embeddedState: .active, messageAutoremoveTimeout: nil)])
        let sequence = SecretChatSequenceBasedLayerState(
            layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144, locallyRequestedLayer: 144, remotelyRequestedLayer: 144),
            rekeyState: SecretChatRekeySessionState(id: 7, data: .accepted(key: self.nextKey.key, keyFingerprint: self.nextKey.fingerprint)),
            baseIncomingOperationIndex: 3, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: 100
        )
        let state = SecretChatState(role: role, embeddedState: .sequenceBasedLayer(sequence), keychain: SecretChatKeychain(keys: [self.oldKey]), keyFingerprint: nil, messageAutoremoveTimeout: nil)
        self.fixture.transaction { transaction in
            transaction.setPeerChatState(self.chatId, state: state)
        }
    }

    private func receive(_ index: Int32, key: SecretChatKey, action: SecretApi144.DecryptedMessageAction? = nil, corrupt: Bool = false) -> [String] {
        let payload = Buffer()
        let body: SecretApi144.DecryptedMessage
        if let action {
            body = .decryptedMessageService(randomId: Int64(index), action: action)
        } else {
            body = .decryptedMessage(flags: 0, randomId: Int64(index), ttl: 0, message: String(index), media: nil, entities: nil, viaBotName: nil, replyToRandomId: nil, groupedId: nil)
        }
        let sender: SecretChatRole = self.localRole == .participant ? .creator : .participant
        let parity: Int32 = sender == .creator ? 1 : 0
        SecretApi144.DecryptedMessageLayer.decryptedMessageLayer(randomBytes: Buffer(data: Data(repeating: 5, count: 15)), layer: 144, inSeqNo: 1 - parity, outSeqNo: index * 2 + parity, message: body).serialize(payload, true)
        var bytes = encryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: .v2(role: sender)), data: MemoryBuffer(payload))
        if corrupt {
            bytes[24] ^= 1
        }
        let operation = SecretChatIncomingEncryptedOperation(peerId: self.chatId, globallyUniqueId: Int64(index), timestamp: self.baseDate + index, type: action == nil ? .message : .service, keyFingerprint: key.fingerprint, contents: MemoryBuffer(data: bytes), mediaFileReference: nil)
        return self.fixture.transaction { transaction -> [String] in
            transaction.operationLogAddEntry(peerId: self.chatId, tag: OperationLogTags.SecretIncomingEncrypted, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: operation)
            var messages: [String] = []
            // As in ReplayContext.processAddedSecretMessages, retry pending ciphertext after a key change.
            while true {
                let before = (transaction.getPeerChatState(self.chatId) as? SecretChatState)?.keychain
                if processSecretChatIncomingEncryptedOperations(transaction: transaction, peerId: self.chatId) {
                    let result = processSecretChatIncomingDecryptedOperations(encryptionProvider: UnusedEncryptionProvider(), mediaBox: self.fixture.postbox.mediaBox, transaction: transaction, peerId: self.chatId)
                    messages.append(contentsOf: result.addedMessages.map { $0.text })
                }
                if (transaction.getPeerChatState(self.chatId) as? SecretChatState)?.keychain == before {
                    return messages
                }
            }
        } ?? []
    }

    private var commit: SecretApi144.DecryptedMessageAction {
        return .decryptedMessageActionCommitKey(exchangeId: 7, keyFingerprint: self.nextKey.fingerprint)
    }

    func testLostCommitRequestsGapThenDrainsInOrder() {
        self.seedChat()
        XCTAssertEqual(self.receive(102, key: self.nextKey), [])
        self.fixture.transaction { transaction in
            var resends: [Int32] = []
            transaction.operationLogEnumerateEntries(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing) { entry in
                if let op = entry.contents as? SecretChatOutgoingOperation, case let .resendOperations(_, _, from, to) = op.contents {
                    resends += [from, to]
                }
                return true
            }
            XCTAssertEqual(resends, [203, 203])
        }
        XCTAssertEqual(self.receive(101, key: self.oldKey, action: self.commit), ["102"])
        XCTAssertEqual(self.receive(103, key: self.nextKey), ["103"])
        XCTAssertEqual(self.receive(102, key: self.nextKey), [])
    }

    func testOrdinaryCommitStillWorks() {
        self.seedChat()
        XCTAssertEqual(self.receive(101, key: self.oldKey, action: self.commit), [])
        XCTAssertEqual(self.receive(102, key: self.nextKey), ["102"])
    }

    func testCreatorRecoversMultipleQueuedPacketsAndAcknowledgesOnlyOnce() {
        self.seedChat(role: .creator)
        XCTAssertEqual(self.receive(103, key: self.nextKey), [])
        XCTAssertEqual(self.receive(102, key: self.nextKey), [])
        XCTAssertEqual(self.receive(101, key: self.oldKey, action: self.commit), ["102", "103"])
        self.fixture.transaction { transaction in
            var acknowledgements = 0
            transaction.operationLogEnumerateEntries(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing) { entry in
                if let op = entry.contents as? SecretChatOutgoingOperation, case .noop = op.contents {
                    acknowledgements += 1
                }
                return true
            }
            XCTAssertEqual(acknowledgements, 1)
            let state = transaction.getPeerChatState(self.chatId) as? SecretChatState
            XCTAssertEqual(state?.keychain.latestKey(validForSequenceBasedCanonicalIndex: 0)?.fingerprint, self.nextKey.fingerprint)
        }
    }

    func testTransientCommitFailureRetriesSameRequestBeforeFollowingMessage() {
        self.seedChat()
        self.fixture.transaction { transaction in
            let commit = SecretChatOutgoingOperationContents.pfsCommitKey(layer: .layer144, actionGloballyUniqueId: 30, rekeySessionId: 7, keyFingerprint: self.nextKey.fingerprint)
            for contents in [commit, .noop(layer: .layer144, actionGloballyUniqueId: 31)] {
                let op = SecretChatOutgoingOperation(contents: contents, mutable: true, delivered: false)
                transaction.operationLogAddEntry(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: op)
            }
        }
        let name = "messages.sendEncryptedService"
        let sent = Api.messages.SentEncryptedMessage.sentEncryptedMessage(.init(date: self.baseDate))
        self.server.on(name, .error(code: 500, text: "MSG_WAIT_FAILED"))
        self.server.on(name, .result(sent))
        self.server.on(name, .result(sent))
        let done = self.expectation(description: "outgoing operations drained")
        let disposable = managedSecretChatOutgoingOperations(auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, mode: .standaloneComplete(peerId: self.chatId)).start(completed: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10)
        disposable.dispose()
        let requests = self.server.requests.filter { $0.name == name }
        XCTAssertEqual(requests.count, 3)
        if requests.count == 3 {
            XCTAssertEqual(requests[0].payload, requests[1].payload)
            XCTAssertNotEqual(requests[1].payload, requests[2].payload)
        }
    }

    func testReplayedResendForPrunedEntryDoesNotBlockNewMessages() {
        self.seedChat()
        // The peer has already acknowledged outgoing index zero. A duplicate request for
        // it belongs to the processed prefix and must never get to the resend handler.
        self.fixture.transaction { transaction in
            let op = SecretChatOutgoingOperation(contents: .noop(layer: .layer144, actionGloballyUniqueId: 42), mutable: false, delivered: true)
            transaction.operationLogAddEntry(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: op)
            transaction.operationLogRemoveEntries(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing, withTagLocalIndicesEqualToOrLowerThan: 0)
        }
        XCTAssertEqual(self.receive(99, key: self.oldKey, action: .decryptedMessageActionResend(startSeqNo: 0, endSeqNo: 0)), [])
        XCTAssertEqual(self.receive(101, key: self.oldKey), ["101"])
        XCTAssertEqual(self.receive(102, key: self.oldKey), ["102"])
    }

    func testFreshResendStillRequeuesCommitAcrossAnIncomingGap() {
        self.seedChat()
        self.fixture.transaction { transaction in
            let commit = SecretChatOutgoingOperationContents.pfsCommitKey(layer: .layer144, actionGloballyUniqueId: 30, rekeySessionId: 7, keyFingerprint: self.nextKey.fingerprint)
            let op = SecretChatOutgoingOperation(contents: commit, mutable: false, delivered: true)
            transaction.operationLogAddEntry(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: op)
        }
        XCTAssertEqual(self.receive(102, key: self.oldKey, action: .decryptedMessageActionResend(startSeqNo: 0, endSeqNo: 0)), [])
        self.fixture.transaction { transaction in
            var requeued = false
            transaction.operationLogEnumerateEntries(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing) { entry in
                if entry.tagLocalIndex == 0, let op = entry.contents as? SecretChatOutgoingOperation, case .pfsCommitKey = op.contents {
                    requeued = entry.mergedIndex != nil && op.delivered
                }
                return true
            }
            XCTAssertTrue(requeued)
        }
        XCTAssertEqual(self.receive(101, key: self.oldKey), ["101"])
        XCTAssertEqual(self.receive(103, key: self.oldKey), ["103"])
    }

    func testOldSequenceCannotActivateAcceptedKey() {
        self.seedChat()
        XCTAssertEqual(self.receive(99, key: self.nextKey), [])
        self.fixture.transaction { transaction in
            let state = transaction.getPeerChatState(self.chatId) as? SecretChatState
            XCTAssertEqual(state?.keychain.keys, [self.oldKey])
        }
    }

    func testCorruptPacketCannotActivateAcceptedKey() {
        self.seedChat()
        XCTAssertEqual(self.receive(102, key: self.nextKey, corrupt: true), [])
        self.fixture.transaction { transaction in
            let state = transaction.getPeerChatState(self.chatId) as? SecretChatState
            XCTAssertEqual(state?.keychain.keys, [self.oldKey])
            XCTAssertEqual(transaction.operationLogGetNextEntryLocalIndex(peerId: self.chatId, tag: OperationLogTags.SecretOutgoing), 0)
        }
    }
}
