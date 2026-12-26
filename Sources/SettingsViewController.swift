import AppKit
import UniformTypeIdentifiers

/// Settings sheet matching GTA V Port's evenly dimmed backdrop + grouped frosted rows.
final class SettingsViewController: NSViewController {
    var onSettingsChanged: (() -> Void)?

    private let resolutionPopup = NSPopUpButton()
    private let fullscreenSwitch = NSSwitch()
    private let metalSwitch = NSSwitch()
    private let unityPathLabel = NSTextField(labelWithString: "")
    private let ripperPathLabel = NSTextField(labelWithString: "")
    private let outputPathLabel = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 540))
        Theme.pin(Theme.dimmedBackdrop(), to: root)

        let title = NSTextField(labelWithString: "Settings")
        title.font = Theme.display(26, .heavy)
        title.textColor = Theme.text

        let doneBtn = GlassActionButton(title: "Done", accent: true)
        doneBtn.actionHandler = { [weak self] in self?.dismiss(nil) }

        let header = NSStackView(views: [title, NSView(), doneBtn])
        header.orientation = .horizontal
        header.alignment = .centerY

        // Graphics & Display Group
        resolutionPopup.addItems(withTitles: ResolutionOption.presets.map(\.label))
        resolutionPopup.selectItem(at: LauncherSettings.shared.resolutionIndex)
        resolutionPopup.target = self
        resolutionPopup.action = #selector(resolutionChanged)

        fullscreenSwitch.state = LauncherSettings.shared.fullscreen ? .on : .off
        fullscreenSwitch.target = self
        fullscreenSwitch.action = #selector(fullscreenChanged)

        metalSwitch.state = LauncherSettings.shared.forceMetal ? .on : .off
        metalSwitch.target = self
        metalSwitch.action = #selector(metalChanged)

        let displayCard = makeSectionCard(title: "GRAPHICS & LAUNCH", rows: [
            makeRow(title: "Resolution", detail: "Passed to the native app via -screen-width / -screen-height", trailing: resolutionPopup),
            makeRow(title: "Launch in fullscreen", detail: "Matches macOS fullscreen behavior on Play", trailing: fullscreenSwitch),
            makeRow(title: "Force Metal renderer", detail: "Passes -force-metal for Apple Silicon GPU", trailing: metalSwitch)
        ])

        // Toolchain Group
        let unityBtn = GlassActionButton(title: "Choose…")
        unityBtn.actionHandler = { [weak self] in self?.chooseUnityEditor() }

        let ripperBtn = GlassActionButton(title: "Download", symbol: "arrow.down.circle")
        ripperBtn.actionHandler = { [weak self] in self?.downloadRipper() }

        let outputBtn = GlassActionButton(title: "Reveal")
        outputBtn.actionHandler = {
            NSWorkspace.shared.activateFileViewerSelecting([AppPaths.outputDir])
        }

        let toolchainCard = makeSectionCard(title: "TOOLCHAIN", rows: [
            makeRow(title: "Unity Editor (2021.2+ for ARM64)", detailLabel: unityPathLabel, trailing: unityBtn),
            makeRow(title: "AssetRipper (macOS ARM64)", detailLabel: ripperPathLabel, trailing: ripperBtn),
            makeRow(title: "Output .app Bundle", detailLabel: outputPathLabel, trailing: outputBtn)
        ])

        // Actions Row
        let openSupportBtn = GlassActionButton(title: "Open Workspace Folder", symbol: "folder")
        openSupportBtn.actionHandler = {
            NSWorkspace.shared.open(AppPaths.root)
        }

        let copyLogBtn = GlassActionButton(title: "Copy Log", symbol: "doc.on.doc")
        copyLogBtn.actionHandler = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(LogStore.shared.fullText, forType: .string)
            LogStore.shared.append("Copied full log to clipboard.")
        }

        let resetBtn = GlassActionButton(title: "Reset Paths", symbol: "arrow.counterclockwise")
        resetBtn.tint = Theme.warning
        resetBtn.actionHandler = { [weak self] in
            LauncherSettings.shared.resetPaths()
            self?.refreshPaths()
            self?.onSettingsChanged?()
            LogStore.shared.append("Saved paths reset to defaults.")
        }

        let footer = NSStackView(views: [openSupportBtn, copyLogBtn, resetBtn, NSView()])
        footer.orientation = .horizontal
        footer.spacing = 8

        let stack = NSStackView(views: [header, displayCard, toolchainCard, footer])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -22)
        ])

        self.view = root
        refreshPaths()
    }

    private func makeSectionCard(title: String, rows: [NSView]) -> NSView {
        let panel = Theme.panel(cornerRadius: 16)
        let head = NSTextField(labelWithString: title)
        head.font = Theme.mono(10.5, .semibold)
        head.textColor = Theme.tertiaryText

        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .width
        col.spacing = 10
        col.addArrangedSubview(head)

        for (idx, row) in rows.enumerated() {
            if idx > 0 {
                let sep = NSView()
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
                sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
                col.addArrangedSubview(sep)
            }
            col.addArrangedSubview(row)
        }

        col.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            col.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            col.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),
            col.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14)
        ])
        return panel
    }

    private func makeRow(title: String, detail: String? = nil, detailLabel: NSTextField? = nil, trailing: NSView) -> NSView {
        let t = NSTextField(labelWithString: title)
        t.font = Theme.body(13.5, .semibold)
        t.textColor = Theme.text

        let d = detailLabel ?? NSTextField(labelWithString: detail ?? "")
        d.font = Theme.body(11.5)
        d.textColor = Theme.secondaryText
        d.lineBreakMode = .byTruncatingMiddle

        let textCol = NSStackView(views: [t, d])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 2

        trailing.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [textCol, trailing])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func refreshPaths() {
        if let u = PipelineService.shared.preferredUnityEditor() {
            unityPathLabel.stringValue = "Unity \(u.version) · \(u.supportsNativeARM64 ? "Native ARM64" : "x86_64 only")"
        } else {
            unityPathLabel.stringValue = "Not detected in /Applications/Unity/Hub/Editor/"
        }

        if let r = PipelineService.shared.findAssetRipper() {
            ripperPathLabel.stringValue = r.path
        } else {
            ripperPathLabel.stringValue = "Not installed (click Download for macOS ARM64)"
        }

        outputPathLabel.stringValue = LauncherSettings.shared.effectiveBuiltAppURL.path
    }

    @objc private func resolutionChanged() {
        LauncherSettings.shared.resolutionIndex = resolutionPopup.indexOfSelectedItem
        onSettingsChanged?()
    }

    @objc private func fullscreenChanged() {
        LauncherSettings.shared.fullscreen = (fullscreenSwitch.state == .on)
        onSettingsChanged?()
    }

    @objc private func metalChanged() {
        LauncherSettings.shared.forceMetal = (metalSwitch.state == .on)
        onSettingsChanged?()
    }

    private func chooseUnityEditor() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.message = "Select Unity.app (2021.2+ recommended for native ARM64 + Metal)"
        panel.beginSheetModal(for: view.window!) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            LauncherSettings.shared.unityEditorURL = url
            self?.refreshPaths()
            self?.onSettingsChanged?()
        }
    }

    private func downloadRipper() {
        ripperPathLabel.stringValue = "Downloading latest AssetRipper macOS ARM64…"
        PipelineService.shared.downloadAssetRipper { [weak self] res in
            switch res {
            case .success(let url):
                self?.ripperPathLabel.stringValue = url.path
            case .failure(let err):
                self?.ripperPathLabel.stringValue = err.localizedDescription
            }
            self?.onSettingsChanged?()
        }
    }
}
