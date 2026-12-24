import AppKit
import CoreAudio
import Foundation

public enum EngineIssue: Equatable, Sendable {
    case permissionRequired
    case tapCreationFailed(OSStatus)
    case processExclusionFailed
    case aggregateCreationFailed(OSStatus)
    case ioProcRegistrationFailed(OSStatus)
    case startFailed(OSStatus)
    case noDefaultOutputDevice
    case missingProperty(String)
    case outputDeviceLookupFailed(OSStatus)
    case deviceUIDLookupFailed(OSStatus)
    case unexpected(String)
}

public enum EngineStatus: Equatable, Sendable {
    case stopped
    case running(deviceName: String?, sampleRate: Double)
    case pausedForBluetoothMic(deviceName: String?)
    case permissionDenied(EngineIssue)
    case error(EngineIssue)
}

private struct ActiveDeviceSignature: Equatable {
    let deviceID: AudioDeviceID
    let sampleRate: Double
    let hardwareInputBuffers: Int
    let outputChannels: Int
    let isBluetooth: Bool
}

private struct CoreAudioListenerToken {
    let objectID: AudioObjectID
    let address: AudioObjectPropertyAddress
    let block: AudioObjectPropertyListenerBlock
}

/// Real-time Core Audio IOProc callback.
/// Must not allocate memory, acquire blocking locks, or call Objective-C/Swift runtime allocations.
private func bassBoosterIOProc(
    _ inDevice: AudioObjectID,
    _ inNow: UnsafePointer<AudioTimeStamp>,
    _ inInputData: UnsafePointer<AudioBufferList>,
    _ inInputTime: UnsafePointer<AudioTimeStamp>,
    _ outOutputData: UnsafeMutablePointer<AudioBufferList>,
    _ inOutputTime: UnsafePointer<AudioTimeStamp>,
    _ inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData = inClientData else { return noErr }
    let bridge = Unmanaged<DSPBridge>.fromOpaque(clientData).takeUnretainedValue()

    let inputOffset = bridge.currentInputBufferOffsetAndSync()
    let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)

    guard !outBuffers.isEmpty else { return noErr }

    // Determine frame count from first valid output buffer
    let firstOutBuf = outBuffers[0]
    let outChannels0 = max(1, Int(firstOutBuf.mNumberChannels))
    let frameCount = Int(firstOutBuf.mDataByteSize) / (MemoryLayout<Float>.size * outChannels0)
    guard frameCount > 0 else { return noErr }

    // Zero all output buffers first in case input is unavailable or channel layout differs
    for i in 0..<outBuffers.count {
        if let ptr = outBuffers[i].mData {
            memset(ptr, 0, Int(outBuffers[i].mDataByteSize))
        }
    }

    let tapBufferCount = inBuffers.count - inputOffset
    guard tapBufferCount > 0 else {
        bridge.publishMeters(inputPeak: 0.0, outputPeak: 0.0, bassEnergy: 0.0, minGainApplied: 1.0)
        return noErr
    }

    let tapBuf0 = inBuffers[inputOffset]
    guard let tapPtr0Raw = tapBuf0.mData else {
        bridge.publishMeters(inputPeak: 0.0, outputPeak: 0.0, bassEnergy: 0.0, minGainApplied: 1.0)
        return noErr
    }

    let tapPtr0 = tapPtr0Raw.assumingMemoryBound(to: Float.self)
    let tapBuf0Channels = Int(tapBuf0.mNumberChannels)
    let tapBuf0Frames = tapBuf0Channels > 0
        ? Int(tapBuf0.mDataByteSize) / (MemoryLayout<Float>.size * tapBuf0Channels)
        : 0

    let tapBuf1Ptr: UnsafePointer<Float>? = {
        guard tapBuf0Channels == 1, tapBufferCount >= 2, let raw1 = inBuffers[inputOffset + 1].mData else {
            return nil
        }
        return UnsafePointer(raw1.assumingMemoryBound(to: Float.self))
    }()

    let framesToProcess = min(frameCount, tapBuf0Frames)
    guard framesToProcess > 0 else {
        bridge.publishMeters(inputPeak: 0.0, outputPeak: 0.0, bassEnergy: 0.0, minGainApplied: 1.0)
        return noErr
    }

    var inPeak = 0.0
    var outPeak = 0.0
    var bassAccum = 0.0
    var minGain = 1.0

    let out0Channels = Int(outBuffers[0].mNumberChannels)
    let out0Ptr = outBuffers[0].mData?.assumingMemoryBound(to: Float.self)
    let out1Ptr = outBuffers.count >= 2 ? outBuffers[1].mData?.assumingMemoryBound(to: Float.self) : nil

    for frame in 0..<framesToProcess {
        let inL: Float
        let inR: Float

        if tapBuf0Channels >= 2 {
            let base = frame * tapBuf0Channels
            inL = tapPtr0[base]
            inR = tapPtr0[base + 1]
        } else if let rightPtr = tapBuf1Ptr {
            inL = tapPtr0[frame]
            inR = rightPtr[frame]
        } else {
            let mono = tapPtr0[frame]
            inL = mono
            inR = mono
        }

        let (outL, outR) = bridge.processSample(
            left: inL,
            right: inR,
            inputPeakAccum: &inPeak,
            outputPeakAccum: &outPeak,
            bassEnergyAccum: &bassAccum,
            minGainApplied: &minGain
        )

        if let o0 = out0Ptr {
            if out0Channels >= 2 {
                let base = frame * out0Channels
                o0[base] = outL
                o0[base + 1] = outR
            } else if outBuffers.count >= 2, let o1 = out1Ptr {
                o0[frame] = outL
                o1[frame] = outR
            } else {
                o0[frame] = 0.5 * (outL + outR)
            }
        }
    }

    bridge.publishMeters(
        inputPeak: inPeak,
        outputPeak: outPeak,
        bassEnergy: bassAccum,
        minGainApplied: minGain
    )

    return noErr
}

