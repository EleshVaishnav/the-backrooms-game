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

            self.prepareProjectForUnity6(at: projectRoot, log: log)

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

    // MARK: - Unity 2019 -> Unity 6 Automated Upgrade Fixes

    private func prepareProjectForUnity6(at projectRoot: URL, log: @escaping (String) -> Void) {
        let fm = FileManager.default
        let pluginsDir = projectRoot.appendingPathComponent("Assets/Plugins")
        let backupDir = AppPaths.root.appendingPathComponent("DisabledPlugins", isDirectory: true)
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

        // 1. Move aside duplicate / obsolete 2019 DLLs (VRModule removed, TMP built into ugui, PostProcessing via UPM).
        let obsoleteDLLs = [
            "Unity.TextMeshPro.dll",
            "Unity.Postprocessing.Runtime.dll",
            "UnityEngine.SpatialTracking.dll",
            "UnityEngine.Purchasing.dll",
            "UnityEngine.XR.LegacyInputHelpers.dll",
            "Unity.Analytics.DataPrivacy.dll",
            "Unity.Timeline.dll"
        ]
        var movedCount = 0
        for dll in obsoleteDLLs {
            for name in [dll, dll + ".meta"] {
                let src = pluginsDir.appendingPathComponent(name)
                if fm.fileExists(atPath: src.path) {
                    let dst = backupDir.appendingPathComponent(name)
                    try? fm.removeItem(at: dst)
                    try? fm.moveItem(at: src, to: dst)
                    if name == dll { movedCount += 1 }
                }
            }
        }
        if movedCount > 0 {
            log("Upgrade fix: moved \(movedCount) obsolete 2019 plugin DLL(s) to DisabledPlugins.")
        }

        // 2. Ensure com.unity.postprocessing 3.5.4 is in Packages/manifest.json.
        let manifestURL = projectRoot.appendingPathComponent("Packages/manifest.json")
        if let data = try? Data(contentsOf: manifestURL),
           var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           var deps = json["dependencies"] as? [String: String],
           deps["com.unity.postprocessing"] != "3.5.4" {
            deps["com.unity.postprocessing"] = "3.5.4"
            json["dependencies"] = deps
            if let out = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
                try? out.write(to: manifestURL)
                log("Upgrade fix: added com.unity.postprocessing 3.5.4 to Packages/manifest.json.")
            }
        }

        // 3. Remap TextMeshPro + PostProcessing DLL script GUIDs to Unity 6 package scripts.
        let guidReplacements: [String: String] = [
            // TextMeshPro (67dfb1fdfb2b407222eda8e23ac8b724 -> com.unity.ugui TMP)
            "{fileID: -806885394, guid: 67dfb1fdfb2b407222eda8e23ac8b724, type: 3}": "{fileID: 11500000, guid: f4688fdb7df04437aeb418b961361dc5, type: 3}",
            "{fileID: -667331979, guid: 67dfb1fdfb2b407222eda8e23ac8b724, type: 3}": "{fileID: 11500000, guid: 71c1514a6bd24e1e882cebbe1904ce04, type: 3}",
            "{fileID: 2019389346, guid: 67dfb1fdfb2b407222eda8e23ac8b724, type: 3}": "{fileID: 11500000, guid: 84a92b25f83d49b9bc132d206b370281, type: 3}",
            "{fileID: -395462249, guid: 67dfb1fdfb2b407222eda8e23ac8b724, type: 3}": "{fileID: 11500000, guid: 2705215ac5b84b70bacc50632be6e391, type: 3}",
            "{fileID: -1936749209, guid: 67dfb1fdfb2b407222eda8e23ac8b724, type: 3}": "{fileID: 11500000, guid: ab2114bdc8544297b417dfefe9f1e410, type: 3}",
            // PostProcessing (e161fae64b898bc22624d03ed611378f -> com.unity.postprocessing)
            "{fileID: -2099961501, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 8e6292b2c06870d4495f009f912b9600, type: 3}",
            "{fileID: -1437917544, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 48a79b01ea5641d4aa6daa2e23605641, type: 3}",
            "{fileID: 735862483, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 6050e2d5de785ce4d931e4dbdbf2d755, type: 3}",
            "{fileID: -472490013, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: adb84e30e02715445aeb9959894e3b4d, type: 3}",
            "{fileID: -715236736, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 40b924e2dad56384a8df2a1e111bb675, type: 3}",
            "{fileID: 359755753, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: c1cb7e9e120078f43bce4f0b1be547a7, type: 3}",
            "{fileID: 1215290129, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: d65e486e4de6e5448a8fbb43dc8756a0, type: 3}",
            "{fileID: -2131055571, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: b94fcd11afffcb142908bfcb1e261fba, type: 3}",
            "{fileID: -1865918427, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: b3f6f3f7c722b4544b97e3c75840aa33, type: 3}",
            "{fileID: -695574760, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 30f4b897495c7ad40b2d47143e02aaba, type: 3}",
            "{fileID: -1529857597, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 948f4100a11a5c24981795d21301da5c, type: 3}",
            "{fileID: 708136152, guid: e161fae64b898bc22624d03ed611378f, type: 3}": "{fileID: 11500000, guid: 8b9a305e18de0c04dbd257a21cd47087, type: 3}"
        ]
        let assetsDir = projectRoot.appendingPathComponent("Assets")
        var remappedFiles = 0
        if let enumerator = fm.enumerator(at: assetsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard ext == "unity" || ext == "asset" || ext == "prefab" else { continue }
                guard var text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let orig = text
                for (old, new) in guidReplacements {
                    text = text.replacingOccurrences(of: old, with: new)
                }
                if text != orig {
                    try? text.write(to: url, atomically: true, encoding: .utf8)
                    remappedFiles += 1
                }
            }
        }
        if remappedFiles > 0 {
            log("Upgrade fix: remapped TMP & PostProcessing GUIDs in \(remappedFiles) file(s).")
        }

        // 4. Patch legacy Standard Assets APIs removed in Unity 6.
        let patches: [(String, String, String)] = [
            (
                "Assets/Plugins/Assembly-CSharp-firstpass/ForcedReset.cs",
                "using UnityEngine.SceneManagement;\nusing UnityStandardAssets.CrossPlatformInput;\n\n[RequireComponent(typeof(GUITexture))]",
                "using UnityEngine.SceneManagement;\nusing UnityEngine.UI;\nusing UnityStandardAssets.CrossPlatformInput;\n\n[RequireComponent(typeof(Image))]"
            ),
            (
                "Assets/Plugins/Assembly-CSharp-firstpass/UnityStandardAssets/Utility/SimpleActivatorMenu.cs",
                "using UnityEngine;\n\nnamespace UnityStandardAssets.Utility\n{\n\tpublic class SimpleActivatorMenu : MonoBehaviour\n\t{\n\t\tpublic GUIText camSwitchButton;",
                "using UnityEngine;\nusing UnityEngine.UI;\n\nnamespace UnityStandardAssets.Utility\n{\n\tpublic class SimpleActivatorMenu : MonoBehaviour\n\t{\n\t\tpublic Text camSwitchButton;"
            ),
            (
                "Assets/Plugins/Assembly-CSharp-firstpass/EventSystemChecker.cs",
                "obj.AddComponent<StandaloneInputModule>().forceModuleActive = true;",
                "obj.AddComponent<StandaloneInputModule>();"
            )
        ]
        var patchedCount = 0
        for (rel, old, new) in patches {
            let fileURL = projectRoot.appendingPathComponent(rel)
            if let text = try? String(contentsOf: fileURL, encoding: .utf8), text.contains(old) {
                try? text.replacingOccurrences(of: old, with: new).write(to: fileURL, atomically: true, encoding: .utf8)
                patchedCount += 1
            }
        }
        if patchedCount > 0 {
            log("Upgrade fix: patched \(patchedCount) legacy Standard Assets script(s) for Unity 6.")
        }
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
