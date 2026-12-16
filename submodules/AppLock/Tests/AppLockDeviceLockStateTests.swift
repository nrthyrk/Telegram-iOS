import XCTest

final class AppLockDeviceLockStateTests: XCTestCase {
    func testRapidPhoneUnlockDoesNotCancelPendingTelegramLock() {
        var state = AppLockDeviceLockState()
        state.deviceStateChanged(isLocked: true, enabled: true)
        state.deviceStateChanged(isLocked: false, enabled: true)
        state.reconcile(enabled: true, hasPasscode: true)
        XCTAssertTrue(state.requiresAuthentication)
        state.didAuthenticate()
        XCTAssertFalse(state.requiresAuthentication)
    }

    func testDisabledScreenLockAndOrdinaryBackgroundDoNotLock() {
        var state = AppLockDeviceLockState()
        state.reconcile(enabled: true, hasPasscode: true)
        XCTAssertFalse(state.requiresAuthentication)
        state.deviceStateChanged(isLocked: true, enabled: false)
        state.deviceStateChanged(isLocked: false, enabled: false)
        state.reconcile(enabled: false, hasPasscode: true)
        XCTAssertFalse(state.requiresAuthentication)
    }

    func testStartingWhileDeviceLockedWaitsForLoadedSettings() {
        var state = AppLockDeviceLockState(isDeviceLocked: true)
        state.reconcile(enabled: true, hasPasscode: true)
        XCTAssertTrue(state.requiresAuthentication)
        state.deviceStateChanged(isLocked: false, enabled: true)
        XCTAssertTrue(state.requiresAuthentication)
    }

    func testNoPasscodeClearsPendingAuthentication() {
        var state = AppLockDeviceLockState()
        state.deviceStateChanged(isLocked: true, enabled: true)
        state.reconcile(enabled: true, hasPasscode: false)
        XCTAssertFalse(state.requiresAuthentication)
    }

    func testDisablingOptionDoesNotUndoAnAlreadyRequiredLock() {
        var state = AppLockDeviceLockState()
        state.deviceStateChanged(isLocked: true, enabled: true)
        state.deviceStateChanged(isLocked: false, enabled: false)
        state.reconcile(enabled: false, hasPasscode: true)
        XCTAssertTrue(state.requiresAuthentication)
    }
}
