import Foundation
import TelegramCore
import SwiftSignalKit

public struct ChatSettings: Codable, Equatable {
    public let sendWithCmdEnter: Bool
    public let sendFromKeyboard: Bool
    
    public static var defaultSettings: ChatSettings {
        return ChatSettings(sendWithCmdEnter: false)
    }
    
    public init(sendWithCmdEnter: Bool, sendFromKeyboard: Bool = true) {
        self.sendFromKeyboard = sendFromKeyboard
        self.sendWithCmdEnter = sendWithCmdEnter
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.sendWithCmdEnter = (try container.decodeIfPresent(Int32.self, forKey: "sendWithCmdEnter") ?? 0) != 0
        self.sendFromKeyboard = try container.decodeIfPresent(Bool.self, forKey: "sendFromKeyboard") ?? true
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode((self.sendWithCmdEnter ? 1 : 0) as Int32, forKey: "sendWithCmdEnter")
        try container.encode(self.sendFromKeyboard, forKey: "sendFromKeyboard")
    }
    
    public static func ==(lhs: ChatSettings, rhs: ChatSettings) -> Bool {
        return lhs.sendWithCmdEnter == rhs.sendWithCmdEnter && lhs.sendFromKeyboard == rhs.sendFromKeyboard
    }
    
    public func withUpdatedSendWithCmdEnter(_ sendWithCmdEnter: Bool) -> ChatSettings {
        return ChatSettings(sendWithCmdEnter: sendWithCmdEnter, sendFromKeyboard: self.sendFromKeyboard)
    }
    public func withUpdatedSendFromKeyboard(_ value: Bool) -> ChatSettings {
        return ChatSettings(sendWithCmdEnter: self.sendWithCmdEnter, sendFromKeyboard: value)
    }
}

public func updateChatSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (ChatSettings) -> ChatSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.chatSettings, { entry in
            let currentSettings: ChatSettings
            if let entry = entry?.get(ChatSettings.self) {
                currentSettings = entry
            } else {
                currentSettings = ChatSettings.defaultSettings
            }
            return SharedPreferencesEntry(f(currentSettings))
        })
    }
}
