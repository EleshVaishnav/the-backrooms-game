import AppKit
import UniformTypeIdentifiers

/// Sheet mirroring GTA V Port's GameFilesViewController:
/// lets the user choose the Windows zip/folder, displays Unity Mono verification checks,
/// and provides direct Extract / Download AssetRipper / Rip Project / Open in Unity actions.
final class GameFilesViewController: NSViewController {
    var report: GameFilesReport?
    var onSourceChanged: ((URL) -> Void)?
    var onRefreshRequested: (() -> Void)?

    private let stack = NSStackView()
    private let checklistStack = NSStackView()
    private let sourcePathLabel = NSTextField(labelWithString: "No source selected")
    private let statusBanner = NSTextField(wrappingLabelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 520))
        Theme.pin(Theme.dimmedBackdrop(), to: root)

        let title = NSTextField(labelWithString: "Game files")
        title.font = Theme.display(26, .heavy)
        title.textColor = Theme.text

        let doneBtn = GlassActionButton(title: "Done", accent: true)
        doneBtn.actionHandler = { [weak self] in self?.dismiss(nil) }

        let header = NSStackView(views: [title, NSView(), doneBtn])
        header.orientation = .horizontal
        header.alignment = .centerY

        // Source Card
        let sourcePanel = Theme.panel(cornerRadius: 16)
        let sourceTitle = NSTextField(labelWithString: "SOURCE ARCHIVE OR FOLDER")
        sourceTitle.font = Theme.mono(10.5, .semibold)
        sourceTitle.textColor = Theme.tertiaryText

        sourcePathLabel.font = Theme.mono(11.5)
        sourcePathLabel.textColor = Theme.secondaryText
        sourcePathLabel.lineBreakMode = .byTruncatingMiddle

        let chooseZipBtn = GlassActionButton(title: "Choose zip…", symbol: "doc.zipper", accent: true)
        chooseZipBtn.actionHandler = { [weak self] in self?.chooseSource(allowZip: true) }

        let chooseFolderBtn = GlassActionButton(title: "Choose folder…", symbol: "folder")
        chooseFolderBtn.actionHandler = { [weak self] in self?.chooseSource(allowZip: false) }

        let revealBtn = GlassActionButton(title: "Reveal", symbol: "arrow.up.right.square")
        revealBtn.actionHandler = { [weak self] in
            if let url = self?.report?.sourceURL ?? LauncherSettings.shared.sourceURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }

        let sourceBtns = NSStackView(views: [chooseZipBtn, chooseFolderBtn, revealBtn, NSView()])
        sourceBtns.orientation = .horizontal
        sourceBtns.spacing = 8

        let sourceInner = NSStackView(views: [sourceTitle, sourcePathLabel, sourceBtns])
        sourceInner.orientation = .vertical
        sourceInner.alignment = .leading
        sourceInner.spacing = 8
        sourceInner.translatesAutoresizingMaskIntoConstraints = false
        sourcePanel.addSubview(sourceInner)
        NSLayoutConstraint.activate([
            sourceInner.leadingAnchor.constraint(equalTo: sourcePanel.leadingAnchor, constant: 16),
            sourceInner.trailingAnchor.constraint(equalTo: sourcePanel.trailingAnchor, constant: -16),
            sourceInner.topAnchor.constraint(equalTo: sourcePanel.topAnchor, constant: 14),
            sourceInner.bottomAnchor.constraint(equalTo: sourcePanel.bottomAnchor, constant: -14)
        ])

        // Checklist Card
        let checkPanel = Theme.panel(cornerRadius: 16)
        checklistStack.orientation = .vertical
        checklistStack.alignment = .width
        checklistStack.spacing = 10
        checklistStack.translatesAutoresizingMaskIntoConstraints = false
        checkPanel.addSubview(checklistStack)
        NSLayoutConstraint.activate([
            checklistStack.leadingAnchor.constraint(equalTo: checkPanel.leadingAnchor, constant: 16),
            checklistStack.trailingAnchor.constraint(equalTo: checkPanel.trailingAnchor, constant: -16),
            checklistStack.topAnchor.constraint(equalTo: checkPanel.topAnchor, constant: 14),
            checklistStack.bottomAnchor.constraint(equalTo: checkPanel.bottomAnchor, constant: -14)
        ])

        // Pipeline Tools Card
        let toolsPanel = Theme.panel(cornerRadius: 16)
        let toolsTitle = NSTextField(labelWithString: "NATIVE METAL PIPELINE ACTIONS")
        toolsTitle.font = Theme.mono(10.5, .semibold)
        toolsTitle.textColor = Theme.tertiaryText

        let extractBtn = GlassActionButton(title: "Extract zip", symbol: "archivebox.fill")
        extractBtn.actionHandler = { [weak self] in self?.extractZip() }

        let downloadRipperBtn = GlassActionButton(title: "Download AssetRipper", symbol: "arrow.down.circle.fill")
        downloadRipperBtn.actionHandler = { [weak self] in self?.downloadRipper() }

        let openRipperBtn = GlassActionButton(title: "Open AssetRipper", symbol: "wrench.and.screwdriver.fill")
        openRipperBtn.actionHandler = { PipelineService.shared.openAssetRipperInteractive() }

        let openUnityBtn = GlassActionButton(title: "Open in Unity", symbol: "cube.fill")
        openUnityBtn.actionHandler = { PipelineService.shared.openProjectInUnity() }

        let row1 = NSStackView(views: [extractBtn, downloadRipperBtn, NSView()])
        row1.orientation = .horizontal
        row1.spacing = 8

        let row2 = NSStackView(views: [openRipperBtn, openUnityBtn, NSView()])
        row2.orientation = .horizontal
        row2.spacing = 8

        statusBanner.font = Theme.body(12)
        statusBanner.textColor = Theme.secondaryText

        let toolsInner = NSStackView(views: [toolsTitle, row1, row2, statusBanner])
        toolsInner.orientation = .vertical
        toolsInner.alignment = .leading
        toolsInner.spacing = 10
        toolsInner.translatesAutoresizingMaskIntoConstraints = false
        toolsPanel.addSubview(toolsInner)
        NSLayoutConstraint.activate([
            toolsInner.leadingAnchor.constraint(equalTo: toolsPanel.leadingAnchor, constant: 16),
            toolsInner.trailingAnchor.constraint(equalTo: toolsPanel.trailingAnchor, constant: -16),
            toolsInner.topAnchor.constraint(equalTo: toolsPanel.topAnchor, constant: 14),
            toolsInner.bottomAnchor.constraint(equalTo: toolsPanel.bottomAnchor, constant: -14)
        ])

        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(sourcePanel)
        stack.addArrangedSubview(checkPanel)
        stack.addArrangedSubview(toolsPanel)
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -22)
        ])

        self.view = root
        refresh()
    }

    func refresh() {
        sourcePathLabel.stringValue = report?.sourceURL.path ?? LauncherSettings.shared.sourceURL?.path ?? "No file selected yet."
        checklistStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let head = NSTextField(labelWithString: "VERIFICATION & COMPATIBILITY")
        head.font = Theme.mono(10.5, .semibold)
        head.textColor = Theme.tertiaryText
        checklistStack.addArrangedSubview(head)

        if let checks = report?.checks {
            for item in checks {
                checklistStack.addArrangedSubview(makeCheckRow(item))
            }
        } else {
            let empty = NSTextField(labelWithString: "Pick The_Backrooms_Game_Windows_64bit.zip or its extracted folder to inspect it.")
            empty.font = Theme.body(13)
            empty.textColor = Theme.secondaryText
            checklistStack.addArrangedSubview(empty)
        }

        let ripperState = PipelineService.shared.findAssetRipper() != nil ? "AssetRipper installed" : "AssetRipper missing"
        let unity = PipelineService.shared.preferredUnityEditor()
        let unityState = unity.map { "Unity \($0.version)" } ?? "Unity Editor not found"
        statusBanner.stringValue = "\(ripperState) · \(unityState)"
    }

    private func makeCheckRow(_ item: GameFilesReport.CheckItem) -> NSView {
        let (symbol, color): (String, NSColor) = switch item.status {
        case .ok: ("checkmark.circle.fill", Theme.ok)
        case .warning: ("exclamationmark.triangle.fill", Theme.warning)
        case .problem: ("xmark.octagon.fill", Theme.problem)
        }
        let icon = NSImageView(image: Theme.symbol(symbol, size: 15, weight: .semibold) ?? NSImage())
        icon.contentTintColor = color
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18)
        ])

        let title = NSTextField(labelWithString: item.title)
        title.font = Theme.body(13.5, .semibold)
        title.textColor = Theme.text

        let detail = NSTextField(labelWithString: item.detail)
        detail.font = Theme.body(12)
        detail.textColor = Theme.secondaryText
        detail.lineBreakMode = .byTruncatingMiddle

        let textCol = NSStackView(views: [title, detail])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1

        let row = NSStackView(views: [icon, textCol])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func chooseSource(allowZip: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = allowZip
        panel.canChooseDirectories = !allowZip
        panel.allowsMultipleSelection = false
        if allowZip {
            panel.allowedContentTypes = [.zip]
            panel.message = "Select The_Backrooms_Game_Windows_64bit.zip"
        } else {
            panel.message = "Select the extracted folder containing *_Data"
        }
        panel.beginSheetModal(for: view.window!) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            LauncherSettings.shared.sourceURL = url
            self?.onSourceChanged?(url)
            self?.refresh()
        }
    }

    private func extractZip() {
        guard let url = report?.sourceURL ?? LauncherSettings.shared.sourceURL, url.pathExtension.lowercased() == "zip" else {
            statusBanner.stringValue = "Select a .zip archive first."
            return
        }
        statusBanner.stringValue = "Extracting…"
        PipelineService.shared.extractGameZip(url) { [weak self] res in
            switch res {
            case .success(let dir):
                self?.statusBanner.stringValue = "Extracted to \(dir.lastPathComponent)."
            case .failure(let err):
                self?.statusBanner.stringValue = err.localizedDescription
            }
            self?.onRefreshRequested?()
        }
    }

    private func downloadRipper() {
        statusBanner.stringValue = "Downloading AssetRipper macOS ARM64…"
        PipelineService.shared.downloadAssetRipper { [weak self] res in
            switch res {
            case .success:
                self?.statusBanner.stringValue = "AssetRipper installed and ready."
            case .failure(let err):
                self?.statusBanner.stringValue = err.localizedDescription
            }
            self?.refresh()
            self?.onRefreshRequested?()
        }
    }
}
