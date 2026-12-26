import Foundation
import AppKit

enum LauncherMode: Int, CaseIterable {
    case play = 0
    case rebuild = 1

    var title: String {
        switch self {
        case .play: return "Play"
        case .rebuild: return "Rebuild Native"
        }
    }

    var symbol: String {
        switch self {
        case .play: return "play.fill"
        case .rebuild: return "hammer.fill"
        }
    }

    var description: String {
        switch self {
        case .play:
            return "Launch the native Apple Silicon + Metal build with your saved graphics and display options."
        case .rebuild:
            return "Extract the Windows Unity Mono zip, rip assets with AssetRipper, and compile natively for Metal."
        }
    }
}

enum BuildTarget: Int, CaseIterable {
    case arm64Metal = 0
    case universalMetal = 1
    case ripOnly = 2

    var title: String {
        switch self {
        case .arm64Metal: return "ARM64 Metal"
        case .universalMetal: return "Universal"
        case .ripOnly: return "Rip Only"
        }
    }

    var subtitle: String {
        switch self {
        case .arm64Metal: return "Native Apple Silicon binary with Metal rendering."
        case .universalMetal: return "Builds arm64 + x86_64 macOS app bundle with Metal."
        case .ripOnly: return "Exports the Unity project folder without running batchmode build."
        }
    }
}

struct ResolutionOption: Equatable {
    let label: String
    let width: Int
    let height: Int

    static let presets: [ResolutionOption] = [
        .init(label: "Native Display", width: 0, height: 0),
        .init(label: "1280 × 720", width: 1280, height: 720),
        .init(label: "1720 × 1080", width: 1720, height: 1080),
        .init(label: "1920 × 1080", width: 1920, height: 1080),
        .init(label: "2560 × 1440", width: 2560, height: 1440)
    ]
}

struct GameFilesReport {
    let sourceURL: URL
    let isZip: Bool
    let studioName: String
    let gameName: String
    let unityVersion: String
    let isMono: Bool
    let fileCount: Int
    let uncompressedBytes: Int64
    let unexpectedPlugins: [String]
    let checks: [CheckItem]

    struct CheckItem {
        enum Status { case ok, warning, problem }
        let status: Status
        let title: String
        let detail: String
    }

    var isReady: Bool {
        !gameName.isEmpty && !unityVersion.isEmpty && isMono
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: uncompressedBytes, countStyle: .file)
    }
}

struct UnityEditorInfo: Equatable {
    let version: String
    let appURL: URL

    var executableURL: URL {
        appURL.appendingPathComponent("Contents/MacOS/Unity")
    }

    var supportsNativeARM64: Bool {
        let parts = version.split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
        guard parts.count >= 2 else { return false }
        return parts[0] > 2021 || (parts[0] == 2021 && parts[1] >= 2)
    }
}

enum AppPaths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("TheBackroomsPort", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var extractedGameDir: URL { root.appendingPathComponent("GameFiles", isDirectory: true) }
    static var unityProjectDir: URL { root.appendingPathComponent("UnityProject", isDirectory: true) }
    static var toolsDir: URL { root.appendingPathComponent("Tools", isDirectory: true) }
    static var assetRipperDir: URL { toolsDir.appendingPathComponent("AssetRipper", isDirectory: true) }
    static var outputDir: URL { root.appendingPathComponent("Output", isDirectory: true) }
    static var builtAppURL: URL { outputDir.appendingPathComponent("The Backrooms Game.app", isDirectory: true) }
    static var logFileURL: URL { root.appendingPathComponent("launcher.log") }
}

final class LauncherSettings {
    static let shared = LauncherSettings()
    private let defaults = UserDefaults.standard

    private enum Key {
        static let sourcePath = "sourcePath"
        static let unityEditorPath = "unityEditorPath"
        static let assetRipperPath = "assetRipperPath"
        static let customOutputAppPath = "customOutputAppPath"
        static let mode = "mode"
        static let buildTarget = "buildTarget"
        static let fullscreen = "fullscreen"
        static let resolutionIndex = "resolutionIndex"
        static let forceMetal = "forceMetal"
        static let autoDetectDownloads = "autoDetectDownloads"
    }

