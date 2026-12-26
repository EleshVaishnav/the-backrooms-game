import AppKit

/// Shared visual theme matching the GTA V Port launcher:
/// full-bleed atmospheric backdrop darkened on the left, frosted dark glass panels
/// with hairline borders, rounded display typography, and one warm accent for primary actions.
enum Theme {
    static let appVersion: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return "v\(v)"
    }()

    // Warm fluorescent Backrooms amber (mirrors GTA V Port's sunset orange role).
    static let accent = NSColor(srgbRed: 0.96, green: 0.75, blue: 0.24, alpha: 1.0)
    static let accentDeep = NSColor(srgbRed: 0.84, green: 0.56, blue: 0.12, alpha: 1.0)
    static let accentInk = NSColor(srgbRed: 0.14, green: 0.09, blue: 0.02, alpha: 1.0)

    static let ok = NSColor(srgbRed: 0.30, green: 0.85, blue: 0.47, alpha: 1.0)
    static let warning = NSColor(srgbRed: 1.0, green: 0.78, blue: 0.26, alpha: 1.0)
    static let problem = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.38, alpha: 1.0)

    static let text = NSColor.white
    static let secondaryText = NSColor(white: 1, alpha: 0.68)
    static let tertiaryText = NSColor(white: 1, alpha: 0.46)
    static let night = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.025, alpha: 1.0)
    static let panelStroke = NSColor(white: 1, alpha: 0.12)
    static let panelFill = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.06, alpha: 0.52)
    static let rowBackground = NSColor(white: 1, alpha: 0.07)
    static let rowSelected = NSColor(white: 1, alpha: 0.14)

    static func display(_ size: CGFloat, _ weight: NSFont.Weight = .heavy) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let desc = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return NSFont(descriptor: desc, size: size) ?? base
    }

    static func body(_ size: CGFloat = 14, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat = 11.5, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Frosted dark glass panel with continuous rounded corners and hairline stroke.
    static func panel(cornerRadius: CGFloat = 16) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = panelFill.cgColor
        view.layer?.borderWidth = 1
        view.layer?.borderColor = panelStroke.cgColor
        return view
    }

    /// Full-bleed atmospheric backdrop darkened along the left control column and bottom floor.
    static func backdrop(imageName: String, darken: CGFloat = 0.52) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = night.cgColor

        let art = AspectFillImageView(imageName: imageName)
        let shade = GradientView(
            colors: [
                night.withAlphaComponent(0.93),
                night.withAlphaComponent(darken),
                night.withAlphaComponent(0.18)
            ],
            locations: [0, 0.44, 1],
            horizontal: true
        )
        let floor = GradientView(
            colors: [.clear, night.withAlphaComponent(0.68)],
            locations: [0.55, 1],
            horizontal: false
        )

        for sub in [art, shade, floor] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(sub)
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sub.topAnchor.constraint(equalTo: container.topAnchor),
                sub.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        return container
    }

    /// Evenly dimmed backdrop for Settings and Game Files sheets.
    static func dimmedBackdrop(imageName: String = "SettingsBackground") -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = night.cgColor

        let art = AspectFillImageView(imageName: imageName)
        let shade = NSView()
        shade.wantsLayer = true
        shade.layer?.backgroundColor = night.withAlphaComponent(0.82).cgColor

        for sub in [art, shade] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(sub)
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sub.topAnchor.constraint(equalTo: container.topAnchor),
                sub.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        return container
    }

    static func symbol(_ name: String, size: CGFloat = 15, weight: NSFont.Weight = .semibold, color: NSColor? = nil) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        if let color {
            config = config.applying(NSImage.SymbolConfiguration(hierarchicalColor: color))
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    static func pin(_ child: NSView, to parent: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
    }
}

/// Scales an image with aspect-fill behavior, clipping overflow.
final class AspectFillImageView: NSView {
    private let image: NSImage?

