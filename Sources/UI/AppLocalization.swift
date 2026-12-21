import CoreAudio
import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case english = "en"
    case ukrainian = "uk"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .english: return "EN"
        case .ukrainian: return "UA"
        }
    }

    public var nativeName: String {
        switch self {
        case .english: return "English"
        case .ukrainian: return "Українська"
        }
    }
}

public struct AppStrings: Sendable {
    public let language: AppLanguage

    public init(language: AppLanguage) {
        self.language = language
    }

    public static func strings(for language: AppLanguage) -> AppStrings {
        AppStrings(language: language)
    }

    private var isUK: Bool { language == .ukrainian }

    public var statusBarTooltip: String {
        isUK ? "BassBooster — Підсилення басів" : "BassBooster — Real-Time Bass Boost"
    }

    public var defaultDeviceFallback: String {
        isUK ? "Динаміки Mac" : "Mac Speakers"
    }

    public var khzUnit: String {
        isUK ? "кГц" : "kHz"
    }

    public var statusStopped: String {
        isUK ? "Вимкнено" : "Off"
    }

    public var statusPausedBluetoothMic: String {
        isUK ? "Пауза · Bluetooth-мікрофон" : "Paused · Bluetooth mic active"
    }

    public var bluetoothMicBanner: String {
        isUK
            ? "Тимчасово на паузі, поки активний Bluetooth-мікрофон. Відновиться автоматично."
            : "Temporarily paused while Bluetooth microphone is active. Will resume automatically."
    }

    public var statusPermissionRequired: String {
        isUK ? "Потрібен дозвіл на запис аудіо" : "Audio capture permission required"
    }

    public var statusEngineError: String {
        isUK ? "Помилка аудіо-рушія" : "Audio engine error"
    }

    public var privacySettingsButton: String {
        isUK ? "Налаштування приватності" : "Privacy Settings"
    }

    public var tryAgainButton: String {
        isUK ? "Спробувати знову" : "Try Again"
    }

    public var noAudioHint: String {
        isUK
            ? "Очікування аудіо. Якщо музика грає, перевірте дозвіл «Запис аудіо»."
            : "Waiting for audio. If music is playing, check the \"Audio Capture\" permission."
    }

    public var accessButton: String {
        isUK ? "Доступ" : "Access"
    }

    public var meterBass: String {
        isUK ? "Бас" : "Bass"
    }

    public var meterOutput: String {
        isUK ? "Вихід" : "Output"
    }

    public var meterLimiter: String {
        isUK ? "Лімітер" : "Limiter"
    }

    public var sliderBassBoost: String {
        isUK ? "Підсилення басу" : "Bass Boost"
    }

    public var sliderCutoff: String {
        isUK ? "Частота зрізу" : "Cutoff Frequency"
    }

    public var sliderSubPunch: String {
        isUK ? "Саб-бас удар (55 Hz)" : "Sub-Bass Punch (55 Hz)"
    }

    public var sliderPreamp: String {
        isUK ? "Преамп (запас гучності)" : "Preamp (Headroom)"
    }

    public var toggleAntiMudTitle: String {
        isUK ? "Чистий вокал (Anti-Mud)" : "Clean Vocals (Anti-Mud)"
    }

    public var toggleAntiMudSubtitle: String {
        isUK ? "Прибирає «бубніння» на 260 Hz" : "Reduces muddiness around 260 Hz"
    }

    public var toggleLimiterTitle: String {
        isUK ? "Розумний лімітер" : "Smart Limiter"
    }

    public var toggleLimiterSubtitle: String {
        isUK ? "Захист від кліпінгу та хрипу" : "Prevents clipping and distortion"
    }

    public var subsonicFilter: String {
        isUK ? "Сабсонік-фільтр" : "Sub-sonic Filter"
    }

    public var resetButton: String {
        isUK ? "Скинути" : "Reset"
    }

    public var quitButton: String {
        isUK ? "Вийти" : "Quit"
    }

