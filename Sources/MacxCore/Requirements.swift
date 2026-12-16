import Foundation

/// The parts that need a newer macOS than the oldest one macx runs on (11, command line only), and what to say when
/// they're asked for on an older one.
public enum Requirements {
    /// The build for macOS 11 and 12: no app, its own download when updating.
    public static var commandLineOnly: Bool {
        #if MACX_CLI_ONLY
            true
        #else
            false
        #endif
    }

    /// `eslogger`, which the live watch reads, arrived with macOS 13.
    public static func liveWatch(_ os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String? {
        os.majorVersion >= 13
            ? nil : "The live watch needs macOS 13 or later (it reads Apple's eslogger). Everything else in macx works here."
    }

    public static func chamber(_ os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String? {
        os.majorVersion >= 12 ? nil : "The detonation chamber needs macOS 12 or later."
    }
}

extension ProcessInfo {
    /// Low Power Mode. Macs have had it since macOS 12, so before that it's off.
    public var lowPowerModeOn: Bool {
        if #available(macOS 12, *) { isLowPowerModeEnabled } else { false }
    }
}
