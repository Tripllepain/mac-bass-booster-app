import AppKit
import Combine
import Foundation

@MainActor
public final class AppState: ObservableObject {
    @Published public var parameters: DSPParameters {
        didSet {
            saveParameters()
            engine.updateParameters(parameters)
            syncMatchedPreset()
        }
    }

    @Published public var selectedPreset: BassPreset?
    @Published public var language: AppLanguage {
        didSet {
            saveLanguage()
            onLanguageChange?(language)
        }
    }
    @Published public var maxPopoverHeight: CGFloat = 760
    @Published public var contentHeight: CGFloat = 0
    @Published public private(set) var engineStatus: EngineStatus = .stopped
    @Published public private(set) var meters: MeterSnapshot = .zero
    @Published public private(set) var isEngineActive: Bool = false

    public var isProcessingAudio: Bool {
        if case .running = engineStatus {
            return true
        }
        return false
    }

    public var strings: AppStrings {
        AppStrings(language: language)
    }

    public var onStatusIconNeedsUpdate: ((Bool) -> Void)?
    public var onLanguageChange: ((AppLanguage) -> Void)?

    private let engine: SystemAudioEngine
    private var meterTimer: Timer?
    private var activeStartDate: Date?
    private var hasConfirmedAudioInSession: Bool = false
    @Published public private(set) var showNoAudioHint: Bool = false

    private static let parametersKey = "BassBooster.DSPParameters.v1"
    private static let languageKey = "BassBooster.AppLanguage.v1"

    public init() {
        let initialParams = Self.loadParameters()
        let initialLanguage = Self.loadLanguage()
        self.parameters = initialParams
        self.language = initialLanguage
        self.selectedPreset = Self.matchingPreset(for: initialParams)
        self.engine = SystemAudioEngine(parameters: initialParams)

        self.engine.onStatusChange = { [weak self] newStatus in
            Task { @MainActor [weak self] in
                self?.handleStatusChange(newStatus)
            }
        }
    }

    public func startOnLaunchIfNeeded() {
        if parameters.isEnabled {
            startEngine()
        }
    }

    public func toggleEngine() {
        if isEngineActive {
            stopEngine()
        } else {
            if !parameters.isEnabled {
                parameters.isEnabled = true
            }
            startEngine()
        }
    }

    public func startEngine() {
        engine.start()
    }

    public func stopEngine() {
        engine.stop()
    }

    public func applyPreset(_ preset: BassPreset) {
        var next = preset.parameters
        next.isEnabled = true
        parameters = next
        selectedPreset = preset
        if !isEngineActive {
            startEngine()
        }
    }

    public func resetToDefault() {
        parameters = .default
        selectedPreset = Self.matchingPreset(for: .default)
        if !isEngineActive {
            startEngine()
        }
    }

    public func openAudioPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public func shutdown() {
        stopMeterTimer()
        engine.stopSync()
    }

    private func handleStatusChange(_ newStatus: EngineStatus) {
        engineStatus = newStatus
        let armed: Bool
        let processing: Bool
        switch newStatus {
        case .running:
            armed = true
            processing = true
            activeStartDate = Date()
            showNoAudioHint = false
            startMeterTimer()
        case .pausedForBluetoothMic:
            armed = true
            processing = false
            activeStartDate = nil
            showNoAudioHint = false
            meters = .zero
            stopMeterTimer()
        case .permissionDenied:
            armed = false
            processing = false
            activeStartDate = nil
            hasConfirmedAudioInSession = false
            showNoAudioHint = false
            meters = .zero
            stopMeterTimer()
        case .stopped, .error:
            armed = false
            processing = false
            activeStartDate = nil
            showNoAudioHint = false
            meters = .zero
            stopMeterTimer()
        }
        isEngineActive = armed
        onStatusIconNeedsUpdate?(processing)
    }

    private func startMeterTimer() {
        stopMeterTimer()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let latest = self.engine.dspBridge.readMeters()
                // Smooth visual decay while keeping transients snappy
                let rawSmoothedPeak = max(latest.outputPeak, self.meters.outputPeak * 0.78)
                let rawSmoothedBass = max(latest.bassEnergy, self.meters.bassEnergy * 0.82)
                let smoothedPeak: Float = rawSmoothedPeak < 1e-4 ? 0.0 : rawSmoothedPeak
                let smoothedBass: Float = rawSmoothedBass < 1e-4 ? 0.0 : rawSmoothedBass
                let nextMeters = MeterSnapshot(
                    outputPeak: smoothedPeak,
                    bassEnergy: smoothedBass,
                    gainReductionDB: latest.gainReductionDB,
                    isReceivingAudio: latest.isReceivingAudio
                )
                if nextMeters != self.meters {
                    self.meters = nextMeters
                }
                if latest.isReceivingAudio {
                    self.hasConfirmedAudioInSession = true
                    if self.showNoAudioHint {
                        self.showNoAudioHint = false
                    }
                } else if !self.hasConfirmedAudioInSession,
                          let started = self.activeStartDate,
                          Date().timeIntervalSince(started) > 3.0 {
                    if !self.showNoAudioHint {
                        self.showNoAudioHint = true
                    }
                }
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func syncMatchedPreset() {
        selectedPreset = Self.matchingPreset(for: parameters)
    }

    private static func matchingPreset(for params: DSPParameters) -> BassPreset? {
        for preset in BassPreset.allCases {
            var p = preset.parameters
            p.isEnabled = params.isEnabled
            if abs(p.bassGainDB - params.bassGainDB) < 0.05 &&
                abs(p.bassFrequencyHz - params.bassFrequencyHz) < 0.5 &&
                abs(p.subPunchDB - params.subPunchDB) < 0.05 &&
                p.antiMudEnabled == params.antiMudEnabled &&
                abs(p.preampDB - params.preampDB) < 0.05 &&
                abs(p.hpfFrequencyHz - params.hpfFrequencyHz) < 0.5 {
                return preset
            }
        }
        return nil
    }

    private func saveParameters() {
        if let data = try? JSONEncoder().encode(parameters) {
            UserDefaults.standard.set(data, forKey: Self.parametersKey)
        }
    }

    private static func loadParameters() -> DSPParameters {
        guard let data = UserDefaults.standard.data(forKey: Self.parametersKey),
              let decoded = try? JSONDecoder().decode(DSPParameters.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveLanguage() {
        UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey)
    }

    private static func loadLanguage() -> AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: Self.languageKey),
              let decoded = AppLanguage(rawValue: raw) else {
            return .english
        }
        return decoded
    }
}
