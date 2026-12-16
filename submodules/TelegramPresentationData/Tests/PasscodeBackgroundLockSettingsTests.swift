import Foundation
import XCTest
import TelegramUIPreferences

final class PasscodeBackgroundLockSettingsTests: XCTestCase {
    func testOldSettingsKeepBackgroundLockDisabled() throws {
        let settings = try JSONDecoder().decode(PresentationPasscodeSettings.self, from: Data(#"{"s":1,"al":300}"#.utf8))
        XCTAssertFalse(settings.lockOnBackground)
        XCTAssertTrue(settings.enableBiometrics)
        XCTAssertEqual(settings.autolockTimeout, 300)
    }

    func testBackgroundLockRoundTripKeepsTimerAndBiometricState() throws {
        let settings = PresentationPasscodeSettings(enableBiometrics: true, autolockTimeout: 300, biometricsDomainState: Data([1, 2]), shareBiometricsDomainState: Data([3]))
            .withUpdatedLockOnBackground(true)
        let restored = try JSONDecoder().decode(PresentationPasscodeSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored, settings)
        XCTAssertTrue(restored.lockOnBackground)
        XCTAssertEqual(restored.withUpdatedLockOnBackground(false).autolockTimeout, 300)
    }

    func testEveryExistingSettingsUpdatePreservesBackgroundLock() {
        let settings = PresentationPasscodeSettings.defaultSettings.withUpdatedLockOnBackground(true)
        XCTAssertTrue(settings.withUpdatedEnableBiometrics(true).lockOnBackground)
        XCTAssertTrue(settings.withUpdatedAutolockTimeout(60).lockOnBackground)
        XCTAssertTrue(settings.withUpdatedBiometricsDomainState(Data([1])).lockOnBackground)
        XCTAssertTrue(settings.withUpdatedShareBiometricsDomainState(Data([2])).lockOnBackground)
        XCTAssertNotEqual(settings, .defaultSettings)
    }

    func testDisabledSettingDoesNotChangeLegacyEncoding() throws {
        let bytes = try JSONEncoder().encode(PresentationPasscodeSettings.defaultSettings)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertNil(object["lob"])
    }
}
