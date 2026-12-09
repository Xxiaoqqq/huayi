import AppKit

enum BallSkin: String, CaseIterable {
    case cinnamon
    case egg

    var title: String {
        switch self {
        case .cinnamon: "肉桂卷"
        case .egg: "鸡蛋"
        }
    }

    var image: NSImage? {
        for suffix in ["png", "webp", "jpg"] {
            if let url = Bundle.main.url(forResource: rawValue, withExtension: suffix),
               let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return NSImage(systemSymbolName: "globe.europe.africa",
                       accessibilityDescription: title)
    }
}

@MainActor
final class DesktopBall {
    private let size: CGFloat = 74
    private let panel: NSPanel
    private let view = BallView(frame: .zero)
    private let preferences = UserDefaults.standard
    private let open: () -> Void

    private enum Key {
        static let skin = "ballSkin"
        static let hidden = "ballHidden"
        static let origin = "ballOrigin"
    }

    private(set) var skin: BallSkin
    var isVisible: Bool { panel.isVisible }

    init(open: @escaping () -> Void) {
        self.open = open
        skin = preferences.string(forKey: Key.skin).flatMap(BallSkin.init(rawValue:)) ?? .cinnamon
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.title = "划译悬浮球"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = view
        view.autoresizingMask = [.width, .height]
        view.skin = skin
        view.open = open
        view.contextMenu = { [weak self] in self?.contextMenu() }
        view.move = { [weak self] origin, point in self?.move(to: origin, at: point) }
        view.finishedMoving = { [weak self] in self?.savePosition() }

        if !preferences.bool(forKey: Key.hidden) {
            show()
        }
    }

    func toggle() {
        if isVisible {
            panel.orderOut(nil)
            preferences.set(true, forKey: Key.hidden)
        } else {
            show()
            preferences.set(false, forKey: Key.hidden)
        }
    }

    func reposition() {
        guard let screen = closestScreen(to: CGPoint(x: panel.frame.midX, y: panel.frame.midY)) else { return }
        panel.setFrameOrigin(clamped(panel.frame.origin, to: screen))
    }

    func skinMenu() -> NSMenu {
        let menu = NSMenu(title: "悬浮球外观")
        for variant in BallSkin.allCases {
            let option = NSMenuItem(title: variant.title, action: #selector(selectSkin(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = variant.rawValue
            option.state = skin == variant ? .on : .off
            menu.addItem(option)
        }
        return menu
    }

    func refreshMenu(_ menu: NSMenu) {
        for item in menu.items {
            item.state = (item.representedObject as? String) == skin.rawValue ? .on : .off
        }
    }

    private func show() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let fallback = CGPoint(x: area.maxX - size - 18, y: area.minY + 18)
        let stored = preferences.string(forKey: Key.origin).map(NSPointFromString)
        let center = stored.map { CGPoint(x: $0.x + size / 2, y: $0.y + size / 2) }
        let canUseSavedPosition = center.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        let position = clamped(canUseSavedPosition == nil ? fallback : (stored ?? fallback),
                               to: canUseSavedPosition ?? screen)
        panel.setFrame(CGRect(origin: position, size: CGSize(width: size, height: size)), display: true)
        panel.orderFrontRegardless()
    }

    private func move(to origin: CGPoint, at cursor: CGPoint) {
        guard let screen = closestScreen(to: cursor) else { return }
        panel.setFrameOrigin(clamped(origin, to: screen))
    }

    private func savePosition() {
        preferences.set(NSStringFromPoint(panel.frame.origin), forKey: Key.origin)
    }

    private func closestScreen(to point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func clamped(_ point: CGPoint, to screen: NSScreen) -> CGPoint {
        let area = screen.visibleFrame.insetBy(dx: 3, dy: 3)
        return CGPoint(x: max(area.minX, min(point.x, area.maxX - size)),
                       y: max(area.minY, min(point.y, area.maxY - size)))
    }

    private func contextMenu() -> NSMenu {
        let menu = skinMenu()
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "试用与设置", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let hide = NSMenuItem(title: "隐藏悬浮球", action: #selector(hideBall), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    @objc private func selectSkin(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let selection = BallSkin(rawValue: rawValue) else { return }
        skin = selection
        view.skin = selection
        preferences.set(selection.rawValue, forKey: Key.skin)
    }

    @objc private func openSettings() { open() }
    @objc private func hideBall() { if isVisible { toggle() } }
}

@MainActor
private final class BallView: NSView {
    var open: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?
    var move: ((CGPoint, CGPoint) -> Void)?
    var finishedMoving: (() -> Void)?
    var skin: BallSkin = .cinnamon {
        didSet {
            badge.image = skin.image
            setAccessibilityLabel("划译 · \(skin.title)")
        }
    }

    private let badge = NSImageView(frame: .zero)
    private var cursorArea: NSTrackingArea?
    private var start: (cursor: CGPoint, origin: CGPoint)?
    private var dragged = false
    private var isHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.setAccessibilityElement(false)
        addSubview(badge)
        wantsLayer = true
        badge.wantsLayer = true
        badge.layer?.shadowColor = NSColor.black.cgColor
        badge.layer?.shadowOpacity = 0.18
        badge.layer?.shadowRadius = 5
        badge.layer?.shadowOffset = CGSize(width: 0, height: -3)
        toolTip = "划译 · 点一下试用，拖动可移动"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("打开划译试用与设置")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: CGPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func layout() {
        super.layout()
        badge.frame = imageFrame
    }

    private var imageFrame: CGRect {
        bounds.insetBy(dx: isHovered ? 0 : 3, dy: isHovered ? 0 : 3)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorArea { removeTrackingArea(cursorArea) }
        let updated = NSTrackingArea(rect: .zero,
                                     options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                     owner: self, userInfo: nil)
        addTrackingArea(updated)
        cursorArea = updated
    }

    override func resetCursorRects() {
        addCursorRect(bounds.insetBy(dx: 8, dy: 8), cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }

    private func hover(_ entered: Bool) {
        isHovered = entered
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.11
            badge.animator().frame = imageFrame
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        start = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = NSEvent.mouseLocation
        let delta = CGPoint(x: point.x - start.cursor.x, y: point.y - start.cursor.y)
        guard dragged || hypot(delta.x, delta.y) >= 4 else { return }
        dragged = true
        move?(CGPoint(x: start.origin.x + delta.x, y: start.origin.y + delta.y), point)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        defer { start = nil }
        if dragged { finishedMoving?() } else { open?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    override func accessibilityPerformPress() -> Bool {
        open?()
        return true
    }
}
