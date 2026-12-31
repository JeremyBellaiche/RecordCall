import AppKit
import CoreAudio
import RecordCallCore

/// Interroge Core Audio une fois par seconde pour savoir quelles apps utilisent le micro.
final class MicActivityMonitor {
    private let onSnapshot: (Set<AudioProcess>, Date) -> Void
    private var timer: Timer?

    init(onSnapshot: @escaping (Set<AudioProcess>, Date) -> Void) {
        self.onSnapshot = onSnapshot
    }

    func start() {
        stop()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.onSnapshot(Self.currentSnapshot(), Date())
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Les apps (hors RecordCall) qui ont une entrée audio active à cet instant.
    static func currentSnapshot() -> Set<AudioProcess> {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var result = Set<AudioProcess>()
        for object in processObjects() {
            guard let running: UInt32 = property(object, kAudioProcessPropertyIsRunningInput), running != 0,
                  let pid: pid_t = property(object, kAudioProcessPropertyPID), pid != ownPID
            else { continue }
            result.insert(resolve(pid: pid, bundleID: stringProperty(object, kAudioProcessPropertyBundleID)))
        }
        return result
    }

    // MARK: - Résolution de l'app

    private static func resolve(pid: pid_t, bundleID: String?) -> AudioProcess {
        let path = executablePath(pid: pid)
        if let path, let appPath = AppResolver.owningAppPath(executablePath: path),
           let bundle = Bundle(url: URL(fileURLWithPath: appPath)), let id = bundle.bundleIdentifier {
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
            return AudioProcess(bundleID: id, name: name)
        }
        if let bundleID, let owner = AppResolver.knownOwner(ofBundleID: bundleID) {
            return owner
        }
        let processName = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? tr("process.unknown", pid)
        return AudioProcess(bundleID: bundleID?.isEmpty == false ? bundleID! : processName, name: processName)
    }

    private static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }

    // MARK: - Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func processObjects() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.pointee
    }

    private static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