    public func presetName(_ preset: BassPreset) -> String {
        switch (preset, language) {
        case (.flat, .english): return "Flat"
        case (.flat, .ukrainian): return "Плоский"
        case (.warm, .english): return "Warm"
        case (.warm, .ukrainian): return "Теплий"
        case (.deepBass, .english): return "Deep Bass"
        case (.deepBass, .ukrainian): return "Глибокий бас"
        case (.club, .english): return "Club / Trap"
        case (.club, .ukrainian): return "Клуб / Trap"
        case (.macbook, .english): return "Mac Speakers"
        case (.macbook, .ukrainian): return "Динаміки Mac"
        case (.extreme, .english): return "Extreme"
        case (.extreme, .ukrainian): return "Максимум"
        }
    }

    public func message(for issue: EngineIssue) -> String {
        switch (issue, language) {
        case (.permissionRequired, .english):
            return "macOS permission is required to capture system audio (System Audio Recording Only). Click \"Privacy Settings\"."
        case (.permissionRequired, .ukrainian):
            return "Потрібен дозвіл macOS на запис системного аудіо (System Audio Recording Only). Натисніть «Налаштування приватності»."

        case (.tapCreationFailed(let status), .english):
            return "Failed to create system audio tap (OSStatus: \(status)). Check permission in System Settings → Privacy & Security → System Audio Recording Only."
        case (.tapCreationFailed(let status), .ukrainian):
            return "Не вдалося створити системний аудіо-перехоплювач (OSStatus: \(status)). Перевірте дозвіл у Системних параметрах → Приватність і безпека → Запис аудіо."

        case (.processExclusionFailed, .english):
            return "Could not identify the current process to safely prevent an audio feedback loop."
        case (.processExclusionFailed, .ukrainian):
            return "Не вдалося ідентифікувати процес для безпечного виключення петлі зворотного зв'язку."

        case (.aggregateCreationFailed(let status), .english):
            return "Failed to create virtual audio bridge (OSStatus: \(status))."
        case (.aggregateCreationFailed(let status), .ukrainian):
            return "Не вдалося створити віртуальний аудіо-міст (OSStatus: \(status))."

        case (.ioProcRegistrationFailed(let status), .english):
            return "Failed to register audio IO processor (OSStatus: \(status))."
        case (.ioProcRegistrationFailed(let status), .ukrainian):
            return "Не вдалося зареєструвати аудіо-обробник (OSStatus: \(status))."

        case (.startFailed(let status), .english):
            return "Failed to start audio stream (OSStatus: \(status)). Check audio capture permission or output device."
        case (.startFailed(let status), .ukrainian):
            return "Не вдалося запустити аудіопотік (OSStatus: \(status)). Перевірте дозвіл на запис аудіо або пристрій виведення."

        case (.noDefaultOutputDevice, .english):
            return "No default audio output device found."
        case (.noDefaultOutputDevice, .ukrainian):
            return "Не знайдено пристрій виведення звуку за замовчуванням."

        case (.missingProperty(let detail), .english):
            return "Failed to read Core Audio property: \(detail)."
        case (.missingProperty(let detail), .ukrainian):
            return "Не вдалося прочитати параметр Core Audio: \(detail)."

        case (.outputDeviceLookupFailed(let status), .english):
            return "Failed to get default output device (OSStatus: \(status))."
        case (.outputDeviceLookupFailed(let status), .ukrainian):
            return "Помилка отримання пристрою виведення (OSStatus: \(status))."

        case (.deviceUIDLookupFailed(let status), .english):
            return "Failed to get output device UID (OSStatus: \(status))."
        case (.deviceUIDLookupFailed(let status), .ukrainian):
            return "Помилка отримання UID пристрою (OSStatus: \(status))."

        case (.unexpected(let detail), .english):
            return "Unexpected audio engine error: \(detail)"
        case (.unexpected(let detail), .ukrainian):
            return "Несподівана помилка аудіо-рушія: \(detail)"
        }
    }
}
