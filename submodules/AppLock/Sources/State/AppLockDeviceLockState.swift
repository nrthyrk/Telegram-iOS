/// Latches a device-lock event until Telegram authenticates. iPhone unlock must
/// not erase a pending app lock, even if it arrives before queued UI updates.
struct AppLockDeviceLockState {
    private(set) var isDeviceLocked: Bool
    private(set) var requiresAuthentication = false

    init(isDeviceLocked: Bool = false) {
        self.isDeviceLocked = isDeviceLocked
    }

    mutating func deviceStateChanged(isLocked: Bool, enabled: Bool) {
        self.isDeviceLocked = isLocked
        if isLocked && enabled { self.requiresAuthentication = true }
    }

    mutating func reconcile(enabled: Bool, hasPasscode: Bool) {
        if !hasPasscode {
            self.requiresAuthentication = false
        } else if enabled && self.isDeviceLocked {
            self.requiresAuthentication = true
        }
    }

    mutating func requireAuthentication() {
        self.requiresAuthentication = true
    }

    mutating func didAuthenticate() {
        self.requiresAuthentication = false
    }
}
