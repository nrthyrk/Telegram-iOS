import Foundation
import Postbox
import MtProtoKit

import EncryptionProvider

private let keyUseCountThreshold: Int32 = 100

func secretChatInitiateRekeySessionIfNeeded(transaction: Transaction, peerId: PeerId, state: SecretChatState) -> SecretChatState {
    switch state.embeddedState {
        case let .sequenceBasedLayer(sequenceState):
            if let _ = sequenceState.rekeyState {
                return state
            }
            let tagLocalIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
            let canonicalIndex = sequenceState.canonicalOutgoingOperationIndex(tagLocalIndex)
            if let key = state.keychain.latestKey(validForSequenceBasedCanonicalIndex: canonicalIndex), key.useCount >= keyUseCountThreshold {
                let sessionId = Int64.random(in: Int64.min ... Int64.max)
                let aBytes = malloc(256)!
                let _ = SecRandomCopyBytes(nil, 256, aBytes.assumingMemoryBound(to: UInt8.self))
                let a = MemoryBuffer(memory: aBytes, capacity: 256, length: 256, freeWhenDone: true)
                
                transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsRequestKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: sessionId, a: a), mutable: true, delivered: false))
                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(SecretChatRekeySessionState(id: sessionId, data: .requesting))))
            }
        default:
            break
    }
    return state
}

/// The peer can confirm its switch explicitly (CommitKey) or implicitly, with an authenticated
/// envelope under the accepted key. Both paths must pick the same outgoing boundary and send
/// exactly one acknowledgement. The old key still has to decrypt a delayed commit.
func secretChatCommitAcceptedKey(transaction: Transaction, peerId: PeerId, state: SecretChatState, sessionId: Int64, fingerprint: Int64) -> SecretChatState {
    guard case let .sequenceBasedLayer(sequence) = state.embeddedState,
          let session = sequence.rekeyState, session.id == sessionId,
          case let .accepted(key, expected) = session.data, expected == fingerprint else {
        return state
    }
    let next = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
    let boundary = sequence.canonicalOutgoingOperationIndex(next)
    let keychain = state.keychain.withUpdatedKey(fingerprint: fingerprint) { _ in
        return SecretChatKey(fingerprint: fingerprint, key: key, validity: .sequenceBasedIndexRange(fromCanonicalIndex: boundary), useCount: 0)
    }
    let noop = SecretChatOutgoingOperationContents.noop(layer: sequence.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max))
    transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: noop, mutable: true, delivered: false))
    return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequence.withUpdatedRekeyState(nil))).withUpdatedKeychain(keychain)
}

func secretChatAdvanceRekeySessionIfNeeded(encryptionProvider: EncryptionProvider, transaction: Transaction, peerId: PeerId, state: SecretChatState, action: SecretChatRekeyServiceAction) -> SecretChatState {
    switch state.embeddedState {
    case let .sequenceBasedLayer(sequenceState):
        switch action {
        case let .pfsAbortSession(rekeySessionId):
            if let rekeySession = sequenceState.rekeyState, rekeySession.id == rekeySessionId {
                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil)))
            }
        case let .pfsAcceptKey(rekeySessionId, gB, remoteKeyFingerprint):
            if let rekeySession = sequenceState.rekeyState, rekeySession.id == rekeySessionId {
                switch rekeySession.data {
                    case let .requested(a, config):
                        //var gValue: Int32 = config.g.byteSwapped
                        let p = config.p.makeData()
                        
                        let aData = a.makeData()
                        if !MTCheckIsSafeGAOrB(encryptionProvider, gB.makeData(), p) {
                            return state.withUpdatedEmbeddedState(.terminated)
                        }
                        
                        var key = MTExp(encryptionProvider, gB.makeData(), aData, p)!
                        
                        if key.count > 256 {
                            key.count = 256
                        } else  {
                            while key.count < 256 {
                                key.insert(0, at: 0)
                            }
                        }
                        
                        let keyHash = MTSha1(key)
                        
                        var keyFingerprint: Int64 = 0
                        keyHash.withUnsafeBytes { rawBytes -> Void in
                            let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)

                            memcpy(&keyFingerprint, bytes.advanced(by: keyHash.count - 8), 8)
                        }
                        
                        if remoteKeyFingerprint != keyFingerprint {
                            Logger.shared.log("SecretChat", "peerId \(peerId) rekey session \(rekeySession.id) key fingerprint mismatch, aborting session")
                            transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsAbortSession(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id), mutable: true, delivered: false))
                            return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil)))
                        }
                        
                        transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsCommitKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id, keyFingerprint: keyFingerprint), mutable: true, delivered: false))
                        
                        let keyValidityOperationIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
                        let keyValidityOperationCanonicalIndex = sequenceState.canonicalOutgoingOperationIndex(keyValidityOperationIndex)
                        
                        return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil))).withUpdatedKeychain(state.keychain.withUpdatedKey(fingerprint: keyFingerprint, { _ in
                            return SecretChatKey(fingerprint: keyFingerprint, key: MemoryBuffer(data: key), validity: .sequenceBasedIndexRange(fromCanonicalIndex: keyValidityOperationCanonicalIndex), useCount: 0)
                        }))
                    default:
                        assertionFailure()
                        break
                }
            }
        case let .pfsCommitKey(rekeySessionId, keyFingerprint):
            return secretChatCommitAcceptedKey(transaction: transaction, peerId: peerId, state: state, sessionId: rekeySessionId, fingerprint: keyFingerprint)
        case let .pfsRequestKey(rekeySessionId, gA):
            var acceptSession = true
            if let rekeySession = sequenceState.rekeyState {
                switch rekeySession.data {
                    case .requesting, .requested:
                        if rekeySessionId < rekeySession.id {
                            transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsAbortSession(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id), mutable: true, delivered: false))
                        } else {
                            acceptSession = false
                        }
                    case .accepting, .accepted:
                        // Once accepted, we must remain able to receive this exchange's commit.
                        acceptSession = false
                }
            }
            
            if acceptSession {
                let bBytes = malloc(256)!
                let _ = SecRandomCopyBytes(nil, 256, bBytes.assumingMemoryBound(to: UInt8.self))
                let b = MemoryBuffer(memory: bBytes, capacity: 256, length: 256, freeWhenDone: true)
                
                let rekeySession = SecretChatRekeySessionState(id: rekeySessionId, data: .accepting)
                
                transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsAcceptKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id, gA: gA, b: b), mutable: true, delivered: false))
                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(rekeySession)))
            }
        }
    default:
        break
    }
    return state
}
