load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "AppLock",
    module_name = "AppLock",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/MonotonicTime:MonotonicTime",
        "//submodules/PasscodeUI:PasscodeUI",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/ImageBlur:ImageBlur",
        "//submodules/AccountContext:AccountContext",
        "//submodules/AppLockState:AppLockState",
        "//submodules/PasscodeCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host-only regression tests for lock/unlock event ordering; no app installation.
swift_test(
    name = "AppLockDeviceLockStateTests",
    srcs = ["Sources/State/AppLockDeviceLockState.swift"] + glob(["Tests/**/*.swift"]),
    copts = ["-warnings-as-errors"],
)
