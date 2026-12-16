import Foundation
import Postbox
import SwiftSignalKit

/// Apply the same visibility policy to live chat-list windows, archives and
/// local searches. This changes no persisted chat inclusion or synchronization.
func applySecretChatPasscodeVisibility(transaction: Transaction, accountPeerId: PeerId, including peerId: PeerId? = nil) {
    let snapshot = try? SecretChatPasscodeSessionContext.snapshot()
    var ids = Set(transaction.chatListGetAllPeerIds().filter { $0.namespace == Namespaces.Peer.SecretChat })
    if let peerId { ids.insert(peerId) }
    if let snapshot {
        for chat in snapshot.knownChats where chat.accountId == accountPeerId.toInt64() {
            ids.insert(PeerId(chat.peerId))
        }
    }
    let hidden = ids.filter { id in
        guard let snapshot else { return true }
        return !snapshot.canAccess(SecretChatPasscodeSessionContext.chat(accountPeerId: accountPeerId, peerId: id))
    }
    transaction.setPrivacyHiddenChatIds(Set(hidden), isPeerVisible: { id in
        guard id.namespace == Namespaces.Peer.SecretChat else { return true }
        guard let snapshot else { return false }
        return snapshot.canAccess(SecretChatPasscodeSessionContext.chat(accountPeerId: accountPeerId, peerId: id))
    })
}

final class AccountSecretChatPasscodeSessions {
    private let account: Account
    private let disposables = DisposableSet()
    private let operations = DisposableSet()

    init(account: Account) {
        self.account = account
        self.disposables.add(SecretChatPasscodeSessionContext.registerRefresher { [weak self] completion in
            guard let self else { completion(); return }
            self.refresh(completion: completion)
        })
        self.disposables.add(SecretChatPasscodeSessionContext.changes.start(next: { [weak self] in
            self?.refresh(completion: {})
        }))
    }

    private func refresh(completion: @escaping () -> Void) {
        let account = self.account
        self.operations.add(account.postbox.transaction { transaction -> [SecretChatPasscodeSessions.Chat] in
            applySecretChatPasscodeVisibility(transaction: transaction, accountPeerId: account.peerId)
            let pending = ((try? SecretChatPasscodeSessionContext.snapshot())?.pendingTerminations ?? []).filter {
                $0.accountId == account.peerId.toInt64()
            }
            for chat in pending {
                // The standard removal path commits remote termination work to
                // the Postbox operation log before its Keychain ticket is acked.
                _internal_removePeerChat(account: account, transaction: transaction, mediaBox: account.postbox.mediaBox, peerId: PeerId(chat.peerId), reportChatSpam: false, deleteGloballyIfPossible: true)
            }
            return pending
        }.start(next: { pending in
            if !pending.isEmpty {
                try? SecretChatPasscodeSessionContext.update { state in
                    for chat in pending { state.acknowledgeTermination(chat) }
                }
            }
        }, completed: { [self] in
            completion()
            withExtendedLifetime(self) {}
        }))
    }

    deinit {
        self.disposables.dispose()
        self.operations.dispose()
    }
}
