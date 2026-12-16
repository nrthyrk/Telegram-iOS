import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import AccountContext
import PasscodeCore
import PasscodeUI

private struct DecoyPasscodeScreenState: Equatable {
    var sessions: [SecretChatPasscodeSessions.Session] = []
    var ready = false
    var busy = false
}

private final class DecoyPasscodeSettingsModel {
    let context: AccountContext
    let ownerId: String
    let lifetime: PasscodeSettingsSessionState
    weak var controller: ViewController?
    private weak var alert: UIAlertController?
    private let disposables = DisposableSet()
    private(set) var state = DecoyPasscodeScreenState()
    let statePromise = ValuePromise(DecoyPasscodeScreenState(), ignoreRepeated: true)

    init(context: AccountContext, session: PasscodeSession?) {
        self.context = context
        self.ownerId = session?.secretChatSessionId ?? ((try? SecretChatPasscodeSessionContext.snapshot())?.activeSessionId ?? "main")
        self.lifetime = PasscodeSettingsSessionState(session: session.flatMap { try? PasscodeCredentialStore.shared.retainApplicationSettingsSession($0) })
        self.disposables.add((SecretChatPasscodeSessionContext.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.refresh() }))
        self.disposables.add((combineLatest(context.sharedContext.applicationBindings.applicationInForeground, context.sharedContext.appLockContext.isPasscodeLocked, context.sharedContext.activeAccountContexts |> map { primary, _, _ in primary?.account.id == context.account.id }) |> deliverOnMainQueue).start(next: { [weak self] foreground, locked, current in
            guard let self else { return }
            self.lifetime.updateEnvironment(foreground: foreground, locked: locked, currentAccount: current)
            if !foreground || locked || !current {
                self.alert?.textFields?.forEach { $0.text = nil }
                self.alert?.dismiss(animated: false)
                self.state.busy = false
                self.statePromise.set(self.state)
            }
        }))
    }

    func close() {
        self.alert?.textFields?.forEach { $0.text = nil }
        self.alert?.dismiss(animated: false)
        self.disposables.dispose()
        self.lifetime.close()
    }

    func refresh() {
        do {
            let snapshot = try SecretChatPasscodeSessionContext.snapshot()
            guard snapshot.activeSessionId == self.ownerId else { self.close(); return }
            self.state.sessions = try snapshot.descendants(of: self.ownerId)
            self.state.ready = true
        } catch { self.state.ready = false }
        self.statePromise.set(self.state)
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "Passcode", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_OK, style: .default))
        self.alert = alert
        self.context.sharedContext.applicationBindings.presentNativeController(alert)
    }

    private func begin() -> (PasscodeSession, UInt64)? {
        guard self.state.ready, let session = self.lifetime.session, session.isValid,
              session.secretChatSessionId == self.ownerId else {
            self.showError("Reopen Passcode settings to authenticate again.")
            return nil
        }
        guard let operation = self.lifetime.beginOperation() else { return nil }
        self.state.busy = true
        self.statePromise.set(self.state)
        return (session, operation)
    }

    private func finish(_ operation: UInt64, error: Error? = nil) {
        let accepted = self.lifetime.accepts(operation: operation)
        self.lifetime.finish(operation: operation)
        self.state.busy = self.lifetime.isUpdating
        // The committed tree is authoritative even when the screen's operation
        // was cancelled while its storage transaction was already completing.
        self.refresh()
        guard accepted else { return }
        if let error {
            if let passcodeError = error as? PasscodeError, case let .cooldown(seconds) = passcodeError {
                self.showError("Too many attempts. Try again in \(seconds) seconds.")
            } else {
                self.showError("Could not update decoy passcodes. Use a unique passcode of the same type and length as the main passcode, or reopen settings to authenticate again.")
            }
        }
    }

    func add() {
        guard let (session, operation) = self.begin() else { return }
        let kind: PasscodeKind
        do {
            guard let reference = try PasscodeCredentialStore.shared.protectionSettings().passcode else { throw PasscodeError.authenticationRequired }
            kind = reference.kind
        } catch { self.finish(operation, error: error); return }
        let message: String
        switch kind {
        case .digits4: message = "Choose a unique 4-digit passcode."
        case .digits6: message = "Choose a unique 6-digit passcode."
        case .alphanumeric: message = "Choose a unique password."
        }
        let alert = UIAlertController(title: "Add Decoy Passcode", message: message, preferredStyle: .alert)
        alert.addTextField { field in field.placeholder = "Name"; field.autocorrectionType = .no }
        for placeholder in ["Passcode", "Confirm Passcode"] {
            alert.addTextField { field in
                field.placeholder = placeholder
                field.isSecureTextEntry = true
                field.keyboardType = kind == .alphanumeric ? .default : .numberPad
                field.autocorrectionType = .no
                field.spellCheckingType = .no
            }
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: { [weak self] _ in self?.finish(operation) }))
        alert.addAction(UIAlertAction(title: "Add", style: .default, handler: { [weak self, weak alert] _ in
            guard let self, self.lifetime.accepts(operation: operation), let fields = alert?.textFields else { return }
            let code = fields[1].text ?? ""
            let confirmed = fields[2].text ?? ""
            let name = String((fields[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            for field in fields { field.text = nil }
            guard !code.isEmpty, code == confirmed else { self.finish(operation, error: PasscodeError.invalidCode); return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = Result {
                    try PasscodeCredentialStore.shared.addDecoyPasscode(code, session: session) { data, id in
                        var tree = try SecretChatPasscodeSessionContext.decode(data)
                        guard tree.activeSessionId == session.secretChatSessionId else { throw PasscodeError.staleAuthorization }
                        try tree.addDecoy(id: id, name: name.isEmpty ? nil : name)
                        return try SecretChatPasscodeSessionContext.encode(tree)
                    }
                }
                DispatchQueue.main.async {
                    SecretChatPasscodeSessionContext.notifyUpdated()
                    switch result {
                    case .success: self?.finish(operation)
                    case let .failure(error): self?.finish(operation, error: error)
                    }
                }
            }
        }))
        self.alert = alert
        self.context.sharedContext.applicationBindings.presentNativeController(alert)
    }

    func delete(_ id: String) {
        guard let (session, operation) = self.begin() else { return }
        let alert = UIAlertController(title: "Delete Decoy Passcode?", message: "This also deletes every passcode created beneath it and terminates all of their secret chats for both participants. Remote deletion will be sent when connected.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: { [weak self] _ in self?.finish(operation) }))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive, handler: { [weak self] _ in
            guard let self, self.lifetime.accepts(operation: operation) else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = Result {
                    try PasscodeCredentialStore.shared.removeDecoyPasscode(id, session: session) { data, removed in
                        var tree = try SecretChatPasscodeSessionContext.decode(data)
                        guard tree.activeSessionId == session.secretChatSessionId else { throw PasscodeError.staleAuthorization }
                        guard try tree.deleteDecoy(id) == removed else { throw PasscodeError.corrupted }
                        return try SecretChatPasscodeSessionContext.encode(tree)
                    }
                }
                DispatchQueue.main.async {
                    SecretChatPasscodeSessionContext.notifyUpdated()
                    switch result {
                    case .success: self?.finish(operation)
                    case let .failure(error): self?.finish(operation, error: error)
                    }
                }
            }
        }))
        self.alert = alert
        self.context.sharedContext.applicationBindings.presentNativeController(alert)
    }

    deinit { self.close() }
}

