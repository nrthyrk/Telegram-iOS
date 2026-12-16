import Foundation
import XCTest
import TelegramUIPreferences

final class ChatKeyboardSendSettingsTests: XCTestCase {
    func testExistingSettingsDefaultToKeyboardSend() throws {
        for json in ["{}", "{\"sendWithCmdEnter\":0}", "{\"sendWithCmdEnter\":1}"] {
            let settings = try JSONDecoder().decode(ChatSettings.self, from: Data(json.utf8))
            XCTAssertTrue(settings.sendFromKeyboard)
        }
        XCTAssertTrue(ChatSettings.defaultSettings.sendFromKeyboard)
    }

    func testStandaloneSelectionSurvivesRoundTripAndOtherSettingChanges() throws {
        let settings = ChatSettings.defaultSettings.withUpdatedSendFromKeyboard(false).withUpdatedSendWithCmdEnter(true)
        let restored = try JSONDecoder().decode(ChatSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(settings, restored)
        XCTAssertFalse(restored.sendFromKeyboard)
        XCTAssertTrue(restored.sendWithCmdEnter)
        XCTAssertTrue(restored.withUpdatedSendFromKeyboard(true).sendWithCmdEnter)
    }
}
