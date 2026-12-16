import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import AccountContext

private struct ChatSettingsEntry: ItemListNodeEntry {
    let index: Int32
    let selected: Bool
    var section: ItemListSectionId { 0 }
    var stableId: Int32 { self.index }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.index < rhs.index }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let select = arguments as! (Bool) -> Void
        switch self.index {
        case 0:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: "SEND BUTTON", sectionId: self.section)
        case 1, 2:
            let keyboard = self.index == 1
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: keyboard ? "In Keyboard" : "Standalone", style: .right, checked: self.selected, zeroSeparatorInsets: false, sectionId: self.section, action: { select(keyboard) })
        default:
            return ItemListTextItem(presentationData: presentationData, text: .plain("In Keyboard replaces the keyboard’s Return key with Send. Standalone keeps a separate Send button and uses Return for a new line. A separate button remains available when the keyboard is closed, in the emoji panel, and for editing or forwarding messages."), sectionId: self.section)
        }
    }
}

public func chatSettingsController(context: AccountContext) -> ViewController {
    let select: (Bool) -> Void = { value in
        let _ = updateChatSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSendFromKeyboard(value) }).startStandalone()
    }
    let signal = combineLatest(context.sharedContext.presentationData, context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.chatSettings]))
    |> deliverOnMainQueue
    |> map { presentation, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.chatSettings]?.get(ChatSettings.self) ?? .defaultSettings
        let data = ItemListPresentationData(presentation)
        let entries: [ChatSettingsEntry] = [
            .init(index: 0, selected: false),
            .init(index: 1, selected: settings.sendFromKeyboard),
            .init(index: 2, selected: !settings.sendFromKeyboard),
            .init(index: 3, selected: false)
        ]
        return (ItemListControllerState(presentationData: data, title: .text("Chat"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentation.strings.Common_Back)), (ItemListNodeState(presentationData: data, entries: entries, style: .blocks, animateChanges: false), select))
    }
    return ItemListController(context: context, state: signal)
}
