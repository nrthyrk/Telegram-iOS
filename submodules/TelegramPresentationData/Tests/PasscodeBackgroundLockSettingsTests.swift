import Foundation
import XCTest
import TelegramUIPreferences

final class PasscodeBackgroundLockSettingsTests: XCTestCase {
    func testScreenLockDefaultsOffForExistingSettings() throws {
        let settings = try JSONDecoder().decode(PresentationPasscodeSettings.self, from: Data(#"{"s":1,"lob":true,"al":300}"#.utf8))
        XCTAssertFalse(settings.lockOnScreenLock)
        XCTAssertTrue(settings.lockOnBackground)
        XCTAssertEqual(settings.autolockTimeout, 300)
    }

    func testScreenAndBackgroundLocksAreIndependentAndRoundTrip() throws {
        for screen in [false, true] {
            for background in [false, true] {
                let settings = PresentationPasscodeSettings(enableBiometrics: true, autolockTimeout: 300, biometricsDomainState: Data([1]), shareBiometricsDomainState: Data([2]))
                    .withUpdatedLockOnScreenLock(screen).withUpdatedLockOnBackground(background)
                let restored = try JSONDecoder().decode(PresentationPasscodeSettings.self, from: JSONEncoder().encode(settings))
                XCTAssertEqual(restored, settings)
                XCTAssertEqual(restored.lockOnScreenLock, screen)
                XCTAssertEqual(restored.lockOnBackground, background)
                XCTAssertEqual(restored.autolockTimeout, 300)
            }
        }
    }

    func testExistingUpdatesPreserveScreenLock() {
        let settings = PresentationPasscodeSettings.defaultSettings.withUpdatedLockOnScreenLock(true)
        XCTAssertTrue(settings.withUpdatedEnableBiometrics(true).lockOnScreenLock)
        XCTAssertTrue(settings.withUpdatedAutolockTimeout(60).lockOnScreenLock)
        XCTAssertTrue(settings.withUpdatedBiometricsDomainState(Data([1])).lockOnScreenLock)
        XCTAssertTrue(settings.withUpdatedShareBiometricsDomainState(Data([2])).lockOnScreenLock)
        XCTAssertTrue(settings.withUpdatedLockOnBackground(true).lockOnScreenLock)
        XCTAssertFalse(settings.withUpdatedLockOnScreenLock(false).lockOnBackground)
    }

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
        XCTAssertNil(object["los"])
    }
}
