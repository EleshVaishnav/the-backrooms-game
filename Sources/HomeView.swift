import AppKit

/// Exact layout mirror of GTA V Port's HomeView:
/// - Full-bleed atmospheric backdrop darkened on the left
/// - Left column (320–430pt): header (icon + title + subtitle), Game files glass card,
///   2-up Mode cards, Target chips row, glowing amber capsule Play/Build button, monospaced device info
/// - Right column: top-right circular glass icon buttons (Folder, Clear Log, Settings)
///   and a frosted glass live console log panel underneath.
final class HomeView: NSView {
    enum FilesState { case ready, attention, problem, busy }

    let playButton = PrimaryCapsuleButton(title: "Play", symbol: "play.fill")
    let folderButton = GlassIconButton(symbol: "folder.fill", tooltip: "Open Workspace Folder")
    let clearLogButton = GlassIconButton(symbol: "trash", tooltip: "Clear Log")
    let settingsButton = GlassIconButton(symbol: "gearshape.fill", tooltip: "Settings (⌘,)")

    let statusLabel = NSTextField(labelWithString: "")
    let deviceLabel = NSTextField(labelWithString: "")

    var onFiles: (() -> Void)?
    var onMode: ((Int) -> Void)?
    var onTarget: ((Int) -> Void)?

    private let filesCard = ClickablePanel()
    private let filesIcon = NSImageView()
    private let filesSpinner = NSProgressIndicator()
    private let filesTitle = NSTextField(labelWithString: "Game files")
    private let filesDetail = NSTextField(labelWithString: "Choose The_Backrooms_Game_Windows_64bit.zip…")

    private var modeCards: [ModeCard] = []
    private let modeDetail = NSTextField(wrappingLabelWithString: "")
    private let targetRow = NSStackView()
    private var targetChips: [ChipButton] = []

    private let logTextView = NSTextView()
    private let logScrollView = NSScrollView()

