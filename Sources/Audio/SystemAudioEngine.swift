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
    case permissionDenied(EngineIssue)
    case error(EngineIssue)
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
    private var savedSampleRate: Double?
    private var savedBufferFrameSize: UInt32?

    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var restartWorkItem: DispatchWorkItem?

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
        tearDownAudioPipeline()
        DispatchQueue.main.async { [weak self] in
            self?.installDefaultOutputListenerIfNeeded()
        }

        do {
            let outputDeviceID = try CoreAudioHelpers.defaultOutputDeviceID()
            let outputUID = try CoreAudioHelpers.deviceUID(for: outputDeviceID)
            let outputName = CoreAudioHelpers.deviceName(for: outputDeviceID)
            let hardwareInputBuffers = CoreAudioHelpers.inputBufferCount(for: outputDeviceID)

            let originalSampleRate = CoreAudioHelpers.nominalSampleRate(for: outputDeviceID)
            let originalBufferFrames = CoreAudioHelpers.bufferFrameSize(for: outputDeviceID)
            targetOutputDeviceID = outputDeviceID
            savedSampleRate = originalSampleRate
            savedBufferFrameSize = originalBufferFrames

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

            let aggregateDescription: [String: Any] = [
                kAudioAggregateDeviceNameKey: "BassBooster Aggregate",
                kAudioAggregateDeviceUIDKey: "com.local.BassBooster.agg.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceClockDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceSubDeviceListKey: [
                    [
                        kAudioSubDeviceUIDKey: outputUID,
                        kAudioSubDeviceDriftCompensationKey: false
                    ]
                ],
                kAudioAggregateDeviceTapListKey: [
                    [
                        kAudioSubTapUIDKey: tapUIDString,
                        kAudioSubTapDriftCompensationKey: true
                    ]
                ]
            ]

            var createdAggID = AudioObjectID(kAudioObjectUnknown)
            let aggStatus = AudioHardwareCreateAggregateDevice(
                aggregateDescription as CFDictionary,
                &createdAggID
            )
            guard aggStatus == noErr, createdAggID != kAudioObjectUnknown else {
                tearDownAudioPipeline()
                status = .error(.aggregateCreationFailed(aggStatus))
                return
            }
            aggregateDeviceID = createdAggID

            // Keep aggregate sample rate aligned with the hardware device to avoid resampling glitches.
            CoreAudioHelpers.setNominalSampleRate(originalSampleRate, for: aggregateDeviceID)
            let sampleRate = CoreAudioHelpers.nominalSampleRate(for: aggregateDeviceID)
            dspBridge.configureAudioFormat(
                sampleRate: sampleRate,
                hardwareInputBufferOffset: hardwareInputBuffers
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
                tearDownAudioPipeline()
                status = .error(.ioProcRegistrationFailed(procStatus))
                return
            }
            ioProcID = validProcID

            let startStatus = AudioDeviceStart(aggregateDeviceID, validProcID)
            guard startStatus == noErr else {
                tearDownAudioPipeline()
                status = interpretStartFailure(status: startStatus)
                return
            }
            isIOStarted = true
            dspBridge.setOutputMuted(false)
            status = .running(deviceName: outputName, sampleRate: sampleRate)
        } catch let coreError as CoreAudioError {
            tearDownAudioPipeline()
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
            tearDownAudioPipeline()
            status = .error(.unexpected(error.localizedDescription))
        }
    }

    private func performStop() {
        shouldBeRunning = false
        DispatchQueue.main.async { [weak self] in
            self?.removeDefaultOutputListener()
            self?.restartWorkItem?.cancel()
            self?.restartWorkItem = nil
        }
        tearDownAudioPipeline()
        dspBridge.resetMeters()
        status = .stopped
    }

    private func tearDownAudioPipeline() {
        if isIOStarted, aggregateDeviceID != kAudioObjectUnknown, let procID = ioProcID {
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

        if aggregateDeviceID != kAudioObjectUnknown, let procID = ioProcID {
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
            ioProcID = nil
        }

        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != kAudioObjectUnknown {
            // Allow coreaudiod to finish detaching the aggregate subdevice before destroying the tap.
            Thread.sleep(forTimeInterval: 0.015)
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }

        // Restore original hardware output device rate/buffer size if aggregate teardown shifted them.
        if targetOutputDeviceID != kAudioObjectUnknown {
            if let savedRate = savedSampleRate {
                CoreAudioHelpers.setNominalSampleRate(savedRate, for: targetOutputDeviceID)
            }
            if let savedFrames = savedBufferFrameSize {
                CoreAudioHelpers.setBufferFrameSize(savedFrames, for: targetOutputDeviceID)
            }
        }
        targetOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
        savedSampleRate = nil
        savedBufferFrameSize = nil
        dspBridge.setOutputMuted(false, immediate: true)
    }

    private func installDefaultOutputListenerIfNeeded() {
        guard defaultOutputListenerBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRestartForDeviceChange()
        }
        let result = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        if result == noErr {
            defaultOutputListenerBlock = block
        }
    }

    private func removeDefaultOutputListener() {
        guard let block = defaultOutputListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        defaultOutputListenerBlock = nil
    }

    private func scheduleRestartForDeviceChange() {
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.audioControlQueue.async {
                guard self.shouldBeRunning else { return }
                switch self.status {
                case .running, .error:
                    self.performStart()
                case .stopped, .permissionDenied:
                    break
                }
            }
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: item)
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