    var sourceURL: URL? {
        get {
            guard let path = defaults.string(forKey: Key.sourcePath), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        set { defaults.set(newValue?.path, forKey: Key.sourcePath) }
    }

    var unityEditorURL: URL? {
        get {
            guard let path = defaults.string(forKey: Key.unityEditorPath), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        set { defaults.set(newValue?.path, forKey: Key.unityEditorPath) }
    }

    var assetRipperURL: URL? {
        get {
            guard let path = defaults.string(forKey: Key.assetRipperPath), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        set { defaults.set(newValue?.path, forKey: Key.assetRipperPath) }
    }

    var customOutputAppURL: URL? {
        get {
            guard let path = defaults.string(forKey: Key.customOutputAppPath), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        set { defaults.set(newValue?.path, forKey: Key.customOutputAppPath) }
    }

    var effectiveBuiltAppURL: URL {
        customOutputAppURL ?? AppPaths.builtAppURL
    }

    var mode: LauncherMode {
        get { LauncherMode(rawValue: defaults.integer(forKey: Key.mode)) ?? .rebuild }
        set { defaults.set(newValue.rawValue, forKey: Key.mode) }
    }

    var buildTarget: BuildTarget {
        get { BuildTarget(rawValue: defaults.integer(forKey: Key.buildTarget)) ?? .arm64Metal }
        set { defaults.set(newValue.rawValue, forKey: Key.buildTarget) }
    }

    var fullscreen: Bool {
        get { defaults.object(forKey: Key.fullscreen) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.fullscreen) }
    }

    var resolutionIndex: Int {
        get {
            let idx = defaults.integer(forKey: Key.resolutionIndex)
            return ResolutionOption.presets.indices.contains(idx) ? idx : 0
        }
        set { defaults.set(newValue, forKey: Key.resolutionIndex) }
    }

    var forceMetal: Bool {
        get { defaults.object(forKey: Key.forceMetal) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.forceMetal) }
    }

    func resetPaths() {
        defaults.removeObject(forKey: Key.sourcePath)
        defaults.removeObject(forKey: Key.unityEditorPath)
        defaults.removeObject(forKey: Key.assetRipperPath)
        defaults.removeObject(forKey: Key.customOutputAppPath)
    }
}

enum DeviceSummary {
    static var chipName: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
            let name = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return "Apple Silicon"
    }

    static var memoryGB: Int {
        var mem: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &mem, &size, nil, 0)
        return max(1, Int(round(Double(mem) / 1_073_741_824.0)))
    }

    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    static var line: String {
        "\(chipName) · \(memoryGB) GB · macOS \(macOSVersion)"
    }
}

/// Thread-safe append-only launcher log persisted to Application Support.
final class LogStore {
    static let shared = LogStore()
    static let didAppendNotification = Notification.Name("LogStore.didAppend")

    private(set) var lines: [String] = []
    private let queue = DispatchQueue(label: "io.local.backroomsport.log")
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func append(_ message: String) {
        let stamped = "[\(formatter.string(from: Date()))] \(message)"
        queue.async {
            self.lines.append(stamped)
            if self.lines.count > 2000 {
                self.lines.removeFirst(self.lines.count - 2000)
            }
            if let data = (stamped + "\n").data(using: .utf8) {
                if FileManager.default.fileExists(atPath: AppPaths.logFileURL.path),
                   let handle = try? FileHandle(forWritingTo: AppPaths.logFileURL) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                } else {
                    try? data.write(to: AppPaths.logFileURL)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.didAppendNotification, object: self, userInfo: ["line": stamped])
            }
        }
    }

    func clear() {
        queue.async {
            self.lines.removeAll()
            try? "".write(to: AppPaths.logFileURL, atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.didAppendNotification, object: self, userInfo: ["cleared": true])
            }
        }
    }

    var fullText: String {
        queue.sync { lines.joined(separator: "\n") }
    }
}