    init() {
        super.init(frame: .zero)
        let backdrop = Theme.backdrop(imageName: "StartBackground")
        Theme.pin(backdrop, to: self)

        // Header
        let iconView = NSImageView()
        iconView.image = NSImage(named: "HomeIcon") ?? NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 13
        iconView.layer?.cornerCurve = .continuous
        iconView.layer?.masksToBounds = true
        iconView.layer?.borderWidth = 1
        iconView.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52)
        ])

        let title = NSTextField(labelWithString: "Backrooms Port")
        title.font = Theme.display(30, .heavy)
        title.textColor = Theme.text
        title.lineBreakMode = .byTruncatingTail

        let subtitle = NSTextField(wrappingLabelWithString: "Fan port · Unity Mono → Apple Silicon Metal · \(Theme.appVersion)")
        subtitle.font = Theme.body(13.5, .medium)
        subtitle.textColor = Theme.secondaryText

        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2

        let header = NSStackView(views: [iconView, titles])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14

        // Game Files Card
        buildFilesCard()

        // Mode Cards
        for (idx, mode) in LauncherMode.allCases.enumerated() {
            let card = ModeCard(title: mode.title, symbol: mode.symbol)
            card.actionHandler = { [weak self] in self?.onMode?(idx) }
            modeCards.append(card)
        }
        let modesRow = NSStackView(views: modeCards)
        modesRow.orientation = .horizontal
        modesRow.spacing = 10
        modesRow.distribution = .fillEqually

        modeDetail.font = Theme.body(12.5)
        modeDetail.textColor = Theme.secondaryText
        modeDetail.maximumNumberOfLines = 2

        // Target Chips Row (mirrors GTA V Port's Map row)
        let targetTitle = NSTextField(labelWithString: "Build")
        targetTitle.font = Theme.body(12.5, .semibold)
        targetTitle.textColor = Theme.secondaryText
        targetRow.orientation = .horizontal
        targetRow.alignment = .centerY
        targetRow.spacing = 8
        targetRow.addArrangedSubview(targetTitle)
        for (idx, target) in BuildTarget.allCases.enumerated() {
            let chip = ChipButton(title: target.title)
            chip.actionHandler = { [weak self] in self?.onTarget?(idx) }
            targetChips.append(chip)
            targetRow.addArrangedSubview(chip)
        }
        let chipSpacer = NSView()
        chipSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        targetRow.addArrangedSubview(chipSpacer)

        // Status & Device Info (monospaced tertiary labels like GTA V Port)
        statusLabel.font = Theme.mono(11.5, .medium)
        statusLabel.textColor = Theme.tertiaryText
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byTruncatingTail

        deviceLabel.font = Theme.mono(11.5, .medium)
        deviceLabel.textColor = Theme.tertiaryText
        deviceLabel.stringValue = DeviceSummary.line

        // Left Column
        let column = NSStackView(views: [
            header,
            filesCard,
            modesRow,
            modeDetail,
            targetRow,
            playButton,
            statusLabel,
            deviceLabel
        ])
        column.orientation = .vertical
        column.alignment = .width
        column.spacing = 12
        column.setCustomSpacing(20, after: header)
        column.setCustomSpacing(12, after: filesCard)
        column.setCustomSpacing(8, after: modesRow)
        column.setCustomSpacing(14, after: modeDetail)
        column.setCustomSpacing(14, after: targetRow)
        column.setCustomSpacing(12, after: playButton)
        column.setCustomSpacing(4, after: statusLabel)
        column.translatesAutoresizingMaskIntoConstraints = false

        // Right Column: Top-right circular glass buttons
        let topBar = NSStackView(views: [folderButton, clearLogButton, settingsButton])
        topBar.orientation = .horizontal
        topBar.spacing = 10
        topBar.translatesAutoresizingMaskIntoConstraints = false

        // Right Column: Live glass log panel
        let logPanel = Theme.panel(cornerRadius: 18)
        logPanel.translatesAutoresizingMaskIntoConstraints = false
        setupLogView(inside: logPanel)

        addSubview(column)
        addSubview(topBar)
        addSubview(logPanel)

        let colWidth = column.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.41)
        colWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            column.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 10),
            colWidth,
            column.widthAnchor.constraint(greaterThanOrEqualToConstant: 330),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 430),

            topBar.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            topBar.leadingAnchor.constraint(greaterThanOrEqualTo: column.trailingAnchor, constant: 16),

            logPanel.leadingAnchor.constraint(equalTo: column.trailingAnchor, constant: 28),
            logPanel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            logPanel.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 14),
            logPanel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildFilesCard() {
        let panel = Theme.panel(cornerRadius: 16)
        Theme.pin(panel, to: filesCard)

        filesIcon.imageScaling = .scaleProportionallyUpOrDown
        filesIcon.translatesAutoresizingMaskIntoConstraints = false

        filesSpinner.style = .spinning
        filesSpinner.controlSize = .small
        filesSpinner.isDisplayedWhenStopped = false
        filesSpinner.translatesAutoresizingMaskIntoConstraints = false

        let iconHolder = NSView()
        iconHolder.translatesAutoresizingMaskIntoConstraints = false
        iconHolder.addSubview(filesIcon)
        iconHolder.addSubview(filesSpinner)
        NSLayoutConstraint.activate([
            iconHolder.widthAnchor.constraint(equalToConstant: 30),
            iconHolder.heightAnchor.constraint(equalToConstant: 30),
            filesIcon.centerXAnchor.constraint(equalTo: iconHolder.centerXAnchor),
            filesIcon.centerYAnchor.constraint(equalTo: iconHolder.centerYAnchor),
            filesIcon.widthAnchor.constraint(equalToConstant: 24),
            filesIcon.heightAnchor.constraint(equalToConstant: 24),
            filesSpinner.centerXAnchor.constraint(equalTo: iconHolder.centerXAnchor),
            filesSpinner.centerYAnchor.constraint(equalTo: iconHolder.centerYAnchor)
        ])

        filesTitle.font = Theme.body(15.5, .semibold)
        filesTitle.textColor = Theme.text
        filesTitle.lineBreakMode = .byTruncatingTail

        filesDetail.font = Theme.body(12.5)
        filesDetail.textColor = Theme.secondaryText
        filesDetail.maximumNumberOfLines = 2
        filesDetail.lineBreakMode = .byTruncatingMiddle

        let textStack = NSStackView(views: [filesTitle, filesDetail])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let chevron = NSImageView(image: Theme.symbol("chevron.right", size: 13, weight: .bold) ?? NSImage())
        chevron.contentTintColor = Theme.tertiaryText
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [iconHolder, textStack, chevron])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        filesCard.addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: filesCard.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: filesCard.trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: filesCard.topAnchor, constant: 13),
            row.bottomAnchor.constraint(equalTo: filesCard.bottomAnchor, constant: -13)
        ])

        filesCard.actionHandler = { [weak self] in self?.onFiles?() }
    }

    private func setupLogView(inside panel: NSVisualEffectView) {
        let headerLabel = NSTextField(labelWithString: "BUILD & LAUNCH LOG")
        headerLabel.font = Theme.mono(10.5, .semibold)
        headerLabel.textColor = Theme.tertiaryText
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        logScrollView.hasVerticalScroller = true
        logScrollView.hasHorizontalScroller = false
        logScrollView.drawsBackground = false
        logScrollView.borderType = .noBorder
        logScrollView.translatesAutoresizingMaskIntoConstraints = false

        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.drawsBackground = false
        logTextView.textContainerInset = NSSize(width: 14, height: 10)
        logTextView.font = Theme.mono(11.5)
        logTextView.textColor = NSColor(white: 0.90, alpha: 0.90)
        logTextView.isVerticallyResizable = true
        logTextView.isHorizontallyResizable = false
        logTextView.autoresizingMask = [.width]
        logTextView.textContainer?.widthTracksTextView = true

        logScrollView.documentView = logTextView

        panel.addSubview(headerLabel)
        panel.addSubview(divider)
        panel.addSubview(logScrollView)

        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            headerLabel.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),

            divider.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            divider.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 9),
            divider.heightAnchor.constraint(equalToConstant: 1),

            logScrollView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            logScrollView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            logScrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            logScrollView.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])
    }

    func setFiles(_ state: FilesState, title: String, detail: String) {
        filesTitle.stringValue = title
        filesDetail.stringValue = detail
        filesDetail.isHidden = detail.isEmpty
        if state == .busy {
            filesIcon.isHidden = true
            filesSpinner.startAnimation(nil)
        } else {
            filesSpinner.stopAnimation(nil)
            filesIcon.isHidden = false
            let (symbol, color): (String, NSColor) = switch state {
            case .ready: ("checkmark.circle.fill", Theme.ok)
            case .attention: ("folder.badge.plus", Theme.warning)
            case .problem: ("exclamationmark.triangle.fill", Theme.problem)
            case .busy: ("clock", Theme.text)
            }
            filesIcon.image = Theme.symbol(symbol, size: 22, weight: .semibold)
            filesIcon.contentTintColor = color
        }
    }

    func setMode(_ mode: LauncherMode, target: BuildTarget, enabled: Bool) {
        for (idx, card) in modeCards.enumerated() {
            card.isSelected = idx == mode.rawValue
            card.isEnabled = enabled
        }
        modeDetail.stringValue = mode.description
        let showChips = (mode == .rebuild)
        targetRow.isHidden = !showChips
        modeDetail.isHidden = showChips
        for (idx, chip) in targetChips.enumerated() {
            chip.isSelected = idx == target.rawValue
            chip.isEnabled = enabled
        }
    }

    func setLogText(_ text: String) {
        logTextView.string = text
        scrollLogToBottom()
    }

    func appendLogLine(_ line: String) {
        let existing = logTextView.string
        let prefix = existing.isEmpty ? "" : "\n"
        logTextView.textStorage?.append(NSAttributedString(
            string: prefix + line,
            attributes: [
                .font: Theme.mono(11.5),
                .foregroundColor: colorForLogLine(line)
            ]
        ))
        scrollLogToBottom()
    }

    private func colorForLogLine(_ line: String) -> NSColor {
        if line.contains("✖") || line.localizedCaseInsensitiveContains("error") || line.localizedCaseInsensitiveContains("failed") {
            return Theme.problem
        }
        if line.contains("Warning") || line.localizedCaseInsensitiveContains("note:") {
            return Theme.warning
        }
        if line.contains("▸") || line.localizedCaseInsensitiveContains("ready") || line.localizedCaseInsensitiveContains("succeeded") {
            return Theme.accent
        }
        return NSColor(white: 0.90, alpha: 0.88)
    }

    private func scrollLogToBottom() {
        let end = NSRange(location: (logTextView.string as NSString).length, length: 0)
        logTextView.scrollRangeToVisible(end)
    }
}

/// Simple NSControl container for the Game Files card.
private final class ClickablePanel: NSControl {
    var actionHandler: (() -> Void)?
    private var isPressed = false { didSet { alphaValue = isPressed ? 0.74 : 1.0 } }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if inside { actionHandler?() }
    }
}