/// Manages a macOS Core Audio Process Tap + private Aggregate Device for system-wide bass boosting.
public final class SystemAudioEngine: @unchecked Sendable {
    public let dspBridge: DSPBridge
    public var onStatusChange: ((EngineStatus) -> Void)?

    public private(set) var status: EngineStatus = .stopped {
        didSet {
            if status != oldValue {
                onStatusChange?(status)
            }
        }
    }

    private let audioControlQueue = DispatchQueue(label: "com.local.BassBooster.audioControl")
    private let queueKey = DispatchSpecificKey<UInt8>()

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var isIOStarted: Bool = false
    private var shouldBeRunning: Bool = false

    private var targetOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var isTargetBluetooth: Bool = false
    private var activeDeviceSignature: ActiveDeviceSignature?
    private var savedSampleRate: Double?
    private var savedBufferFrameSize: UInt32?

    private var systemListenerTokens: [CoreAudioListenerToken] = []
    private var outputDeviceListenerTokens: [CoreAudioListenerToken] = []
    private var aggregateListenerTokens: [CoreAudioListenerToken] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var restartWorkItem: DispatchWorkItem?
    private var overloadTimestamps: [TimeInterval] = []
    private var lastOverloadRebuildTime: TimeInterval = 0

    public init(parameters: DSPParameters = .default) {
        self.dspBridge = DSPBridge(sampleRate: 48000.0, parameters: parameters)
        self.audioControlQueue.setSpecific(key: queueKey, value: 1)
    }

    deinit {
        stopSync()
    }

    public func updateParameters(_ parameters: DSPParameters) {
        dspBridge.updateParameters(parameters)
    }

    public func start() {
        audioControlQueue.async { [weak self] in
            self?.performStart()
        }
    }

    public func stop() {
        audioControlQueue.async { [weak self] in
            self?.performStop()
        }
    }

