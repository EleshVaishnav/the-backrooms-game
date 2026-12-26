import AppKit

final class MainViewController: NSViewController {
    private let homeView = HomeView()
    private var currentReport: GameFilesReport?
    private var mode: LauncherMode = LauncherSettings.shared.mode
    private var buildTarget: BuildTarget = LauncherSettings.shared.buildTarget

    override func loadView() {
        self.view = homeView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        wireActions()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLogUpdate(_:)),
            name: LogStore.didAppendNotification,
            object: nil
        )

        LogStore.shared.append("Backrooms Port \(Theme.appVersion) on macOS \(DeviceSummary.macOSVersion)")
        LogStore.shared.append("Native AppKit launcher · Apple Silicon Metal pipeline.")
        LogStore.shared.append("Device: \(DeviceSummary.line)")

        // Auto-detect source zip or folder on first launch.
        if let saved = LauncherSettings.shared.sourceURL, FileManager.default.fileExists(atPath: saved.path) {
            inspectSource(saved)
        } else if let detected = ZipInspector.autoDetectSource() {
            LauncherSettings.shared.sourceURL = detected
            LogStore.shared.append("Auto-detected game archive: \(detected.path)")
            inspectSource(detected)
        } else {
            refreshUI()
        }

        logToolchainSummary()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func wireActions() {
        homeView.onFiles = { [weak self] in self?.presentGameFiles() }
        homeView.onMode = { [weak self] idx in
            guard let self, let chosen = LauncherMode(rawValue: idx) else { return }
            self.mode = chosen
            LauncherSettings.shared.mode = chosen
            self.refreshUI()
        }
        homeView.onTarget = { [weak self] idx in
            guard let self, let chosen = BuildTarget(rawValue: idx) else { return }
            self.buildTarget = chosen
            LauncherSettings.shared.buildTarget = chosen
            self.refreshUI()
        }
        homeView.playButton.actionHandler = { [weak self] in self?.handlePrimaryAction() }
        homeView.folderButton.actionHandler = { NSWorkspace.shared.open(AppPaths.root) }
        homeView.clearLogButton.actionHandler = { LogStore.shared.clear() }
        homeView.settingsButton.actionHandler = { [weak self] in self?.presentSettings() }
    }

    func presentSettings() {
        let vc = SettingsViewController()
        vc.onSettingsChanged = { [weak self] in self?.refreshUI() }
        presentAsSheet(vc)
    }

    private func presentGameFiles() {
        let vc = GameFilesViewController()
        vc.report = currentReport
        vc.onSourceChanged = { [weak self] url in
            self?.inspectSource(url)
        }
        vc.onRefreshRequested = { [weak self] in
            self?.refreshUI()
        }
        presentAsSheet(vc)
    }

    private func inspectSource(_ url: URL) {
        homeView.setFiles(.busy, title: "Checking game files…", detail: url.lastPathComponent)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ZipInspector.inspect(url: url) }
            DispatchQueue.main.async {
                switch result {
                case .success(let report):
                    self.currentReport = report
                    LogStore.shared.append("Verified \(report.gameName) (Unity \(report.unityVersion), \(report.isMono ? "Mono" : "non-Mono"), \(report.fileCount) files, \(report.formattedSize)).")
                case .failure(let error):
                    self.currentReport = nil
                    LogStore.shared.append("✖ Could not inspect \(url.lastPathComponent): \(error.localizedDescription)")
                }
                self.refreshUI()
            }
        }
    }

    private func logToolchainSummary() {
        let ripper = PipelineService.shared.findAssetRipper()
        let unity = PipelineService.shared.preferredUnityEditor()
        let gptk = PipelineService.shared.isGPTKReady
        LogStore.shared.append("AssetRipper: \(ripper?.path ?? "not installed")")
        LogStore.shared.append("Unity Editor: \(unity.map { "\($0.version) (\($0.supportsNativeARM64 ? "ARM64 capable" : "x86_64 only"))" } ?? "not installed")")
        LogStore.shared.append("GPTK (D3DMetal): \(gptk ? "ready" : "not installed")")
        LogStore.shared.append("Built App: \(PipelineService.shared.isBuiltAppReady ? LauncherSettings.shared.effectiveBuiltAppURL.path : "not built yet")")
    }

    private func refreshUI() {
        let busy = PipelineService.shared.isBusy
        homeView.setMode(mode, target: buildTarget, enabled: !busy)

        if busy {
            homeView.setFiles(.busy, title: "Working…", detail: "See live build log on the right")
            homeView.playButton.isEnabled = false
            homeView.playButton.title = "Working…"
            homeView.playButton.symbolName = "hourglass"
            return
        }

        // Update Game Files card
        if let report = currentReport {
            if report.isReady {
                let stateLabel = report.isZip ? "Archive verified" : "Folder verified"
                homeView.setFiles(
                    .ready,
                    title: "\(report.gameName) · Unity \(report.unityVersion)",
                    detail: "\(stateLabel) · Mono · \(report.formattedSize) · \(report.fileCount) files"
                )
            } else {
                homeView.setFiles(
                    .problem,
                    title: report.gameName.isEmpty ? "Unrecognized files" : report.gameName,
                    detail: "Expected Unity Mono build with Assembly-CSharp.dll"
                )
            }
        } else {
            homeView.setFiles(
                .attention,
                title: "Choose game files",
                detail: "Pick The_Backrooms_Game_Windows_64bit.zip or folder"
            )
        }

        // Update Primary Action Button & Status Line
        let hasBuilt = PipelineService.shared.isBuiltAppReady
        let hasGPTK = PipelineService.shared.isGPTKReady
        let hasWindowsExe = PipelineService.shared.findWindowsExecutable(from: currentReport?.sourceURL) != nil
        let hasProject = PipelineService.shared.isProjectRipped
        let hasSource = currentReport?.isReady == true
        let hasRipper = PipelineService.shared.findAssetRipper() != nil
        let hasUnity = PipelineService.shared.preferredUnityEditor() != nil

        switch mode {
        case .play:
            homeView.playButton.isEnabled = true
            if hasBuilt {
                homeView.playButton.title = "Play"
                homeView.playButton.symbolName = "play.fill"
                let res = ResolutionOption.presets[LauncherSettings.shared.resolutionIndex].label
                statusLine("Native ARM64 · \(res) · \(LauncherSettings.shared.forceMetal ? "Metal" : "Default GPU")")
            } else if hasGPTK && hasWindowsExe {
                homeView.playButton.title = "Play (D3DMetal)"
                homeView.playButton.symbolName = "play.fill"
                let res = ResolutionOption.presets[LauncherSettings.shared.resolutionIndex].label
                statusLine("Ready via Game Porting Toolkit · \(res)")
            } else if hasSource && !hasRipper && !hasProject {
                homeView.playButton.title = "Set Up & Play"
                homeView.playButton.symbolName = "arrow.down.circle.fill"
                statusLine("Not built yet · Click to switch to Rebuild & download AssetRipper.")
            } else if hasSource && !hasProject {
                homeView.playButton.title = "Extract & Rip"
                homeView.playButton.symbolName = "wand.and.stars"
                statusLine("Not built yet · Click to switch to Rebuild & rip Unity project.")
            } else if hasSource {
                homeView.playButton.title = "Build to Play"
                homeView.playButton.symbolName = "hammer.fill"
                statusLine(hasUnity ? "Ready to compile native ARM64 + Metal app." : "Install Unity 2022 LTS / Unity 6 to finish native build.")
            } else {
                homeView.playButton.title = "Choose Game Files"
                homeView.playButton.symbolName = "folder.badge.plus"
                statusLine("Pick The_Backrooms_Game_Windows_64bit.zip or extracted folder.")
            }

        case .rebuild:
            if !hasSource {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Choose Game Files"
                homeView.playButton.symbolName = "folder.badge.plus"
                statusLine("Step 1 of 3 · Select the Windows zip archive.")
            } else if !hasRipper && !hasProject {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Download AssetRipper"
                homeView.playButton.symbolName = "arrow.down.circle.fill"
                statusLine("AssetRipper macOS ARM64 is needed to export the Unity project.")
            } else if !hasProject {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Extract & Rip Project"
                homeView.playButton.symbolName = "wand.and.stars"
                statusLine("Step 2 of 3 · Unpacks zip and runs AssetRipper.")
            } else if buildTarget == .ripOnly {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Re-Rip Project"
                homeView.playButton.symbolName = "arrow.clockwise"
                statusLine("Unity project ready at UnityProject/.")
            } else if !hasUnity {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Open Workspace"
                homeView.playButton.symbolName = "folder.fill"
                statusLine("Project ripped · Install Unity 2022 LTS / Unity 6 to build ARM64.")
            } else {
                homeView.playButton.isEnabled = true
                homeView.playButton.title = "Build Native App"
                homeView.playButton.symbolName = "hammer.fill"
                statusLine("Step 3 of 3 · Builds \(buildTarget.title) via Unity batchmode.")
            }
        }
    }

    private func statusLine(_ text: String) {
        homeView.statusLabel.stringValue = text
    }

    private func handlePrimaryAction() {
        if mode == .play {
            if PipelineService.shared.isBuiltAppReady {
                PipelineService.shared.launchBuiltApp()
                return
            }
            if PipelineService.shared.isGPTKReady,
               PipelineService.shared.findWindowsExecutable(from: currentReport?.sourceURL) != nil {
                PipelineService.shared.launchViaGPTK(sourceURL: currentReport?.sourceURL)
                return
            }
            // Switch smoothly into Rebuild Native and execute the next needed step instead of doing nothing.
            mode = .rebuild
            LauncherSettings.shared.mode = .rebuild
            LogStore.shared.append("No native .app or Game Porting Toolkit found — switching to Rebuild Native pipeline.")
            refreshUI()
        }

        switch mode {
        case .play:
            PipelineService.shared.launchBuiltApp()

        case .rebuild:
            guard let report = currentReport, report.isReady else {
                presentGameFiles()
                return
            }
            let hasRipper = PipelineService.shared.findAssetRipper() != nil
            let hasProject = PipelineService.shared.isProjectRipped
            let hasUnity = PipelineService.shared.preferredUnityEditor() != nil

            if !hasRipper && !hasProject {
                refreshUIForBusy()
                PipelineService.shared.downloadAssetRipper { [weak self] _ in
                    self?.refreshUI()
                }
            } else if !hasProject || buildTarget == .ripOnly {
                refreshUIForBusy()
                PipelineService.shared.ripUnityProject(sourceURL: report.sourceURL) { [weak self] _ in
                    self?.refreshUI()
                }
            } else if !hasUnity {
                LogStore.shared.append("Install Unity Hub + Unity 2022 LTS (or Unity 6) with Mac Build Support to compile ARM64 + Metal.")
                NSWorkspace.shared.open(AppPaths.unityProjectDir)
            } else {
                refreshUIForBusy()
                PipelineService.shared.buildWithUnity(target: buildTarget) { [weak self] res in
                    if case .success = res {
                        self?.mode = .play
                        LauncherSettings.shared.mode = .play
                    }
                    self?.refreshUI()
                }
            }
        }
    }

    private func refreshUIForBusy() {
        homeView.setMode(mode, target: buildTarget, enabled: false)
        homeView.setFiles(.busy, title: "Working…", detail: "See live build log on the right")
        homeView.playButton.isEnabled = false
        homeView.playButton.title = "Working…"
        homeView.playButton.symbolName = "hourglass"
    }

    @objc private func handleLogUpdate(_ note: Notification) {
        if note.userInfo?["cleared"] as? Bool == true {
            homeView.setLogText("")
        } else if let line = note.userInfo?["line"] as? String {
            homeView.appendLogLine(line)
        }
    }
}
