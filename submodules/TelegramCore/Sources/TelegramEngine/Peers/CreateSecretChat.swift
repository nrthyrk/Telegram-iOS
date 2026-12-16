import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

public enum CreateSecretChatError {
    case generic
    case limitExceeded
    case premiumRequired(EnginePeer)
}

func _internal_createSecretChat(account: Account, peerId: PeerId) -> Signal<PeerId, CreateSecretChatError> {
    guard let owner = try? SecretChatPasscodeSessionContext.snapshot().activeSessionId else { return .fail(.generic) }
    return account.postbox.transaction { transaction -> Signal<PeerId, CreateSecretChatError> in
        if let peer = transaction.getPeer(peerId), let inputUser = apiInputUser(peer) {
            return validatedEncryptionConfig(postbox: account.postbox, network: account.network)
                |> mapError { _ -> CreateSecretChatError in }
                |> mapToSignal { config -> Signal<PeerId, CreateSecretChatError> in
                    let aBytes = malloc(256)!
                    let _ = SecRandomCopyBytes(nil, 256, aBytes.assumingMemoryBound(to: UInt8.self))
                    let a = MemoryBuffer(memory: aBytes, capacity: 256, length: 256, freeWhenDone: true)
                    
                    var gValue: Int32 = config.g.byteSwapped
                    let g = Data(bytes: &gValue, count: 4)
                    let p = config.p.makeData()
                    
                    let aData = a.makeData()
                    let ga = MTExp(account.network.encryptionProvider, g, aData, p)!
                    
                    if !MTCheckIsSafeGAOrB(account.network.encryptionProvider, ga, p) {
                        return .fail(.generic)
                    }
                    
                    return account.network.request(Api.functions.messages.requestEncryption(userId: inputUser, randomId: Int32(bitPattern: arc4random()), gA: Buffer(data: ga)), automaticFloodWait: false)
                        |> mapError { error -> CreateSecretChatError in
                            if error.errorDescription.hasPrefix("FLOOD_WAIT_") {
                                return .limitExceeded
                            } else if error.errorDescription.hasPrefix("PRIVACY_PREMIUM_REQUIRED") {
                                return .premiumRequired(.init(peer))
                            } else {
                                return .generic
                            }
                        }
                        |> mapToSignal { result -> Signal<PeerId, CreateSecretChatError> in
                            return account.postbox.transaction { transaction -> PeerId? in
                                var bound = true
                                do {
                                    try SecretChatPasscodeSessionContext.update { state in
                                        try state.bindNewChat(SecretChatPasscodeSessionContext.chat(accountPeerId: account.peerId, peerId: result.peerId), to: owner)
                                    }
                                } catch { bound = false }
                                updateSecretChat(encryptionProvider: account.network.encryptionProvider, accountPeerId: account.peerId, transaction: transaction, mediaBox: account.postbox.mediaBox, chat: result, requestData: SecretChatRequestData(g: config.g, p: config.p, a: a), bindPasscodeSession: false)
                                if !bound {
                                    // The initiating decoy may have been deleted while
                                    // the request was in flight. Never reassign to main.
                                    _internal_removePeerChat(account: account, transaction: transaction, mediaBox: account.postbox.mediaBox, peerId: result.peerId, reportChatSpam: false, deleteGloballyIfPossible: true)
                                }
                                applySecretChatPasscodeVisibility(transaction: transaction, accountPeerId: account.peerId, including: result.peerId)
                                return bound ? result.peerId : nil
                            } |> mapError { _ -> CreateSecretChatError in }
                            |> mapToSignal { id -> Signal<PeerId, CreateSecretChatError> in
                                guard let id else { return .fail(.generic) }
                                return .single(id)
                            }
                        }
                }
        } else {
            return .fail(.generic)
        }
    } |> mapError { _ -> CreateSecretChatError in } |> switchToLatest
}
