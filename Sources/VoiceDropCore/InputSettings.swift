import Foundation

/// A Core Audio input device as the menu lists it.
public struct AudioInputDevice: Equatable, Hashable, Sendable {
    /// kAudioDevicePropertyDeviceUID: stable across reboots and reconnects.
    public let uid: String
    public let name: String

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

public enum AudioDeviceChoice {
    /// `defaults write local.voicedrop inputDeviceUID <uid>`; absent = system default.
    public static let defaultsKey = "inputDeviceUID"

    public struct Resolution: Equatable, Sendable {
        /// nil = the system default input.
        public let device: AudioInputDevice?
        /// True when a device was chosen but isn't connected now.
        public let storedDeviceMissing: Bool
    }

    public static func resolve(storedUID: String?, available: [AudioInputDevice]) -> Resolution {
        guard let uid = storedUID, !uid.isEmpty else {
            return Resolution(device: nil, storedDeviceMissing: false)
        }
        if let device = available.first(where: { $0.uid == uid }) {
            return Resolution(device: device, storedDeviceMissing: false)
        }
        return Resolution(device: nil, storedDeviceMissing: true)
    }
}

/// The recognition language. On-device only, whichever it is.
public enum SpeechLanguage: String, CaseIterable, Sendable {
    case german = "de-DE"
    case english = "en-US"

    /// `defaults write local.voicedrop language en-US`
    public static let defaultsKey = "language"
    public static let `default` = SpeechLanguage.german

    public var menuTitle: String {
        switch self {
        case .german: return "Deutsch (de-DE)"
        case .english: return "English (en-US)"
        }
    }

    public static func from(stored: String?) -> SpeechLanguage {
        stored.flatMap(SpeechLanguage.init(rawValue:)) ?? .default
    }
}
