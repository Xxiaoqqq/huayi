import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class ReaderTextView: NSTextView {
    var selectionFinished: ((String, CGPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard let range = Range(selectedRange(), in: string),
              let selection = SelectedPassage.normalized(String(string[range])) else { return }
        selectionFinished?(selection, NSEvent.mouseLocation)
    }
}

@MainActor
final class SetupView: NSView {
    private let permissions = NSButton(title: "开启辅助功能", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private var timer: Timer?
    private let sample = ReaderTextView(frame: .zero)
    private let onOnlineSettings: () -> Void

    init(onSelection: @escaping (String, CGPoint) -> Void, onOnlineSettings: @escaping () -> Void) {
        self.onOnlineSettings = onOnlineSettings
        super.init(frame: .zero)
        let title = NSTextField(labelWithString: "划译")
        title.font = .systemFont(ofSize: 29, weight: .semibold)
        let instruction = NSTextField(wrappingLabelWithString: "划选下面的单词或句子，然后点选区旁边的「翻译」。")
        instruction.font = .systemFont(ofSize: 13)
        instruction.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 12
        scroll.documentView = sample
        sample.font = .systemFont(ofSize: 15)
        sample.string = [
            "GitHub",
            DemoPassages.codex,
            DemoPassages.sentence,
            DemoPassages.second,
            DemoPassages.french,
            DemoPassages.word
        ].joined(separator: "\n\n")
        sample.textColor = .textColor
        sample.textContainerInset = CGSize(width: 15, height: 14)
        sample.isEditable = false
        sample.isSelectable = true
        sample.isRichText = false
        sample.isHorizontallyResizable = false
        sample.isVerticallyResizable = true
        sample.autoresizingMask = [.width]
        sample.textContainer?.widthTracksTextView = true
        sample.selectionFinished = onSelection

        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        permissions.bezelStyle = .rounded
        permissions.target = self
        permissions.action = #selector(requestPermission)
        let online = NSButton(title: "联网设置", target: self, action: #selector(openOnlineSettings))
        online.bezelStyle = .rounded

        for item in [title, instruction, scroll, status, permissions, online] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 17),
            online.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            online.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            instruction.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            instruction.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            instruction.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: instruction.bottomAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: instruction.trailingAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 177),
            status.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            status.centerYAnchor.constraint(equalTo: permissions.centerYAnchor),
            permissions.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            permissions.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12)
        ])

        refreshPermission()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermission() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func stopCheckingPermission() { timer?.invalidate() }

    @objc private func openOnlineSettings() { onOnlineSettings() }

    private func refreshPermission() {
        let trusted = AXIsProcessTrusted()
        status.stringValue = trusted ? "可以在 Codex 和其他支持的窗口里划选了。" : "要在 Codex 里划词，先允许划译读取选区。"
        permissions.isHidden = trusted
    }

    @objc private func requestPermission() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(prompt),
           let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private lazy var overlay = Overlay(
        onDownload: { [weak self] in self?.showLanguageDownload($0) },
        onConfigureOnline: { [weak self] in self?.showOnlineSettings($0) }
    )
    private lazy var ball = DesktopBall { [weak self] in self?.showSetup() }
    private var menuItem: NSStatusItem?
    private var ballVisibilityItem: NSMenuItem?
    private var setupWindow: NSWindow?
    private var languageWindow: NSWindow?
    private var onlineWindow: NSWindow?
    private var globalObserver: Any?
    private var appObserver: NSObjectProtocol?
    private var selectionTask: Task<Void, Never>?
    private var mouseDownPoint: CGPoint?
    private var mouseDownApp: pid_t?

    func applicationDidFinishLaunching(_ notification: Notification) {
        addMenu()
        monitorSelection()
        if !UserDefaults.standard.bool(forKey: "introduced") {
            UserDefaults.standard.set(true, forKey: "introduced")
            showSetup()
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        ball.reposition()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSetup()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === languageWindow {
            languageWindow = nil
            return
        }
        if window === onlineWindow {
            onlineWindow = nil
            return
        }
        guard window === setupWindow else { return }
        (setupWindow?.contentView as? SetupView)?.stopCheckingPermission()
        setupWindow = nil
    }

    private func addMenu() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "划译")
        status.button?.toolTip = "划译"
        let menu = NSMenu()
        let open = NSMenuItem(title: "试用与设置", action: #selector(showSetup), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let visibility = NSMenuItem(title: ball.isVisible ? "隐藏悬浮球" : "显示悬浮球",
                                    action: #selector(toggleBall), keyEquivalent: "")
        visibility.target = self
        ballVisibilityItem = visibility
        menu.addItem(visibility)
        let appearance = NSMenuItem(title: "悬浮球外观", action: nil, keyEquivalent: "")
        let skins = ball.skinMenu()
        skins.delegate = self
        appearance.submenu = skins
        menu.addItem(appearance)
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出划译", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        status.menu = menu
        menuItem = status
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        ballVisibilityItem?.title = ball.isVisible ? "隐藏悬浮球" : "显示悬浮球"
        if menu.supermenu != nil { ball.refreshMenu(menu) }
    }

    @objc private func toggleBall() { ball.toggle() }

    @objc private func showSetup() {
        if let setupWindow {
            NSApp.activate(ignoringOtherApps: true)
            setupWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 476, height: 321),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "划译"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = SetupView(onSelection: { [weak self] text, anchor in
            self?.overlay.show(SelectedPassage(text: text, anchor: anchor))
        }, onOnlineSettings: { [weak self] in
            self?.showOnlineSettings()
        })
        window.center()
        setupWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func showLanguageDownload(_ passage: Passage) {
        let window = languageWindow ?? NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 414, height: 400),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "划译 · 语言下载"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: LanguageDownloadView(
            passage: passage, onClose: { [weak window] in window?.close() },
            onDownload: { [weak self] in self?.showLanguageDownload($0) },
            onConfigureOnline: { [weak self] in self?.showOnlineSettings($0) }
        ))
        if languageWindow == nil { window.center() }
        languageWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func showOnlineSettings(_ passage: Passage? = nil) {
        let visible = (setupWindow?.screen ?? NSScreen.main)?.visibleFrame
        let initialSize = CGSize(width: 444, height: min(476, (visible?.height ?? 516) - 40))
        let size = onlineWindow?.contentLayoutRect.size ?? initialSize
        let window = onlineWindow ?? NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "划译 · 联网设置"
        window.contentMinSize = CGSize(width: 400, height: 248)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = NSHostingController(rootView: OnlineTranslationView(
            pending: passage, onClose: { [weak window] in window?.close() },
            onDownload: { [weak self] in self?.showLanguageDownload($0) },
            onConfigureOnline: { [weak self] in self?.showOnlineSettings($0) }
        ))
        content.sizingOptions = []
        window.contentViewController = content
        window.setContentSize(size)
        if onlineWindow == nil { window.center() }
        onlineWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func monitorSelection() {
        globalObserver = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobal(event) }
        }
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.selectionTask?.cancel()
            }
        }
    }

    private func handleGlobal(_ event: NSEvent) {
        let point = mouseLocation(for: event)
        switch event.type {
        case .leftMouseDown:
            selectionTask?.cancel()
            mouseDownPoint = point
            mouseDownApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        case .leftMouseUp:
            defer {
                mouseDownPoint = nil
                mouseDownApp = nil
            }
            guard AXIsProcessTrusted(), let start = mouseDownPoint,
                  let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier == mouseDownApp else { return }
            let end = point
            guard !overlay.contains(end) else { return }
            let didDrag = hypot(end.x - start.x, end.y - start.y) >= 5
            guard didDrag || event.clickCount >= 2 else { return }
            selectionTask?.cancel()
            selectionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(105))
                guard !Task.isCancelled,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
                if let selected = SelectionReader.selection(from: start, to: end, in: app) {
                    self?.overlay.show(selected)
                }
            }
        default:
            break
        }
    }

    private func mouseLocation(for event: NSEvent) -> CGPoint {
        guard let point = event.cgEvent?.location, let screen = NSScreen.screens.first else {
            return NSEvent.mouseLocation
        }
        return CGPoint(x: point.x, y: screen.frame.maxY - point.y)
    }
}

@main
struct InklingMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