    init(imageName: String) {
        self.image = NSImage(named: imageName)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
        if let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            layer?.contents = cg
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            layer?.contents = cg
        }
    }
}

/// Draws a linear gradient matching GTA V Port's GradientView.
final class GradientView: NSView {
    private let colors: [NSColor]
    private let locations: [NSNumber]
    private let horizontal: Bool

    init(colors: [NSColor], locations: [NSNumber], horizontal: Bool) {
        self.colors = colors
        self.locations = locations
        self.horizontal = horizontal
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        CAGradientLayer()
    }

    override func layout() {
        super.layout()
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.colors = colors.map(\.cgColor)
        gradient.locations = locations
        gradient.startPoint = horizontal ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
        gradient.endPoint = horizontal ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
    }
}

/// Glowing warm amber capsule button matching Theme.primaryButton.
final class PrimaryCapsuleButton: NSControl {
    var title: String { didSet { updateAppearance() } }
    var symbolName: String? { didSet { updateAppearance() } }
    var actionHandler: (() -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { updateAppearance() } }
    private var isHovered = false { didSet { updateAppearance() } }
    private var trackingArea: NSTrackingArea?

    override var isEnabled: Bool { didSet { updateAppearance() } }

    init(title: String, symbol: String? = nil) {
        self.title = title
        self.symbolName = symbol
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.shadowColor = Theme.accent.cgColor
        layer?.shadowOpacity = 0.36
        layer?.shadowRadius = 18
        layer?.shadowOffset = .zero

        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        label.font = Theme.display(19, .heavy)
        label.alignment = .center

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let shouldFire = isEnabled && isPressed && inside
        isPressed = false
        if shouldFire { actionHandler?() }
    }

    private func updateAppearance() {
        label.stringValue = title
        if let symbolName {
            iconView.isHidden = false
            iconView.image = Theme.symbol(symbolName, size: 16, weight: .heavy)
        } else {
            iconView.isHidden = true
        }

        let bg: NSColor
        let fg: NSColor
        if !isEnabled {
            bg = NSColor(white: 1, alpha: 0.14)
            fg = NSColor(white: 1, alpha: 0.50)
            layer?.shadowOpacity = 0
        } else if isPressed {
            bg = Theme.accentDeep
            fg = Theme.accentInk
            layer?.shadowOpacity = 0.22
        } else if isHovered {
            bg = Theme.accent.blended(withFraction: 0.12, of: .white) ?? Theme.accent
            fg = Theme.accentInk
            layer?.shadowOpacity = 0.48
        } else {
            bg = Theme.accent
            fg = Theme.accentInk
            layer?.shadowOpacity = 0.36
        }
        layer?.backgroundColor = bg.cgColor
        label.textColor = fg
        iconView.contentTintColor = fg
    }
}

/// Quiet circular glass icon button (top-right bar: Folder, Log, Settings).
final class GlassIconButton: NSControl {
    var actionHandler: (() -> Void)?
    private let iconView = NSImageView()
    private var isHovered = false { didSet { updateStyle() } }
    private var isPressed = false { didSet { updateStyle() } }
    private var trackingArea: NSTrackingArea?

    init(symbol: String, tooltip: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        toolTip = tooltip
        setAccessibilityLabel(tooltip)

        let bg = Theme.panel(cornerRadius: 18)
        bg.layer?.borderWidth = 0
        Theme.pin(bg, to: self)

        iconView.image = Theme.symbol(symbol, size: 14, weight: .semibold)
        iconView.contentTintColor = Theme.text
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 36),
            heightAnchor.constraint(equalToConstant: 36),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false }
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

    private func updateStyle() {
        alphaValue = isPressed ? 0.72 : 1.0
        layer?.borderColor = (isHovered ? NSColor(white: 1, alpha: 0.28) : Theme.panelStroke).cgColor
        layer?.backgroundColor = NSColor(white: 1, alpha: isHovered ? 0.12 : 0.04).cgColor
    }
}