private enum DecoyPasscodeEntryId: Hashable {
    case add
    case session(String)
    case info
}

private struct DecoyPasscodeEntry: ItemListNodeEntry {
    let index: Int32
    let title: String
    let id: String?
    let info: Bool
    let enabled: Bool
    var section: ItemListSectionId { 0 }
    var stableId: DecoyPasscodeEntryId {
        if self.info { return .info }
        if let id = self.id { return .session(id) }
        return .add
    }
    static func <(lhs: Self, rhs: Self) -> Bool { lhs.index < rhs.index }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let model = arguments as! DecoyPasscodeSettingsModel
        if self.info { return ItemListTextItem(presentationData: presentationData, text: .plain(self.title), sectionId: self.section) }
        return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: self.title, kind: self.id == nil ? .generic : .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: { [weak model] in
            guard self.enabled, let model else { return }
            if let id = self.id { model.delete(id) } else { model.add() }
        })
    }
}

private final class DecoyPasscodeListController: ItemListController {
    var model: DecoyPasscodeSettingsModel?
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.model?.refresh()
    }
    override func viewWillLeaveNavigation() {
        super.viewWillLeaveNavigation()
        if let navigation = self.navigationController as? NavigationController, !navigation.viewControllers.contains(where: { $0 === self }) { self.model?.close() }
    }
}

func decoyPasscodeSettingsController(context: AccountContext, session: PasscodeSession?) -> ViewController {
    let model = DecoyPasscodeSettingsModel(context: context, session: session)
    let signal = combineLatest(context.sharedContext.presentationData, model.statePromise.get())
    |> map { presentation, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [DecoyPasscodeEntry] = [.init(index: 0, title: "Add Decoy Passcode", id: nil, info: false, enabled: state.ready && !state.busy)]
        for (index, session) in state.sessions.enumerated() {
            let title = session.name ?? "Passcode \(session.id.prefix(6))"
            let parents = Dictionary(uniqueKeysWithValues: state.sessions.map { ($0.id, $0.parentId) })
            var depth = 0
            var parent = session.parentId
            while parent != model.ownerId, let next = parents[parent] {
                depth += 1
                parent = next
            }
            entries.append(.init(index: Int32(index + 1), title: String(repeating: "↳ ", count: depth) + "Delete \(title)", id: session.id, info: false, enabled: !state.busy))
        }
        entries.append(.init(index: Int32(entries.count), title: "Each passcode sees only its own secret chats. Deleting a passcode also deletes its nested passcodes and terminates their secret chats for both participants.", id: nil, info: true, enabled: false))
        let data = ItemListPresentationData(presentation)
        return (ItemListControllerState(presentationData: data, title: .text("Decoy Passcodes"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentation.strings.Common_Back), animateChanges: false), (ItemListNodeState(presentationData: data, entries: entries, style: .blocks, emptyStateItem: nil, animateChanges: false), model))
    }
    let controller = DecoyPasscodeListController(context: context, state: signal)
    controller.model = model
    model.controller = controller
    return controller
}

func passcodeRemovalAllowed(context: AccountContext) -> Bool {
    let message: String
    do {
        let state = try SecretChatPasscodeSessionContext.snapshot()
        if state.sessions.isEmpty { return true }
        message = "Delete all decoy passcodes before turning off the main passcode."
    } catch { message = "Passcode settings are unavailable. Try again after unlocking the device." }
    let alert = UIAlertController(title: "Passcode", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: context.sharedContext.currentPresentationData.with { $0 }.strings.Common_OK, style: .default))
    context.sharedContext.applicationBindings.presentNativeController(alert)
    return false
}
