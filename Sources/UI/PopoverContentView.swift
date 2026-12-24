import AppKit
import SwiftUI

public struct PopoverContentView: View {
    @ObservedObject public var appState: AppState

    private let popoverWidth: CGFloat = 364

    public init(appState: AppState) {
        self.appState = appState
    }

    private var s: AppStrings {
        appState.strings
    }

    private var activeSampleRate: Double {
        if case .running(_, let sr) = appState.engineStatus {
            return sr
        }
        return 48000.0
    }

    public var body: some View {
        let needsScroll = appState.contentHeight > appState.maxPopoverHeight
        Group {
            if needsScroll {
                ScrollView(.vertical, showsIndicators: true) {
                    mainContent
                }
                .frame(width: popoverWidth, height: appState.maxPopoverHeight)
            } else {
                mainContent
            }
        }
        .onPreferenceChange(ContentHeightKey.self) { newHeight in
            if abs(newHeight - appState.contentHeight) > 0.5 {
                Task { @MainActor in
                    appState.contentHeight = newHeight
                }
            }
        }
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.13),
                    Color(red: 0.05, green: 0.06, blue: 0.09)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }

    private var mainContent: some View {
        VStack(spacing: 8) {
            headerSection
            alertBannerIfNeeded
            eqAndMetersSection
            presetsSection
            slidersSection
            togglesSection
            footerSection
        }
        .padding(12)
        .frame(width: popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
            }
        )
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.18, green: 0.72, blue: 0.95),
                                Color(red: 0.36, green: 0.34, blue: 0.95)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 30, height: 30)
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("BassBooster")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    statusSubtitleView
                }
            }

            Spacer(minLength: 6)

            Toggle("", isOn: Binding(
                get: { appState.isEngineActive },
                set: { _ in appState.toggleEngine() }
            ))
            .toggleStyle(AccentSwitchToggleStyle(
                onColor: appState.isProcessingAudio
                    ? Color(red: 0.18, green: 0.78, blue: 0.48)
                    : .orange,
                width: 38,
                height: 21
            ))
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var statusSubtitleView: some View {
        switch appState.engineStatus {
        case .running(let deviceName, let sr):
            HStack(spacing: 4) {
                Text(deviceName ?? s.defaultDeviceFallback)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.68))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(String(format: "· %.1f %@", sr / 1000.0, s.khzUnit))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.62))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }
        default:
            Text(statusSubtitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.white.opacity(0.68))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var statusDotColor: Color {
        switch appState.engineStatus {
        case .running:
            return Color(red: 0.22, green: 0.90, blue: 0.52)
        case .pausedForBluetoothMic:
            return .orange
        case .stopped:
            return Color.gray
        case .permissionDenied, .error:
            return Color(red: 1.0, green: 0.42, blue: 0.35)
        }
    }

    private var statusSubtitle: String {
        switch appState.engineStatus {
        case .running(let deviceName, let sr):
            let resolvedName = deviceName ?? s.defaultDeviceFallback
            let khz = String(format: "%.1f %@", sr / 1000.0, s.khzUnit)
            return "\(resolvedName) · \(khz)"
        case .pausedForBluetoothMic:
            return s.statusPausedBluetoothMic
        case .stopped:
            return s.statusStopped
        case .permissionDenied:
            return s.statusPermissionRequired
        case .error:
            return s.statusEngineError
        }
    }

    // MARK: - Alert / Permission Banner

    @ViewBuilder
    private var alertBannerIfNeeded: some View {
        switch appState.engineStatus {
        case .permissionDenied(let issue), .error(let issue):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                        .font(.system(size: 13))
                    Text(s.message(for: issue))
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(s.privacySettingsButton) {
                        appState.openAudioPrivacySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(s.tryAgainButton) {
                        appState.startEngine()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                    )
            )
        case .pausedForBluetoothMic:
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 12))
                Text(s.bluetoothMicBanner)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.orange.opacity(0.30), lineWidth: 1)
                    )
            )
        case .running where appState.showNoAudioHint:
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.1")
                    .foregroundColor(.cyan)
                    .font(.system(size: 12))
                Text(s.noAudioHint)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.78))
                Spacer()
                Button(s.accessButton) {
                    appState.openAudioPrivacySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
        default:
            EmptyView()
        }
    }

    // MARK: - EQ Curve + Live Meters

    private var eqAndMetersSection: some View {
        VStack(spacing: 6) {
            EQCurveView(
                parameters: appState.parameters,
                sampleRate: activeSampleRate,
                isEngineActive: appState.isProcessingAudio
            )

            HStack(spacing: 10) {
                MeterBarView(
                    label: s.meterBass,
                    value: Double(appState.meters.bassEnergy),
                    gradient: [Color.cyan, Color.blue]
                )
                MeterBarView(
                    label: s.meterOutput,
                    value: Double(appState.meters.outputPeak),
                    gradient: [Color.green, Color.yellow, Color.red]
                )
                VStack(alignment: .trailing, spacing: 2) {
                    Text(s.meterLimiter)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.55))
                    Text(String(format: "%.1f dB", appState.meters.gainReductionDB))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(appState.meters.gainReductionDB < -0.2 ? .orange : .white.opacity(0.75))
                }
                .frame(width: 58, alignment: .trailing)
            }
        }
    }

    // MARK: - Presets

    private var presetsSection: some View {
        let rows = [
            Array(BassPreset.allCases.prefix(3)),
            Array(BassPreset.allCases.dropFirst(3))
        ]
        return VStack(spacing: 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 5) {
                    ForEach(row) { preset in
                        let isSelected = appState.selectedPreset == preset
                        Button {
                            appState.applyPreset(preset)
                        } label: {
                            Text(s.presetName(preset))
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .foregroundColor(isSelected ? .white : .white.opacity(0.78))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? Color(red: 0.20, green: 0.62, blue: 0.94).opacity(0.45)
                                                : Color.white.opacity(0.06)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .stroke(
                                                    isSelected ? Color.cyan.opacity(0.8) : Color.white.opacity(0.08),
                                                    lineWidth: 1
                                                )
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Sliders

    private var slidersSection: some View {
        VStack(spacing: 6) {
            ParameterSliderRow(
                title: s.sliderBassBoost,
                valueText: String(format: "+%.1f dB", appState.parameters.bassGainDB),
                value: Binding(
                    get: { appState.parameters.bassGainDB },
                    set: { appState.parameters.bassGainDB = $0 }
                ),
                range: 0...15,
                step: 0.5,
                accent: .cyan
            )

            ParameterSliderRow(
                title: s.sliderCutoff,
                valueText: "\(Int(appState.parameters.bassFrequencyHz.rounded())) Hz",
                value: Binding(
                    get: { appState.parameters.bassFrequencyHz },
                    set: { appState.parameters.bassFrequencyHz = $0 }
                ),
                range: 45...180,
                step: 5,
                accent: .blue
            )

            ParameterSliderRow(
                title: s.sliderSubPunch,
                valueText: String(format: "+%.1f dB", appState.parameters.subPunchDB),
                value: Binding(
                    get: { appState.parameters.subPunchDB },
                    set: { appState.parameters.subPunchDB = $0 }
                ),
                range: 0...8,
                step: 0.5,
                accent: .indigo
            )

            ParameterSliderRow(
                title: s.sliderPreamp,
                valueText: String(format: "%.1f dB", appState.parameters.preampDB),
                value: Binding(
                    get: { appState.parameters.preampDB },
                    set: { appState.parameters.preampDB = $0 }
                ),
                range: -12...0,
                step: 0.5,
                accent: .teal
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 1)
                )
        )
    }

    // MARK: - Extra Toggles & HPF

    private var togglesSection: some View {
        VStack(spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.toggleAntiMudTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                    Text(s.toggleAntiMudSubtitle)
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.5))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appState.parameters.antiMudEnabled },
                    set: { appState.parameters.antiMudEnabled = $0 }
                ))
                .toggleStyle(AccentSwitchToggleStyle(
                    onColor: Color(red: 0.18, green: 0.60, blue: 0.96),
                    width: 32,
                    height: 18
                ))
                .labelsHidden()
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.toggleLimiterTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                    Text(s.toggleLimiterSubtitle)
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.5))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appState.parameters.limiterEnabled },
                    set: { appState.parameters.limiterEnabled = $0 }
                ))
                .toggleStyle(AccentSwitchToggleStyle(
                    onColor: Color(red: 0.18, green: 0.60, blue: 0.96),
                    width: 32,
                    height: 18
                ))
                .labelsHidden()
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack {
                Text(s.subsonicFilter)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                subsonicSegmentedPicker
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 1)
                )
        )
    }

    private var subsonicSegmentedPicker: some View {
        let options: [Double] = [25.0, 40.0, 55.0]
        let selected: Double = {
            let hz = appState.parameters.hpfFrequencyHz
            if hz >= 48 { return 55.0 }
            if hz >= 34 { return 40.0 }
            return 25.0
        }()

        return HStack(spacing: 2) {
            ForEach(options, id: \.self) { hz in
                let isSelected = abs(selected - hz) < 0.5
                Button {
                    appState.parameters.hpfFrequencyHz = hz
                } label: {
                    Text("\(Int(hz)) Hz")
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? .white : .white.opacity(0.70))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color(red: 0.20, green: 0.62, blue: 0.94).opacity(0.55)
                                        : Color.clear
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                        .stroke(
                                            isSelected ? Color.cyan.opacity(0.75) : Color.clear,
                                            lineWidth: 0.8
                                        )
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .frame(width: 165)
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
                )
        )
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button {
                appState.resetToDefault()
            } label: {
                Label(s.resetButton, systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            languageSwitcher

            Spacer()

            Button(s.quitButton) {
                appState.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var languageSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(AppLanguage.allCases) { lang in
                let isSelected = appState.language == lang
                Button {
                    appState.language = lang
                } label: {
                    Text(lang.shortLabel)
                        .font(.system(size: 10, weight: isSelected ? .bold : .medium, design: .rounded))
                        .foregroundColor(isSelected ? .white : .white.opacity(0.65))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(
                                    isSelected
                                        ? Color(red: 0.20, green: 0.62, blue: 0.94).opacity(0.55)
                                        : Color.clear
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            isSelected ? Color.cyan.opacity(0.75) : Color.clear,
                                            lineWidth: 0.8
                                        )
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lang.nativeName)
                .help(lang.nativeName)
            }
        }
        .padding(2)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.06))
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
                )
        )
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ParameterSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accent: Color

    private var snappedBinding: Binding<Double> {
        Binding(
            get: { value },
            set: { newVal in
                let snapped = (newVal / step).rounded() * step
                value = min(max(snapped, range.lowerBound), range.upperBound)
            }
        )
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Text(valueText)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.cyan)
            }
            Slider(value: snappedBinding, in: range)
                .tint(accent)
                .controlSize(.small)
        }
    }
}

private struct AccentSwitchToggleStyle: ToggleStyle {
    var onColor: Color = Color(red: 0.16, green: 0.56, blue: 0.98)
    var width: CGFloat = 34
    var height: CGFloat = 19

    func makeBody(configuration: Configuration) -> some View {
        let thumbSize = height - 4
        let thumbOffset = (width - thumbSize - 4) * 0.5

        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack {
                Capsule()
                    .fill(configuration.isOn ? onColor : Color.white.opacity(0.16))
                    .overlay(
                        Capsule()
                            .stroke(
                                configuration.isOn
                                    ? Color.white.opacity(0.18)
                                    : Color.white.opacity(0.12),
                                lineWidth: 0.8
                            )
                    )
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.28), radius: 1.5, x: 0, y: 1)
                    .offset(x: configuration.isOn ? thumbOffset : -thumbOffset)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct MeterBarView: View {
    let label: String
    let value: Double
    let gradient: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
            GeometryReader { geo in
                let clamped = min(max(value, 0.0), 1.0)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: gradient,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(2, geo.size.width * clamped))
                }
            }
            .frame(height: 6)
        }
    }
}
