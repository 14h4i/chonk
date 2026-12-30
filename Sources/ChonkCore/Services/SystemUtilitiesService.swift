import Foundation
import IOKit.pwr_mgt
import CoreAudio
import CoreMediaIO

@MainActor
public final class SystemUtilitiesService {
    private var sleepAssertionID: IOPMAssertionID = 0
    private var sleepTimer: Timer?
    public private(set) var activeKeepAwake: KeepAwakeDuration = .off
    public private(set) var keepAwakeExpiresAt: Date?
    public private(set) var wifiLowLatencyEnabled: Bool = false

    private let runAsAdministrator: @Sendable (String) -> ShellRunner.CommandOutput

    public init(
        runAsAdministrator: @escaping @Sendable (String) -> ShellRunner.CommandOutput = { ShellRunner.runWithAdminPrompt(shellCommand: $0) }
    ) {
        self.runAsAdministrator = runAsAdministrator
    }

    // MARK: - Keep Screen On (IOPMAssertion)

    public func setKeepAwake(_ duration: KeepAwakeDuration) {
        releaseKeepAwakeAssertion()
        guard duration != .off else { return }

        var assertionID: IOPMAssertionID = 0
        let reason = "Chonk Keep Screen On (\(duration.rawValue))" as CFString
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )
        guard kr == kIOReturnSuccess else { return }

        sleepAssertionID = assertionID
        activeKeepAwake = duration

        if let secs = duration.seconds {
            let expiry = Date().addingTimeInterval(secs)
            keepAwakeExpiresAt = expiry
            sleepTimer = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.releaseKeepAwakeAssertion()
                }
            }
        } else {
            keepAwakeExpiresAt = nil
        }
    }

    public func releaseKeepAwakeAssertion() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        if sleepAssertionID != 0 {
            IOPMAssertionRelease(sleepAssertionID)
            sleepAssertionID = 0
        }
        activeKeepAwake = .off
        keepAwakeExpiresAt = nil
    }

    // MARK: - Hide / Show Desktop Icons

    public func areDesktopIconsHidden() -> Bool {
        let out = ShellRunner.run(
            executable: "/usr/bin/defaults",
            arguments: ["read", "com.apple.finder", "CreateDesktop"],
            timeoutSeconds: 3
        )
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed == "0" || trimmed == "false"
    }

    public func setDesktopIconsHidden(_ hidden: Bool) -> Bool {
        let boolString = hidden ? "false" : "true"
        let writeRes = ShellRunner.run(
            executable: "/usr/bin/defaults",
            arguments: ["write", "com.apple.finder", "CreateDesktop", "-bool", boolString],
            timeoutSeconds: 5
        )
        guard writeRes.exitCode == 0 else { return false }
        _ = ShellRunner.run(executable: "/usr/bin/killall", arguments: ["Finder"], timeoutSeconds: 5)
        return true
    }

    // MARK: - Wi-Fi Low Latency (Temporary AWDL Pause, Restored on Off or Quit)

    /// Waits for the password dialog without blocking the interface. Chonk must not quit before this returns,
    /// or AirDrop could stay paused with nothing left to restore it.
    public func setWiFiLowLatency(_ enabled: Bool) async -> (success: Bool, message: String) {
        let command = "/sbin/ifconfig awdl0 \(enabled ? "down" : "up")"
        let run = runAsAdministrator
        let out = await Task.detached(priority: .userInitiated) { run(command) }.value
        if out.exitCode == 0 {
            wifiLowLatencyEnabled = enabled
            return (
                true,
                enabled
                    ? "AWDL (awdl0) paused temporarily; AirDrop will resume when turned off or when Chonk quits."
                    : "AWDL (awdl0) restored to normal state."
            )
        }
        return (false, out.stderr.isEmpty ? "Cancelled administrator prompt" : out.stderr)
    }

    public func restoreSystemStateOnTermination() {
        releaseKeepAwakeAssertion()
        if wifiLowLatencyEnabled {
            _ = runAsAdministrator("/sbin/ifconfig awdl0 up")
            wifiLowLatencyEnabled = false
        }
    }

    // MARK: - Privacy Check (Live Microphone & Camera Hardware State)

    public nonisolated static func samplePrivacySensors() -> PrivacySensorState {
        let activeMics = activeMicrophoneDeviceNames()
        let activeCams = activeCameraDeviceNames()
        return PrivacySensorState(
            microphoneActive: !activeMics.isEmpty,
            cameraActive: !activeCams.isEmpty,
            activeAudioDeviceNames: activeMics,
            activeCameraNames: activeCams
        )
    }

    private nonisolated static func activeMicrophoneDeviceNames() -> [String] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        var runningInputNames: [String] = []
        for id in deviceIDs {
            // Check if device has input streams
            var inputStreamsAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &inputStreamsAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }

            // Check if running somewhere
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &runAddr, 0, nil, &runSize, &isRunning) == noErr,
                  isRunning != 0 else { continue }

            var nameAddr = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfName: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let name: String
            if AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &cfName) == noErr,
               let unwrapped = cfName?.takeUnretainedValue() {
                name = unwrapped as String
            } else {
                name = "Microphone"
            }
            runningInputNames.append(name)
        }
        return runningInputNames
    }

    private nonisolated static func activeCameraDeviceNames() -> [String] {
        var prop = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, &dataSize) == OSStatus(kCMIOHardwareNoError),
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, dataSize, &dataUsed, &devices) == OSStatus(kCMIOHardwareNoError) else {
            return []
        }

        var activeNames: [String] = []
        for dev in devices {
            var runProp = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var running: UInt32 = 0
            var used: UInt32 = 0
            let status = CMIOObjectGetPropertyData(
                dev,
                &runProp,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &used,
                &running
            )
            if status == OSStatus(kCMIOHardwareNoError) && running != 0 {
                activeNames.append("Camera (\(dev))")
            }
        }
        return activeNames
    }
}
