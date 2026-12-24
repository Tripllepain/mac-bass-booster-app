import CoreAudio
import Foundation

public enum CoreAudioError: LocalizedError, Equatable, Sendable {
    case outputDeviceLookupFailed(OSStatus)
    case deviceUIDLookupFailed(OSStatus)
    case noDefaultOutputDevice
    case missingProperty(String)

    public var errorDescription: String? {
        switch self {
        case .outputDeviceLookupFailed(let status):
            return "Failed to get default output device (OSStatus: \(status))."
        case .deviceUIDLookupFailed(let status):
            return "Failed to get output device UID (OSStatus: \(status))."
        case .noDefaultOutputDevice:
            return "No default audio output device found."
        case .missingProperty(let detail):
            return "Failed to read Core Audio property: \(detail)."
        }
    }
}

public enum CoreAudioHelpers {
    public static func defaultOutputDeviceID() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        guard status == noErr else {
            throw CoreAudioError.outputDeviceLookupFailed(status)
        }
        guard deviceID != kAudioObjectUnknown else {
            throw CoreAudioError.noDefaultOutputDevice
        }
        return deviceID
    }

    public static func deviceUID(for deviceID: AudioDeviceID) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: CFString = "" as CFString
        var dataSize = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &uid) { uidPtr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, uidPtr)
        }
        guard status == noErr else {
            throw CoreAudioError.deviceUIDLookupFailed(status)
        }
        let result = uid as String
        guard !result.isEmpty else {
            throw CoreAudioError.missingProperty("deviceUID")
        }
        return result
    }

    public static func deviceName(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: CFString = "" as CFString
        var dataSize = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &name) { namePtr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, namePtr)
        }
        if status == noErr {
            let s = name as String
            if !s.isEmpty { return s }
        }
        return nil
    }

    public static func nominalSampleRate(for deviceID: AudioDeviceID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 48000.0
        var dataSize = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &rate)
        if status == noErr, rate > 0 {
            return rate
        }
        return 48000.0
    }

    public static func setNominalSampleRate(_ rate: Double, for deviceID: AudioDeviceID) {
        guard deviceID != kAudioObjectUnknown, rate > 0 else { return }
        let current = nominalSampleRate(for: deviceID)
        guard abs(current - rate) > 1.0 else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
              isSettable.boolValue else {
            return
        }
        var targetRate = Float64(rate)
        AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float64>.size),
            &targetRate
        )
    }

    public static func isDeviceRunning(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunning,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &running)
        return status == noErr && running != 0
    }

    public static func bufferFrameSize(for deviceID: AudioDeviceID) -> UInt32? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        for scope in [kAudioDevicePropertyScopeOutput, kAudioObjectPropertyScopeGlobal] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSize,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            var frames: UInt32 = 0
            var dataSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &frames) == noErr,
               frames > 0 {
                return frames
            }
        }
        return nil
    }

    public static func setBufferFrameSize(_ frames: UInt32, for deviceID: AudioDeviceID) {
        guard deviceID != kAudioObjectUnknown, frames > 0 else { return }
        if let current = bufferFrameSize(for: deviceID), current == frames {
            return
        }
        for scope in [kAudioDevicePropertyScopeOutput, kAudioObjectPropertyScopeGlobal] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSize,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            var isSettable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
               isSettable.boolValue {
                var target = frames
                if AudioObjectSetPropertyData(
                    deviceID,
                    &address,
                    0,
                    nil,
                    UInt32(MemoryLayout<UInt32>.size),
                    &target
                ) == noErr {
                    return
                }
            }
        }
    }

    /// Returns the number of AudioBuffer slots belonging to the hardware device's own input streams.
    /// In an aggregate device combining [outputHardwareDevice] + [processTap], the tap's input buffers
    /// follow after these hardware input buffers.
    public static func inputBufferCount(for deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawPtr)
        guard status == noErr else {
            return 0
        }

        let bufferListPtr = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(bufferListPtr)
        return buffers.count
    }

    public static func inputStreamCount(for deviceID: AudioDeviceID) -> Int {
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard status == noErr, dataSize > 0 else {
            return 0
        }
        return Int(dataSize) / MemoryLayout<AudioStreamID>.stride
    }

    public static func hasAnyOtherProcessPlayingAudio() -> Bool {
        let myPID = getpid()
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var listSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &listAddress,
            0,
            nil,
            &listSize
        ) == noErr, listSize > 0 else {
            return false
        }

        let count = Int(listSize) / MemoryLayout<AudioObjectID>.stride
        var objects = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        var actualSize = listSize
        let listStatus = objects.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &listAddress,
                0,
                nil,
                &actualSize,
                bytes.baseAddress!
            )
        }
        guard listStatus == noErr else { return false }

        var pidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var runningOutAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        for obj in objects where obj != kAudioObjectUnknown {
            var objPID: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(obj, &pidAddress, 0, nil, &pidSize, &objPID) == noErr,
               objPID == myPID {
                continue
            }
            var isRunningOut: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(obj, &runningOutAddress, 0, nil, &runSize, &isRunningOut) == noErr,
               isRunningOut != 0 {
                return true
            }
        }
        return false
    }

    public static func outputChannelCount(for deviceID: AudioDeviceID) -> Int {
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawPtr)
        guard status == noErr else {
            return 0
        }

        let bufferListPtr = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(bufferListPtr)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    public static func transportType(for deviceID: AudioDeviceID) -> UInt32 {
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &transport)
        return status == noErr ? transport : 0
    }

    public static func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        let transport = transportType(for: deviceID)
        return transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    public static func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var alive: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &alive)
        return status == noErr && alive != 0
    }

    public static func tapStreamFormat(for tapID: AudioObjectID) -> AudioStreamBasicDescription? {
        guard tapID != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var dataSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &dataSize, &format)
        return status == noErr ? format : nil
    }

    public static func tapInputBufferCount(for tapID: AudioObjectID) -> Int {
        guard let format = tapStreamFormat(for: tapID) else {
            return 1
        }
        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        if isNonInterleaved {
            return max(1, Int(format.mChannelsPerFrame))
        }
        return 1
    }

    /// Explicitly disables hardware input streams (e.g. a full-duplex USB headset mic)
    /// for our aggregate device IOProc so only the process tap input stream(s) are opened.
    @discardableResult
    public static func configureInputIOProcStreamUsage(
        deviceID: AudioDeviceID,
        ioProcID: AudioDeviceIOProcID,
        totalInputStreams: Int,
        enableFromIndex: Int
    ) -> OSStatus {
        guard deviceID != kAudioObjectUnknown, totalInputStreams > 0 else {
            return kAudioHardwareBadObjectError
        }

        let headerOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) ?? 12
        let totalSize = headerOffset + totalInputStreams * MemoryLayout<UInt32>.stride
        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: totalSize,
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { rawPtr.deallocate() }
        memset(rawPtr, 0, totalSize)

        let ioProcPtr: UnsafeMutableRawPointer = unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self)
        rawPtr.storeBytes(of: ioProcPtr, toByteOffset: 0, as: UnsafeMutableRawPointer.self)
        rawPtr.storeBytes(of: UInt32(totalInputStreams), toByteOffset: 8, as: UInt32.self)

        for i in 0..<totalInputStreams {
            let isOn: UInt32 = i >= enableFromIndex ? 1 : 0
            rawPtr.storeBytes(
                of: isOn,
                toByteOffset: headerOffset + i * MemoryLayout<UInt32>.stride,
                as: UInt32.self
            )
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(totalSize),
            rawPtr
        )
    }

    public static func tapUID(for tapID: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: CFString = "" as CFString
        var dataSize = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &uid) { uidPtr in
            AudioObjectGetPropertyData(tapID, &address, 0, nil, &dataSize, uidPtr)
        }
        guard status == noErr else { return nil }
        let s = uid as String
        return s.isEmpty ? nil : s
    }

    public static func currentProcessAudioObjectID() -> AudioObjectID? {
        var pid = getpid()
        var translateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var processObj = AudioObjectID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &translateAddress,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &dataSize,
            &processObj
        )
        if status == noErr, processObj != kAudioObjectUnknown {
            return processObj
        }

        // Fallback: scan kAudioHardwarePropertyProcessObjectList
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var listSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &listAddress,
            0,
            nil,
            &listSize
        ) == noErr, listSize > 0 else {
            return nil
        }

        let count = Int(listSize) / MemoryLayout<AudioObjectID>.stride
        var objects = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        var actualSize = listSize
        let listStatus = objects.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &listAddress,
                0,
                nil,
                &actualSize,
                bytes.baseAddress!
            )
        }
        guard listStatus == noErr else { return nil }

        var pidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        for obj in objects where obj != kAudioObjectUnknown {
            var objPID: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(obj, &pidAddress, 0, nil, &pidSize, &objPID) == noErr,
               objPID == pid {
                return obj
            }
        }
        return nil
    }
}
