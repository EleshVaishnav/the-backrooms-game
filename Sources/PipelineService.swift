import Foundation
import AppKit

/// Handles the real end-to-end native macOS ARM64 + Metal pipeline:
/// 1. Extract Windows Unity Mono zip
/// 2. Discover / download AssetRipper (macOS arm64)
/// 3. Export Unity project using AssetRipper CLI
/// 4. Discover Unity Editors (2021.2+ for native ARM64 + Metal)
/// 5. Inject Assets/Editor/BackroomsMacBuild.cs and run batchmode build
/// 6. Launch the resulting native .app with saved display options
final class PipelineService {
    static let shared = PipelineService()

    private(set) var isBusy = false
    private var currentProcess: Process?

    func cancelCurrentTask() {
        currentProcess?.terminate()
        currentProcess = nil
    }

    // MARK: - Toolchain Detection

    func findAssetRipper() -> URL? {
        let fm = FileManager.default
        if let custom = LauncherSettings.shared.assetRipperURL, fm.isExecutableFile(atPath: custom.path) {
            return custom
        }
        let candidates = [
            AppPaths.assetRipperDir.appendingPathComponent("AssetRipper.GUI.Free"),
            AppPaths.assetRipperDir.appendingPathComponent("AssetRipper"),
            URL(fileURLWithPath: "/Applications/AssetRipper.app/Contents/MacOS/AssetRipper.GUI.Free"),
            URL(fileURLWithPath: "/Applications/AssetRipper.app/Contents/MacOS/AssetRipper"),
            URL(fileURLWithPath: "/opt/homebrew/bin/AssetRipper")
        ]
        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url
        }
        // Check recursively inside assetRipperDir in case tar extracted a subfolder.
        if let enumerator = fm.enumerator(at: AppPaths.assetRipperDir, includingPropertiesForKeys: [.isExecutableKey], options: [.skipsHiddenFiles]) {
            for case let file as URL in enumerator {
                let name = file.lastPathComponent.lowercased()
                if (name == "assetripper" || name == "assetripper.gui.free"), fm.isExecutableFile(atPath: file.path) {
                    return file
                }
            }
        }
        return nil
    }

    func findUnityEditors() -> [UnityEditorInfo] {
        let fm = FileManager.default
        var found: [UnityEditorInfo] = []

        if let custom = LauncherSettings.shared.unityEditorURL {
            let exe = custom.appendingPathComponent("Contents/MacOS/Unity")
            if fm.fileExists(atPath: exe.path) {
                let version = custom.deletingLastPathComponent().lastPathComponent
                found.append(.init(version: version, appURL: custom))
            }
        }

        let standaloneApp = URL(fileURLWithPath: "/Applications/Unity/Unity.app")
        if fm.fileExists(atPath: standaloneApp.appendingPathComponent("Contents/MacOS/Unity").path),
           !found.contains(where: { $0.appURL.path == standaloneApp.path }) {
            let plist = NSDictionary(contentsOf: standaloneApp.appendingPathComponent("Contents/Info.plist"))
            let version = (plist?["CFBundleVersion"] as? String) ?? (plist?["CFBundleShortVersionString"] as? String) ?? "6000.0.0f1"
            found.append(.init(version: version, appURL: standaloneApp))
        }

        let unityRoot = URL(fileURLWithPath: "/Applications/Unity")
        if let dirs = try? fm.contentsOfDirectory(at: unityRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for dir in dirs {
                let appURL = dir.appendingPathComponent("Unity.app")
                let exe = appURL.appendingPathComponent("Contents/MacOS/Unity")
                if fm.fileExists(atPath: exe.path) && !found.contains(where: { $0.appURL.path == appURL.path }) {
                    let version = dir.lastPathComponent.replacingOccurrences(of: "Unity-", with: "")
                    found.append(.init(version: version, appURL: appURL))
                }
            }
        }

        let hubRoot = URL(fileURLWithPath: "/Applications/Unity/Hub/Editor")
        if let dirs = try? fm.contentsOfDirectory(at: hubRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for dir in dirs {
                let appURL = dir.appendingPathComponent("Unity.app")
                let exe = appURL.appendingPathComponent("Contents/MacOS/Unity")
                if fm.fileExists(atPath: exe.path) && !found.contains(where: { $0.appURL.path == appURL.path }) {
                    found.append(.init(version: dir.lastPathComponent, appURL: appURL))
                }
            }
        }

        return found.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    func preferredUnityEditor() -> UnityEditorInfo? {
        let editors = findUnityEditors()
        return editors.first(where: \.supportsNativeARM64) ?? editors.first
    }

    var isGameExtracted: Bool {
        ZipInspector.findDataDirectory(inside: AppPaths.extractedGameDir) != nil
    }

    var isProjectRipped: Bool {
        let fm = FileManager.default
        let assetsA = AppPaths.unityProjectDir.appendingPathComponent("ExportedProject/Assets")
        let assetsB = AppPaths.unityProjectDir.appendingPathComponent("Assets")
        return fm.fileExists(atPath: assetsA.path) || fm.fileExists(atPath: assetsB.path)
    }

    var resolvedUnityProjectRoot: URL? {
        let fm = FileManager.default
        let nested = AppPaths.unityProjectDir.appendingPathComponent("ExportedProject")
        if fm.fileExists(atPath: nested.appendingPathComponent("Assets").path) { return nested }
        if fm.fileExists(atPath: AppPaths.unityProjectDir.appendingPathComponent("Assets").path) {
            return AppPaths.unityProjectDir
        }
        return nil
    }

    var isBuiltAppReady: Bool {
        FileManager.default.fileExists(atPath: LauncherSettings.shared.effectiveBuiltAppURL.path)
    }

    var gptkAppURL: URL? {
        let app = URL(fileURLWithPath: "/Applications/Game Porting Toolkit.app")
        return FileManager.default.fileExists(atPath: app.path) ? app : nil
    }

    var gptkLauncherURL: URL? {
        let candidates = [
            URL(fileURLWithPath: "/opt/homebrew/bin/gameportingtoolkit-no-hud"),
            URL(fileURLWithPath: "/opt/homebrew/bin/gameportingtoolkit"),
            URL(fileURLWithPath: "/usr/local/bin/gameportingtoolkit-no-hud")
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var isGPTKReady: Bool {
        gptkAppURL != nil && gptkLauncherURL != nil
    }

    func findWindowsExecutable(from sourceURL: URL?) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let sourceURL {
            if sourceURL.pathExtension.lowercased() != "zip" {
                candidates.append(sourceURL)
            }
        }
        candidates.append(AppPaths.extractedGameDir)
        for root in candidates {
            if let dataDir = ZipInspector.findDataDirectory(inside: root) {
                let parent = dataDir.deletingLastPathComponent()
                let exe = parent.appendingPathComponent("The Backrooms Game.exe")
                if fm.fileExists(atPath: exe.path) { return exe }
                if let items = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil),
                   let match = items.first(where: { $0.pathExtension.lowercased() == "exe" && !$0.lastPathComponent.lowercased().contains("crash") }) {
                    return match
                }
            }
        }
        return nil
    }

    // MARK: - Step 1: Extract Zip

    func extractGameZip(_ zipURL: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        runTask(label: "Extracting \(zipURL.lastPathComponent)") { log in
            let fm = FileManager.default
            if fm.fileExists(atPath: AppPaths.extractedGameDir.path) {
                try fm.removeItem(at: AppPaths.extractedGameDir)
            }
            try fm.createDirectory(at: AppPaths.extractedGameDir, withIntermediateDirectories: true)
            let status = try self.runStreaming(
                "/usr/bin/unzip",
                ["-o", zipURL.path, "-d", AppPaths.extractedGameDir.path],
                log: log
            )
            guard status == 0 else {
                throw NSError(domain: "Pipeline", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "unzip failed with exit code \(status)."])
            }
            guard let dataDir = ZipInspector.findDataDirectory(inside: AppPaths.extractedGameDir) else {
                throw NSError(domain: "Pipeline", code: 2, userInfo: [NSLocalizedDescriptionKey: "No Unity *_Data folder found after extracting."])
            }
            log("Extracted cleanly. Found \(dataDir.lastPathComponent).")
            return AppPaths.extractedGameDir
        } completion: { completion($0) }
    }

    // MARK: - Step 2: Download AssetRipper (macOS arm64)

    func downloadAssetRipper(completion: @escaping (Result<URL, Error>) -> Void) {
        runTask(label: "Checking latest AssetRipper macOS ARM64 release") { log in
            let apiURL = URL(string: "https://api.github.com/repos/AssetRipper/AssetRipper/releases/latest")!
            let apiData = try self.syncDownload(from: apiURL)
            guard let json = try JSONSerialization.jsonObject(with: apiData) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let assets = json["assets"] as? [[String: Any]],
                  let macAsset = assets.first(where: {
                      let name = ($0["name"] as? String ?? "").lowercased()
                      return name.contains("mac_arm64") && (name.hasSuffix(".tar.xz") || name.hasSuffix(".zip"))
                  }),
                  let assetName = macAsset["name"] as? String,
                  let urlString = macAsset["browser_download_url"] as? String,
                  let downloadURL = URL(string: urlString) else {
                throw NSError(domain: "Pipeline", code: 10, userInfo: [NSLocalizedDescriptionKey: "Could not locate AssetRipper macOS ARM64 release asset."])
            }

            log("Downloading AssetRipper \(tag) (\(assetName))…")
            let fm = FileManager.default
            try fm.createDirectory(at: AppPaths.toolsDir, withIntermediateDirectories: true)
            let archiveURL = AppPaths.toolsDir.appendingPathComponent(assetName)
            let binData = try self.syncDownload(from: downloadURL)
            try binData.write(to: archiveURL, options: .atomic)
            log("Downloaded \(ByteCountFormatter.string(fromByteCount: Int64(binData.count), countStyle: .file)). Extracting…")

            if fm.fileExists(atPath: AppPaths.assetRipperDir.path) {
                try fm.removeItem(at: AppPaths.assetRipperDir)
            }
            try fm.createDirectory(at: AppPaths.assetRipperDir, withIntermediateDirectories: true)

            let status: Int32
            if assetName.hasSuffix(".zip") {
                status = try self.runStreaming("/usr/bin/unzip", ["-o", archiveURL.path, "-d", AppPaths.assetRipperDir.path], log: log)
            } else {
                status = try self.runStreaming("/usr/bin/tar", ["-xf", archiveURL.path, "-C", AppPaths.assetRipperDir.path], log: log)
            }
            guard status == 0 else {
                throw NSError(domain: "Pipeline", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to extract \(assetName) (exit \(status))."])
            }

            // Clear quarantine flag on downloaded binary so macOS allows running it.
            _ = try? self.runStreaming("/usr/bin/xattr", ["-dr", "com.apple.quarantine", AppPaths.assetRipperDir.path], log: log)

            guard let executable = self.findAssetRipper() else {
                throw NSError(domain: "Pipeline", code: 11, userInfo: [NSLocalizedDescriptionKey: "AssetRipper extracted, but executable was not found inside Tools/AssetRipper."])
            }
            log("AssetRipper ready at \(executable.path)")
            return executable
        } completion: { completion($0) }
    }

    // MARK: - Step 3: Run AssetRipper Export

    func ripUnityProject(sourceURL: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        runTask(label: "Exporting Unity project with AssetRipper") { log in
            guard let ripper = self.findAssetRipper() else {
                throw NSError(domain: "Pipeline", code: 20, userInfo: [NSLocalizedDescriptionKey: "AssetRipper is not installed. Click 'Download AssetRipper' in Settings or Game Files."])
            }

            let gameRoot: URL
            if sourceURL.pathExtension.lowercased() == "zip" {
                if !self.isGameExtracted {
                    log("Extracting source zip first…")
                    let fm = FileManager.default
                    try? fm.removeItem(at: AppPaths.extractedGameDir)
                    try fm.createDirectory(at: AppPaths.extractedGameDir, withIntermediateDirectories: true)
                    let s = try self.runStreaming("/usr/bin/unzip", ["-o", sourceURL.path, "-d", AppPaths.extractedGameDir.path], log: log)
                    guard s == 0 else {
                        throw NSError(domain: "Pipeline", code: Int(s), userInfo: [NSLocalizedDescriptionKey: "Zip extraction failed (exit \(s))."])
                    }
                }
                gameRoot = AppPaths.extractedGameDir
            } else {
                gameRoot = sourceURL
            }

            guard let dataDir = ZipInspector.findDataDirectory(inside: gameRoot) else {
                throw NSError(domain: "Pipeline", code: 21, userInfo: [NSLocalizedDescriptionKey: "Could not locate Unity *_Data folder."])
            }

            let fm = FileManager.default
            if fm.fileExists(atPath: AppPaths.unityProjectDir.path) {
                try fm.removeItem(at: AppPaths.unityProjectDir)
            }
            try fm.createDirectory(at: AppPaths.unityProjectDir, withIntermediateDirectories: true)

            log("Starting \(ripper.lastPathComponent) in headless server mode on \(dataDir.lastPathComponent)…")
            let targetInput = dataDir.deletingLastPathComponent()
            let port = Int.random(in: 51000...59000)
            let serverURL = URL(string: "http://127.0.0.1:\(port)")!

            let proc = Process()
            proc.executableURL = ripper
            proc.arguments = ["--headless", "--port", "\(port)", "--log"]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            func hook(_ pipe: Pipe) {
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                    let lines = text.split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    for line in lines.suffix(8) {
                        log(line)
                    }
                }
            }
            hook(outPipe)
            hook(errPipe)

            self.currentProcess = proc
            try proc.run()
            defer {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if proc.isRunning { proc.terminate() }
                self.currentProcess = nil
            }

            // Wait for AssetRipper local HTTP server to come up.
            var ready = false
            for _ in 0..<60 {
                if !proc.isRunning { break }
                if self.checkServerReady(serverURL) {
                    ready = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard ready else {
                throw NSError(domain: "Pipeline", code: 22, userInfo: [NSLocalizedDescriptionKey: "AssetRipper headless server did not start on port \(port)."])
            }

            log("Loading game folder via AssetRipper API: \(targetInput.path)")
            try self.postForm(to: serverURL.appendingPathComponent("LoadFolder"), fields: ["path": targetInput.path])

            log("Exporting Unity project to \(AppPaths.unityProjectDir.path)…")
            try self.postForm(to: serverURL.appendingPathComponent("Export/UnityProject"), fields: ["path": AppPaths.unityProjectDir.path], timeout: 600)

            guard let exported = self.resolvedUnityProjectRoot else {
                throw NSError(domain: "Pipeline", code: 23, userInfo: [NSLocalizedDescriptionKey: "AssetRipper finished, but ExportedProject/Assets was not found in \(AppPaths.unityProjectDir.path)."])
            }
            log("Unity project exported to \(exported.path)")
            return exported
        } completion: { completion($0) }
    }

    // MARK: - Step 4: Build Native Apple Silicon + Metal App in Unity

    func buildWithUnity(target: BuildTarget, completion: @escaping (Result<URL, Error>) -> Void) {
        runTask(label: "Building native macOS app via Unity batchmode") { log in
            guard let projectRoot = self.resolvedUnityProjectRoot else {
                throw NSError(domain: "Pipeline", code: 30, userInfo: [NSLocalizedDescriptionKey: "Exported Unity project not found. Run AssetRipper first."])
            }
            guard let unity = self.preferredUnityEditor() else {
                throw NSError(domain: "Pipeline", code: 31, userInfo: [NSLocalizedDescriptionKey: "No Unity Editor found in /Applications/Unity/Hub/Editor/. Install Unity 2022 LTS or Unity 6 with Mac Build Support."])
            }

            if !unity.supportsNativeARM64 {
                log("Warning: Unity \(unity.version) predates 2021.2 (x86_64 macOS player). Install Unity 2022 LTS or Unity 6 for native ARM64.")
            }

            try FileManager.default.createDirectory(at: AppPaths.outputDir, withIntermediateDirectories: true)
            let editorDir = projectRoot.appendingPathComponent("Assets/Editor", isDirectory: true)
            try FileManager.default.createDirectory(at: editorDir, withIntermediateDirectories: true)

            let archCode: String
            switch target {
            case .universalMetal:
                archCode = """
                    #if UNITY_EDITOR_OSX
                    UnityEditor.OSXStandalone.UserBuildSettings.architecture = UnityEditor.Build.OSArchitecture.x64ARM64;
                    #endif
                """
            default:
                archCode = """
                    #if UNITY_EDITOR_OSX
                    UnityEditor.OSXStandalone.UserBuildSettings.architecture = UnityEditor.Build.OSArchitecture.ARM64;
                    #endif
                """
            }

            let outputPathEscaped = LauncherSettings.shared.effectiveBuiltAppURL.path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")

            let buildScript = """
            using System.Linq;
            using UnityEditor;
            using UnityEditor.Build.Reporting;
            using UnityEngine;
            using UnityEngine.Rendering;

            public static class BackroomsMacBuild
            {
                public static void Build()
                {
                    var scenes = EditorBuildSettings.scenes
                        .Where(s => s.enabled)
                        .Select(s => s.path)
                        .ToArray();
                    if (scenes.Length == 0)
                    {
                        scenes = AssetDatabase.FindAssets("t:Scene")
                            .Select(AssetDatabase.GUIDToAssetPath)
                            .ToArray();
                    }

                    PlayerSettings.companyName = "Pie On A Plate Productions";
                    PlayerSettings.productName = "The Backrooms Game";
                    PlayerSettings.SetGraphicsAPIs(BuildTarget.StandaloneOSX, new[] { GraphicsDeviceType.Metal });
                    PlayerSettings.SetUseDefaultGraphicsAPIs(BuildTarget.StandaloneOSX, false);
                    \(archCode)
                    PlayerSettings.fullScreenMode = FullScreenMode.FullScreenWindow;
                    PlayerSettings.resizableWindow = true;

                    var options = new BuildPlayerOptions
                    {
                        scenes = scenes,
                        locationPathName = "\(outputPathEscaped)",
                        target = BuildTarget.StandaloneOSX,
                        options = BuildOptions.None
                    };

                    var report = BuildPipeline.BuildPlayer(options);
                    if (report.summary.result != BuildResult.Succeeded)
                    {
                        Debug.LogError("BackroomsMacBuild failed: " + report.summary.result);
                        EditorApplication.Exit(1);
                    }
                    Debug.Log("BackroomsMacBuild succeeded: " + report.summary.outputPath);
                }
            }
            """
            let scriptURL = editorDir.appendingPathComponent("BackroomsMacBuild.cs")
            try buildScript.write(to: scriptURL, atomically: true, encoding: .utf8)
            log("Injected Build Script: \(scriptURL.lastPathComponent)")
            log("Running Unity \(unity.version) batchmode build (\(target.title))…")

            let unityLog = AppPaths.root.appendingPathComponent("unity-build.log")
            let beeCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/unity-bee")
            let xdgCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache")
            try? FileManager.default.createDirectory(at: beeCache, withIntermediateDirectories: true)
            let status = try self.runStreaming(
                unity.executableURL.path,
                [
                    "-quit",
                    "-batchmode",
                    "-nographics",
                    "-accept-apiupdate",
                    "-projectPath", projectRoot.path,
                    "-executeMethod", "BackroomsMacBuild.Build",
                    "-buildTarget", "OSXUniversal",
                    "-logFile", unityLog.path
                ],
                extraEnv: [
                    "XDG_CACHE_HOME": xdgCache.path,
                    "BEE_CACHE_DIRECTORY": beeCache.path
                ],
                log: log
            )

            guard status == 0, FileManager.default.fileExists(atPath: LauncherSettings.shared.effectiveBuiltAppURL.path) else {
                throw NSError(domain: "Pipeline", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Unity build exited with code \(status). Inspect unity-build.log or open the project in Unity Editor to resolve upgrade warnings."])
            }
            log("Native app ready: \(LauncherSettings.shared.effectiveBuiltAppURL.path)")
            return LauncherSettings.shared.effectiveBuiltAppURL
        } completion: { completion($0) }
    }

    // MARK: - Open Helpers

    func openAssetRipperInteractive() {
        guard let ripper = findAssetRipper() else {
            LogStore.shared.append("AssetRipper is not installed yet.")
            return
        }
        let proc = Process()
        proc.executableURL = ripper
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            LogStore.shared.append("Launched AssetRipper (\(ripper.lastPathComponent)). Export into \(AppPaths.unityProjectDir.path).")
        } catch {
            LogStore.shared.append("Failed to launch AssetRipper: \(error.localizedDescription)")
        }
    }

    func openProjectInUnity() {
        guard let unity = preferredUnityEditor(), let projectRoot = resolvedUnityProjectRoot else {
            LogStore.shared.append("Need both a Unity Editor and an exported Unity project first.")
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", unity.appURL.path, "--args", "-projectPath", projectRoot.path]
        try? proc.run()
        LogStore.shared.append("Opening \(projectRoot.lastPathComponent) in Unity \(unity.version)…")
    }

    func launchBuiltApp() {
        let appURL = LauncherSettings.shared.effectiveBuiltAppURL
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            LogStore.shared.append("Built app not found at \(appURL.path).")
            return
        }
        var args: [String] = []
        let s = LauncherSettings.shared
        args += ["-screen-fullscreen", s.fullscreen ? "1" : "0"]
        let res = ResolutionOption.presets[s.resolutionIndex]
        if res.width > 0 && res.height > 0 {
            args += ["-screen-width", "\(res.width)", "-screen-height", "\(res.height)"]
        }
        if s.forceMetal {
            args.append("-force-metal")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = [appURL.path, "--args"] + args
        do {
            try proc.run()
            LogStore.shared.append("Launching \(appURL.lastPathComponent) (\(args.joined(separator: " ")))")
        } catch {
            LogStore.shared.append("Failed to launch app: \(error.localizedDescription)")
        }
    }

    func launchViaGPTK(sourceURL: URL?) {
        guard let launcher = gptkLauncherURL, gptkAppURL != nil else {
            LogStore.shared.append("Game Porting Toolkit is not installed. Run: brew reinstall --cask game-porting-toolkit")
            return
        }
        guard let exe = findWindowsExecutable(from: sourceURL) else {
            LogStore.shared.append("Could not find The Backrooms Game.exe. Extract the zip first via Game files.")
            return
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let gptkPrefix = home.appendingPathComponent("GPTK")
        let winePrefix = home.appendingPathComponent(".wine")
        let prefix = fm.fileExists(atPath: gptkPrefix.path) ? gptkPrefix : (fm.fileExists(atPath: winePrefix.path) ? winePrefix : gptkPrefix)

        var gameArgs: [String] = []
        let s = LauncherSettings.shared
        gameArgs += ["-screen-fullscreen", s.fullscreen ? "1" : "0"]
        let res = ResolutionOption.presets[s.resolutionIndex]
        if res.width > 0 && res.height > 0 {
            gameArgs += ["-screen-width", "\(res.width)", "-screen-height", "\(res.height)"]
        }

        let proc = Process()
        proc.executableURL = launcher
        proc.arguments = [prefix.path, exe.path] + gameArgs
        proc.currentDirectoryURL = exe.deletingLastPathComponent()

        var env = ProcessInfo.processInfo.environment
        let wineBin = "/Applications/Game Porting Toolkit.app/Contents/Resources/wine/bin"
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(wineBin):/opt/homebrew/bin:\(currentPath)"
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        for pipe in [outPipe, errPipe] {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                for line in lines.suffix(6) {
                    LogStore.shared.append("[GPTK] \(line)")
                }
            }
        }

        do {
            try proc.run()
            LogStore.shared.append("▸ Launching via Game Porting Toolkit (D3DMetal): \(exe.lastPathComponent)")
            LogStore.shared.append("Prefix: \(prefix.path)")
        } catch {
            LogStore.shared.append("✖ Failed to launch GPTK: \(error.localizedDescription)")
        }
    }

    // MARK: - Internal Helpers

    private func runTask<T>(label: String, work: @escaping (@escaping (String) -> Void) throws -> T, completion: @escaping (Result<T, Error>) -> Void) {
        guard !isBusy else {
            completion(.failure(NSError(domain: "Pipeline", code: 99, userInfo: [NSLocalizedDescriptionKey: "Another task is already running."])))
            return
        }
        isBusy = true
        LogStore.shared.append("▸ \(label)")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let value = try work { line in
                    LogStore.shared.append(line)
                }
                DispatchQueue.main.async {
                    self.isBusy = false
                    completion(.success(value))
                }
            } catch {
                LogStore.shared.append("✖ \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.isBusy = false
                    completion(.failure(error))
                }
            }
        }
    }

    private func runStreaming(_ executable: String, _ args: [String], extraEnv: [String: String]? = nil, log: @escaping (String) -> Void) throws -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if let extraEnv {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnv { env[k] = v }
            proc.environment = env
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        func hook(_ pipe: Pipe) {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                for line in lines.suffix(12) {
                    log(line)
                }
            }
        }

        hook(outPipe)
        hook(errPipe)
        self.currentProcess = proc
        try proc.run()
        proc.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        self.currentProcess = nil
        return proc.terminationStatus
    }

    private func checkServerReady(_ url: URL) -> Bool {
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "GET"
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, response, _ in
            if let http = response as? HTTPURLResponse, (200...399).contains(http.statusCode) {
                ok = true
            }
            sem.signal()
        }.resume()
        sem.wait()
        return ok
    }

    private func postForm(to url: URL, fields: [String: String], timeout: TimeInterval = 180) throws {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = fields.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = encoded.data(using: .utf8)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)

        let sem = DispatchSemaphore(value: 0)
        var failure: Error?
        session.dataTask(with: req) { _, response, error in
            if let error {
                failure = error
            } else if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
                failure = NSError(domain: "Pipeline", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "AssetRipper API \(url.path) returned HTTP \(http.statusCode)."
                ])
            }
            sem.signal()
        }.resume()
        sem.wait()
        session.finishTasksAndInvalidate()
        if let failure { throw failure }
    }

    private func syncDownload(from url: URL) throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("TheBackroomsPort/1.0", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var result: Result<Data, Error>!
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error {
                result = .failure(error)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                result = .failure(NSError(domain: "Pipeline", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) downloading \(url.lastPathComponent)"]))
            } else if let data {
                result = .success(data)
            } else {
                result = .failure(NSError(domain: "Pipeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Empty response."]))
            }
            sem.signal()
        }.resume()
        sem.wait()
        return try result.get()
    }
}