    public func stopSync() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            performStop()
        } else {
            audioControlQueue.sync {
                performStop()
            }
        }
    }

    private func performStart() {
        shouldBeRunning = true
        tearDownAudioPipeline(restoreHardwareParams: false)
        DispatchQueue.main.async { [weak self] in
            self?.installSystemAndWorkspaceObserversIfNeeded()
        }

        do {
            let outputDeviceID = try CoreAudioHelpers.defaultOutputDeviceID()
            let outputUID = try CoreAudioHelpers.deviceUID(for: outputDeviceID)
            let outputName = CoreAudioHelpers.deviceName(for: outputDeviceID)
            let isBluetooth = CoreAudioHelpers.isBluetoothDevice(outputDeviceID)
            let hardwareInputBuffers = CoreAudioHelpers.inputBufferCount(for: outputDeviceID)
            let hardwareInputStreams = CoreAudioHelpers.inputStreamCount(for: outputDeviceID)
            let outputChannels = CoreAudioHelpers.outputChannelCount(for: outputDeviceID)

            let originalSampleRate = CoreAudioHelpers.nominalSampleRate(for: outputDeviceID)
            let originalBufferFrames = CoreAudioHelpers.bufferFrameSize(for: outputDeviceID)

            targetOutputDeviceID = outputDeviceID
            isTargetBluetooth = isBluetooth
            savedSampleRate = originalSampleRate
            savedBufferFrameSize = originalBufferFrames

            let signature = ActiveDeviceSignature(
                deviceID: outputDeviceID,
                sampleRate: originalSampleRate,
                hardwareInputBuffers: hardwareInputBuffers,
                outputChannels: outputChannels,
                isBluetooth: isBluetooth
            )
            activeDeviceSignature = signature

            DispatchQueue.main.async { [weak self] in
                self?.replaceOutputDeviceListeners(for: outputDeviceID)
            }

            // Bluetooth HFP/SCO guard: when a Bluetooth headset activates its mic, macOS drops it to
            // low-rate mono SCO (16/24 kHz). Avoid creating an aggregate tap over SCO; stay paused
            // with listeners armed so BassBooster resumes automatically once A2DP stereo returns.
            if isBluetooth && (originalSampleRate < 32000.0 || outputChannels < 2) {
                dspBridge.resetMeters()
                status = .pausedForBluetoothMic(deviceName: outputName)
                return
            }

            // Exclude our own process from the global tap to strictly prevent feedback loops.
            let tapDescription: CATapDescription
            if let myProcessObjID = CoreAudioHelpers.currentProcessAudioObjectID() {
                tapDescription = CATapDescription(
                    stereoGlobalTapButExcludeProcesses: [myProcessObjID]
                )
            } else if #available(macOS 26.0, *),
                      let bundleID = Bundle.main.bundleIdentifier,
                      !bundleID.isEmpty {
                let desc = CATapDescription()
                desc.isExclusive = true
                desc.isMixdown = true
                desc.isMono = false
                desc.bundleIDs = [bundleID]
                tapDescription = desc
            } else {
                status = .error(.processExclusionFailed)
                return
            }

            tapDescription.name = "BassBooster System Tap"
            tapDescription.isPrivate = true
            tapDescription.muteBehavior = .mutedWhenTapped

            var createdTapID = AudioObjectID(kAudioObjectUnknown)
            let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
            guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
                status = interpretTapCreationFailure(status: tapStatus)
                return
            }
            tapID = createdTapID

            let tapUIDString = CoreAudioHelpers.tapUID(for: tapID) ?? tapDescription.uuid.uuidString
            let otherAudioRunning = CoreAudioHelpers.hasAnyOtherProcessPlayingAudio()

            // Keep only kAudioAggregateDeviceMainSubDeviceKey (omit kAudioAggregateDeviceClockDeviceKey)
            // so drift compensation is applied strictly to the tap sub-tap and never to the hardware
            // Bluetooth output device. When no other app is outputting audio (e.g. right after waking
            // from sleep while switching headsets), enable tapAutoStart so Core Audio keeps the USB
            // dongle's hardware stream idle until real audio begins.
            let aggregateDescription: [String: Any] = [
                kAudioAggregateDeviceNameKey: "BassBooster Aggregate",
                kAudioAggregateDeviceUIDKey: "com.local.BassBooster.agg.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: !otherAudioRunning,
                kAudioAggregateDeviceSubDeviceListKey: [
                    [
                        kAudioSubDeviceUIDKey: outputUID,
                        kAudioSubDeviceDriftCompensationKey: false
                    ]
                ],
                kAudioAggregateDeviceTapListKey: [
                    [
                        kAudioSubTapUIDKey: tapUIDString,
                        kAudioSubTapDriftCompensationKey: true,
                        kAudioSubTapDriftCompensationQualityKey: kAudioAggregateDriftCompensationHighQuality
                    ]
                ]
            ]

            var createdAggID = AudioObjectID(kAudioObjectUnknown)
            let aggStatus = AudioHardwareCreateAggregateDevice(
                aggregateDescription as CFDictionary,
                &createdAggID
            )
            guard aggStatus == noErr, createdAggID != kAudioObjectUnknown else {
                tearDownAudioPipeline(restoreHardwareParams: false)
                status = .error(.aggregateCreationFailed(aggStatus))
                return
            }
            aggregateDeviceID = createdAggID

            // Keep aggregate sample rate aligned with the hardware device to avoid resampling glitches.
            if !isBluetooth {
                CoreAudioHelpers.setNominalSampleRate(originalSampleRate, for: aggregateDeviceID)
            }
            // Give wireless USB and Bluetooth devices comfortable callback headroom to prevent underrun crackles.
            CoreAudioHelpers.setBufferFrameSize(max(originalBufferFrames ?? 512, 512), for: aggregateDeviceID)

            let sampleRate = CoreAudioHelpers.nominalSampleRate(for: aggregateDeviceID)
            let aggregateInputBuffers = CoreAudioHelpers.inputBufferCount(for: aggregateDeviceID)
            let aggregateInputStreams = CoreAudioHelpers.inputStreamCount(for: aggregateDeviceID)
            let expectedTapBuffers = CoreAudioHelpers.tapInputBufferCount(for: tapID)
            let tapBufferOffset = aggregateInputBuffers >= expectedTapBuffers
                ? max(hardwareInputBuffers, aggregateInputBuffers - expectedTapBuffers)
                : hardwareInputBuffers

            dspBridge.configureAudioFormat(
                sampleRate: sampleRate,
                hardwareInputBufferOffset: tapBufferOffset
            )

            // Start muted and fade in smoothly right after IO begins.
            dspBridge.setOutputMuted(true, immediate: true)

            var createdProcID: AudioDeviceIOProcID?
            let procStatus = AudioDeviceCreateIOProcID(
                aggregateDeviceID,
                bassBoosterIOProc,
                Unmanaged.passUnretained(dspBridge).toOpaque(),
                &createdProcID
            )
            guard procStatus == noErr, let validProcID = createdProcID else {
                tearDownAudioPipeline(restoreHardwareParams: false)
                status = .error(.ioProcRegistrationFailed(procStatus))
                return
            }
            ioProcID = validProcID

            // Prevent our IOProc from opening/pulling hardware mic input streams on full-duplex headsets.
            if hardwareInputStreams > 0, aggregateInputStreams > hardwareInputStreams {
                CoreAudioHelpers.configureInputIOProcStreamUsage(
                    deviceID: aggregateDeviceID,
                    ioProcID: validProcID,
                    totalInputStreams: aggregateInputStreams,
                    enableFromIndex: hardwareInputStreams
                )
            }

            let startStatus = AudioDeviceStart(aggregateDeviceID, validProcID)
            guard startStatus == noErr else {
                tearDownAudioPipeline(restoreHardwareParams: false)
                status = interpretStartFailure(status: startStatus)
                return
            }
            isIOStarted = true
            dspBridge.setOutputMuted(false)

            let runningAggID = aggregateDeviceID
            DispatchQueue.main.async { [weak self] in
                self?.replaceAggregateListeners(for: runningAggID)
            }

            status = .running(deviceName: outputName, sampleRate: sampleRate)
        } catch let coreError as CoreAudioError {
            tearDownAudioPipeline(restoreHardwareParams: false)
            switch coreError {
            case .outputDeviceLookupFailed(let code):
                status = .error(.outputDeviceLookupFailed(code))
            case .deviceUIDLookupFailed(let code):
                status = .error(.deviceUIDLookupFailed(code))
            case .noDefaultOutputDevice:
                status = .error(.noDefaultOutputDevice)
            case .missingProperty(let detail):
                status = .error(.missingProperty(detail))
            }
        } catch {
            tearDownAudioPipeline(restoreHardwareParams: false)
            status = .error(.unexpected(error.localizedDescription))
        }
    }

    private func performStop() {
        shouldBeRunning = false
        DispatchQueue.main.async { [weak self] in
            self?.removeAllListenersAndObservers()
            self?.restartWorkItem?.cancel()
            self?.restartWorkItem = nil
        }
        tearDownAudioPipeline(restoreHardwareParams: true)
        activeDeviceSignature = nil
        dspBridge.resetMeters()
        status = .stopped
    }

    private func tearDownAudioPipeline(restoreHardwareParams: Bool, fastForSleep: Bool = false) {
        if isIOStarted, aggregateDeviceID != kAudioObjectUnknown, let procID = ioProcID {
            if fastForSleep {
                // Mute immediately and skip sleep/poll loops so teardown completes before macOS suspends USB.
                dspBridge.setOutputMuted(true, immediate: true)
                AudioDeviceStop(aggregateDeviceID, procID)
                isIOStarted = false
            } else {
                // Smoothly ramp output to silence before stopping IO so coreaudiod hands back clean buffers.
                dspBridge.setOutputMuted(true)
                Thread.sleep(forTimeInterval: 0.025)

                AudioDeviceStop(aggregateDeviceID, procID)
                isIOStarted = false

                // AudioDeviceStop is asynchronous; wait until Core Audio confirms IO has halted.
                for _ in 0..<50 {
                    if !CoreAudioHelpers.isDeviceRunning(aggregateDeviceID) {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }
            }
        }

        let oldAggID = aggregateDeviceID
        if oldAggID != kAudioObjectUnknown && !fastForSleep {
            DispatchQueue.main.async { [weak self] in
                self?.removeAggregateListeners(matching: oldAggID)
            }
        }

        if aggregateDeviceID != kAudioObjectUnknown, let procID = ioProcID {
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
            ioProcID = nil
        }

        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != kAudioObjectUnknown {
            if !fastForSleep {
                // Allow coreaudiod to finish detaching the aggregate subdevice before destroying the tap.
                Thread.sleep(forTimeInterval: 0.015)
            }
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }

        // Only restore sample rate / buffer size for wired/built-in devices on explicit stop.
        // Never overwrite Bluetooth devices mid-transition or on device death.
        if restoreHardwareParams,
           !fastForSleep,
           !isTargetBluetooth,
           targetOutputDeviceID != kAudioObjectUnknown,
           CoreAudioHelpers.isDeviceAlive(targetOutputDeviceID) {
            if let savedRate = savedSampleRate {
                CoreAudioHelpers.setNominalSampleRate(savedRate, for: targetOutputDeviceID)
            }
            if let savedFrames = savedBufferFrameSize {
                CoreAudioHelpers.setBufferFrameSize(savedFrames, for: targetOutputDeviceID)
            }
        }
        targetOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
        isTargetBluetooth = false
        savedSampleRate = nil
        savedBufferFrameSize = nil
        dspBridge.setOutputMuted(false, immediate: true)
    }

    private func addListener(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        onChange: @escaping @Sendable () -> Void
    ) -> CoreAudioListenerToken? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            onChange()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            objectID,
            &address,
            DispatchQueue.main,
            block
        )
        guard status == noErr else { return nil }
        return CoreAudioListenerToken(objectID: objectID, address: address, block: block)
    }

    private func removeListeners(_ tokens: inout [CoreAudioListenerToken]) {
        for token in tokens {
            var address = token.address
            AudioObjectRemovePropertyListenerBlock(
                token.objectID,
                &address,
                DispatchQueue.main,
                token.block
            )
        }
        tokens.removeAll()
    }

    private func removeAggregateListeners(matching deviceID: AudioObjectID) {
        aggregateListenerTokens.removeAll { token in
            guard token.objectID == deviceID else { return false }
            var address = token.address
            AudioObjectRemovePropertyListenerBlock(
                token.objectID,
                &address,
                DispatchQueue.main,
                token.block
            )
            return true
        }
    }

    private func installSystemAndWorkspaceObserversIfNeeded() {
        if systemListenerTokens.isEmpty {
            let systemObj = AudioObjectID(kAudioObjectSystemObject)
            if let outToken = addListener(
                objectID: systemObj,
                selector: kAudioHardwarePropertyDefaultOutputDevice,
                onChange: { [weak self] in
                    self?.scheduleReconfigure(immediateTeardownIfBluetoothMic: true)
                }
            ) {
                systemListenerTokens.append(outToken)
            }
            if let inToken = addListener(
                objectID: systemObj,
                selector: kAudioHardwarePropertyDefaultInputDevice,
                onChange: { [weak self] in
                    self?.scheduleReconfigure(immediateTeardownIfBluetoothMic: false)
                }
            ) {
                systemListenerTokens.append(inToken)
            }
            if let devsToken = addListener(
                objectID: systemObj,
                selector: kAudioHardwarePropertyDevices,
                onChange: { [weak self] in
                    self?.scheduleReconfigure(immediateTeardownIfBluetoothMic: true)
                }
            ) {
                systemListenerTokens.append(devsToken)
            }
            if let restartedToken = addListener(
                objectID: systemObj,
                selector: kAudioHardwarePropertyServiceRestarted,
                onChange: { [weak self] in
                    self?.handleCoreAudioServiceRestarted()
                }
            ) {
                systemListenerTokens.append(restartedToken)
            }
        }

        if workspaceObservers.isEmpty {
            let nc = NSWorkspace.shared.notificationCenter
            let sleepObserver = nc.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.restartWorkItem?.cancel()
                self.restartWorkItem = nil
                self.removeListeners(&self.aggregateListenerTokens)
                self.removeListeners(&self.outputDeviceListenerTokens)
                self.audioControlQueue.sync {
                    guard self.shouldBeRunning else { return }
                    self.tearDownAudioPipeline(restoreHardwareParams: false, fastForSleep: true)
                    self.activeDeviceSignature = nil
                    self.dspBridge.resetMeters()
                }
            }
            let wakeObserver = nc.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // Give USB hubs and wireless dongles time to finish resuming before opening IO.
                self?.scheduleRestartAfterDelay(2.5)
            }
            workspaceObservers = [sleepObserver, wakeObserver]
        }
    }

    private func handleCoreAudioServiceRestarted() {
        // All previously held Core Audio object IDs are invalid after coreaudiod restarts.
        restartWorkItem?.cancel()
        restartWorkItem = nil
        systemListenerTokens.removeAll()
        outputDeviceListenerTokens.removeAll()
        aggregateListenerTokens.removeAll()
        overloadTimestamps.removeAll()
        installSystemAndWorkspaceObserversIfNeeded()

        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.isIOStarted = false
            self.ioProcID = nil
            self.aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
            self.tapID = AudioObjectID(kAudioObjectUnknown)
            self.targetOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
            self.isTargetBluetooth = false
            self.activeDeviceSignature = nil
            self.savedSampleRate = nil
            self.savedBufferFrameSize = nil
            self.dspBridge.resetMeters()
            guard self.shouldBeRunning else { return }
            DispatchQueue.main.async { [weak self] in
                self?.scheduleRestartAfterDelay(1.2)
            }
        }
    }

    private func handleAggregateOverload() {
        let now = ProcessInfo.processInfo.systemUptime
        overloadTimestamps.removeAll { now - $0 > 2.0 }
        overloadTimestamps.append(now)
        if overloadTimestamps.count >= 3 && (now - lastOverloadRebuildTime) >= 5.0 {
            overloadTimestamps.removeAll()
            lastOverloadRebuildTime = now
            scheduleReconfigure(immediateTeardownIfBluetoothMic: false, forceRebuild: true)
        }
    }

    private func replaceOutputDeviceListeners(for deviceID: AudioDeviceID) {
        removeListeners(&outputDeviceListenerTokens)
        guard deviceID != kAudioObjectUnknown else { return }

        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyScope, Bool, Bool)] = [
            (kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, true, false),
            (kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput, true, false),
            (kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput, true, false),
            (kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, true, false),
            (kAudioDevicePropertyDeviceHasChanged, kAudioObjectPropertyScopeGlobal, false, true),
            (kAudioDevicePropertyJackIsConnected, kAudioDevicePropertyScopeOutput, false, true),
            (kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, false, true)
        ]

        for (selector, scope, immediateBT, forceRebuild) in selectors {
            if let token = addListener(
                objectID: deviceID,
                selector: selector,
                scope: scope,
                onChange: { [weak self] in
                    self?.scheduleReconfigure(
                        immediateTeardownIfBluetoothMic: immediateBT,
                        forceRebuild: forceRebuild
                    )
                }
            ) {
                outputDeviceListenerTokens.append(token)
            }
        }
    }

    private func replaceAggregateListeners(for deviceID: AudioDeviceID) {
        removeListeners(&aggregateListenerTokens)
        overloadTimestamps.removeAll()
        guard deviceID != kAudioObjectUnknown else { return }

        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyScope, Bool, Bool)] = [
            (kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, true, false),
            (kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput, true, false),
            (kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput, true, false),
            (kAudioDevicePropertyIOStoppedAbnormally, kAudioObjectPropertyScopeGlobal, false, true)
        ]

        for (selector, scope, immediateBT, forceRebuild) in selectors {
            if let token = addListener(
                objectID: deviceID,
                selector: selector,
                scope: scope,
                onChange: { [weak self] in
                    self?.scheduleReconfigure(
                        immediateTeardownIfBluetoothMic: immediateBT,
                        forceRebuild: forceRebuild
                    )
                }
            ) {
                aggregateListenerTokens.append(token)
            }
        }

        if let overloadToken = addListener(
            objectID: deviceID,
            selector: kAudioDeviceProcessorOverload,
            scope: kAudioObjectPropertyScopeGlobal,
            onChange: { [weak self] in
                self?.handleAggregateOverload()
            }
        ) {
            aggregateListenerTokens.append(overloadToken)
        }
    }

    private func removeAllListenersAndObservers() {
        removeListeners(&systemListenerTokens)
        removeListeners(&outputDeviceListenerTokens)
        removeListeners(&aggregateListenerTokens)

        let nc = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            nc.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    private func scheduleReconfigure(immediateTeardownIfBluetoothMic: Bool = false, forceRebuild: Bool = false) {
        audioControlQueue.async { [weak self] in
            guard let self, self.shouldBeRunning else { return }

            let liveDeviceID = (try? CoreAudioHelpers.defaultOutputDeviceID()) ?? AudioDeviceID(kAudioObjectUnknown)
            let liveIsBluetooth = liveDeviceID != kAudioObjectUnknown && CoreAudioHelpers.isBluetoothDevice(liveDeviceID)
            let liveRate = liveDeviceID != kAudioObjectUnknown ? CoreAudioHelpers.nominalSampleRate(for: liveDeviceID) : 0.0
            let liveInputBuffers = liveDeviceID != kAudioObjectUnknown ? CoreAudioHelpers.inputBufferCount(for: liveDeviceID) : 0
            let liveOutputChannels = liveDeviceID != kAudioObjectUnknown ? CoreAudioHelpers.outputChannelCount(for: liveDeviceID) : 0
            let liveAlive = liveDeviceID != kAudioObjectUnknown && CoreAudioHelpers.isDeviceAlive(liveDeviceID)

            let liveSignature = ActiveDeviceSignature(
                deviceID: liveDeviceID,
                sampleRate: liveRate,
                hardwareInputBuffers: liveInputBuffers,
                outputChannels: liveOutputChannels,
                isBluetooth: liveIsBluetooth
            )

            // Immediate protection: if Bluetooth output switched into HFP/SCO mic profile or disappeared,
            // tear down the aggregate device immediately so there is zero crackling during settle time.
            let isLiveBluetoothHFP = liveIsBluetooth && (liveRate < 32000.0 || liveOutputChannels < 2)
            if immediateTeardownIfBluetoothMic && self.isIOStarted {
                if !liveAlive || isLiveBluetoothHFP {
                    let pausedName = liveDeviceID != kAudioObjectUnknown ? CoreAudioHelpers.deviceName(for: liveDeviceID) : nil
                    self.tearDownAudioPipeline(restoreHardwareParams: false)
                    self.activeDeviceSignature = liveSignature
                    self.dspBridge.resetMeters()
                    if isLiveBluetoothHFP {
                        self.status = .pausedForBluetoothMic(deviceName: pausedName)
                    }
                    // Keep monitoring the live output device for when A2DP stereo returns.
                    if liveDeviceID != kAudioObjectUnknown {
                        DispatchQueue.main.async { [weak self] in
                            self?.replaceOutputDeviceListeners(for: liveDeviceID)
                        }
                    }
                    return
                }
            }

            // Ignore unrelated input-device changes when the running output pipeline is unchanged & healthy.
            if !forceRebuild,
               case .running = self.status,
               self.activeDeviceSignature == liveSignature,
               self.aggregateDeviceID != kAudioObjectUnknown,
               CoreAudioHelpers.isDeviceAlive(self.aggregateDeviceID) {
                return
            }

            // Also avoid thrashing if already paused for the exact same Bluetooth HFP mic signature.
            if !forceRebuild,
               case .pausedForBluetoothMic = self.status,
               self.activeDeviceSignature == liveSignature,
               isLiveBluetoothHFP {
                return
            }

            let delay: TimeInterval = (self.isTargetBluetooth || liveIsBluetooth) ? 0.85 : 0.35
            DispatchQueue.main.async { [weak self] in
                self?.scheduleRestartAfterDelay(delay)
            }
        }
    }

    private func scheduleRestartAfterDelay(_ delay: TimeInterval) {
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.audioControlQueue.async {
                guard self.shouldBeRunning else { return }
                switch self.status {
                case .running, .pausedForBluetoothMic, .error:
                    self.performStart()
                case .stopped, .permissionDenied:
                    break
                }
            }
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func interpretTapCreationFailure(status: OSStatus) -> EngineStatus {
        // Common Core Audio permission / entitlement denial codes
        if status == kAudioHardwareNotRunningError || status == -66748 || status == 2003329396 /* '!hog' */ {
            return .permissionDenied(.permissionRequired)
        }
        return .permissionDenied(.tapCreationFailed(status))
    }

    private func interpretStartFailure(status: OSStatus) -> EngineStatus {
        return .error(.startFailed(status))
    }
}