/// Small pill chip used below the mode cards (mirrors GTA V Port's Map chips).
final class ChipButton: NSControl {
    var title: String { didSet { label.stringValue = title } }
    var isSelected = false { didSet { updateStyle() } }
    override var isEnabled: Bool { didSet { updateStyle() } }
    var actionHandler: (() -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { alphaValue = isPressed ? 0.7 : 1 } }

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        label.stringValue = title
        label.font = Theme.body(12.5, .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let fire = isEnabled && isPressed && inside
        isPressed = false
        if fire { actionHandler?() }
    }

    private func updateStyle() {
        if isSelected {
            layer?.backgroundColor = Theme.accent.withAlphaComponent(0.18).cgColor
            layer?.borderColor = Theme.accent.cgColor
            layer?.borderWidth = 1.5
            label.textColor = isEnabled ? Theme.accent : Theme.tertiaryText
        } else {
            layer?.backgroundColor = NSColor(white: 1, alpha: 0.09).cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            label.textColor = isEnabled ? Theme.text : Theme.tertiaryText
        }
    }
}

/// Clickable glass mode card (Story/Sandbox equivalent → Play / Rebuild).
final class ModeCard: NSControl {
    var isSelected = false { didSet { updateStyle() } }
    override var isEnabled: Bool { didSet { updateStyle() } }
    var actionHandler: (() -> Void)?

    private let panel = Theme.panel(cornerRadius: 14)
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { alphaValue = isPressed ? 0.76 : 1 } }

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        Theme.pin(panel, to: self)

        iconView.image = Theme.symbol(symbol, size: 15, weight: .semibold)
        label.stringValue = title
        label.font = Theme.body(14.5, .semibold)

        let row = NSStackView(views: [iconView, label])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let fire = isEnabled && isPressed && inside
        isPressed = false
        if fire { actionHandler?() }
    }

    private func updateStyle() {
        let color = isSelected ? Theme.accent : Theme.text
        iconView.contentTintColor = isEnabled ? color : Theme.tertiaryText
        label.textColor = isEnabled ? color : Theme.tertiaryText
        panel.layer?.borderColor = (isSelected ? Theme.accent : Theme.panelStroke).cgColor
        panel.layer?.borderWidth = isSelected ? 2 : 1
    }
}

/// Secondary rounded glass action button used inside sheets (Game Files / Settings).
final class GlassActionButton: NSControl {
    var title: String { didSet { label.stringValue = title } }
    var tint: NSColor = Theme.text { didSet { updateStyle() } }
    override var isEnabled: Bool { didSet { updateStyle() } }
    var actionHandler: (() -> Void)?

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isPressed = false { didSet { alphaValue = isPressed ? 0.72 : 1 } }

    init(title: String, symbol: String? = nil, accent: Bool = false) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        if accent { self.tint = Theme.accent }
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 7
        stack.alignment = .centerY
        if let symbol {
            iconView.image = Theme.symbol(symbol, size: 12.5, weight: .semibold)
            stack.addArrangedSubview(iconView)
        }
        label.stringValue = title
        label.font = Theme.body(13, .semibold)
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = 10
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let fire = isEnabled && isPressed && inside
        isPressed = false
        if fire { actionHandler?() }
    }

    private func updateStyle() {
        let isAccent = tint == Theme.accent
        layer?.backgroundColor = (isAccent ? Theme.accent.withAlphaComponent(isEnabled ? 0.18 : 0.08) : NSColor(white: 1, alpha: isEnabled ? 0.10 : 0.05)).cgColor
        layer?.borderColor = (isAccent ? Theme.accent.withAlphaComponent(isEnabled ? 0.7 : 0.25) : Theme.panelStroke).cgColor
        let fg = isEnabled ? tint : Theme.tertiaryText
        label.textColor = fg
        iconView.contentTintColor = fg
    }
}
