import AppKit
import Combine
import SwiftUI

@MainActor
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

struct CardDragGrip: View {
    let move: (CGPoint) -> Void

    var body: some View {
        ZStack {
            Label("拖动", systemImage: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            CardDragHandle(move: move)
        }
        .frame(width: 46, height: 24)
    }
}

struct CardDragHandle: NSViewRepresentable {
    let move: (CGPoint) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.move = move
        view.toolTip = "拖动翻译窗口"
    }

    final class Handle: NSView {
        var move: ((CGPoint) -> Void)?
        private var start: (cursor: CGPoint, origin: CGPoint)?
        private var didDrag = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            start = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
            didDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let window else { return }
            let cursor = window.convertPoint(toScreen: event.locationInWindow)
            let delta = CGPoint(x: cursor.x - start.cursor.x, y: cursor.y - start.cursor.y)
            guard didDrag || hypot(delta.x, delta.y) >= 3 else { return }
            didDrag = true
            move?(CGPoint(x: start.origin.x + delta.x, y: start.origin.y + delta.y))
        }

        override func mouseUp(with event: NSEvent) { start = nil }
    }
}

struct TranslateButton: View {
    let preferOnline: Bool
    let open: () -> Void
    let close: () -> Void
    let move: (CGPoint) -> Void

    var body: some View {
        HStack(spacing: 2) {
            CardDragGrip(move: move)
            Button(action: open) {
                Label(preferOnline ? "联网翻译" : "翻译", systemImage: "character.book.closed")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(height: 32)
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
            }
            .help(preferOnline ? "将选中的文字发送给 MyMemory 翻译" : "翻译选中的文字")
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭翻译")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.primary.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(3)
    }
}

@MainActor
final class Overlay {
    private let panel: FloatingPanel
    private let model = CardModel()
    private let onDownload: (Passage) -> Void
    private let onConfigureOnline: (Passage) -> Void
    private var anchor = CGPoint.zero
    private var observation: AnyCancellable?
    private var fittingTask: Task<Void, Never>?
    private var selection: SelectedPassage?
    private var cardHost: NSView?
    private var cardScroll: NSScrollView?
    private var cardCorner: CGPoint?

    var isVisible: Bool { panel.isVisible }
    init(onDownload: @escaping (Passage) -> Void, onConfigureOnline: @escaping (Passage) -> Void) {
        self.onDownload = onDownload
        self.onConfigureOnline = onConfigureOnline
        panel = FloatingPanel(contentRect: .zero,
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.title = "翻译"
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .transient]
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        observation = model.objectWillChange.sink { [weak self] _ in
            self?.queueFit()
        }
    }

    func contains(_ location: CGPoint) -> Bool {
        panel.isVisible && panel.frame.contains(location)
    }

    func show(_ selection: SelectedPassage) {
        let position = cardCorner
        close()
        cardCorner = position
        self.selection = selection
        anchor = selection.anchor
        let preferOnline = UserDefaults.standard.bool(forKey: MyMemoryTranslator.quickLookupKey)
        panel.contentView = OverlayHostingView(rootView: TranslateButton(
            preferOnline: preferOnline,
            open: { [weak self] in self?.expand(preferOnline: preferOnline) },
            close: { [weak self] in self?.close() },
            move: { [weak self] origin in self?.moveCard(to: origin) }
        ))
        fit()
        panel.orderFrontRegardless()
    }

    func close() {
        fittingTask?.cancel()
        selection = nil
        panel.orderOut(nil)
        model.reset()
        cardScroll?.documentView = nil
        cardScroll = nil
        cardHost = nil
        cardCorner = nil
        panel.contentView = nil
    }

    private func expand(preferOnline: Bool) {
        guard let selection, !model.isExpanded else { return }
        model.isExpanded = true
        let card = OverlayHostingView(rootView: TranslationCard(
            model: model, onClose: { [weak self] in self?.close() }, onDownload: onDownload,
            onConfigureOnline: onConfigureOnline, onMove: { [weak self] origin in self?.moveCard(to: origin) }
        ).padding(3))
        cardHost = card
        panel.contentView = card
        model.lookUp(selection.text, preferOnline: preferOnline)
        fit()
        panel.orderFrontRegardless()
    }

    private func moveCard(to origin: CGPoint) {
        let center = CGPoint(x: origin.x + panel.frame.width / 2, y: origin.y + panel.frame.height / 2)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                ?? panel.screen else { return }
        let area = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let x = max(area.minX, min(origin.x, area.maxX - panel.frame.width))
        let y = max(area.minY, min(origin.y, area.maxY - panel.frame.height))
        cardCorner = CGPoint(x: x, y: y + panel.frame.height)
        panel.setFrameOrigin(CGPoint(x: x, y: y))
    }

    private func queueFit() {
        guard isVisible, model.isExpanded else { return }
        fittingTask?.cancel()
        fittingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled else { return }
            self?.fit()
        }
    }

    private func fit() {
        let screenPoint = cardCorner.map { CGPoint(x: $0.x + 1, y: $0.y - 1) } ?? anchor
        guard let content = cardHost ?? panel.contentView,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }) ?? NSScreen.main else { return }
        let size = content.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let area = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let width = min(ceil(size.width), area.width)
        let height = min(ceil(size.height), area.height)
        let newScroll = fitCardContent(width: width, height: height, contentHeight: ceil(size.height))
        let x = max(area.minX, min(cardCorner?.x ?? anchor.x + 7, area.maxX - width))
        let proposedY = anchor.y - height - 13
        let y = cardCorner.map { min($0.y - height, area.maxY - height) }
            ?? (proposedY >= area.minY ? proposedY : min(anchor.y + 12, area.maxY - height))
        panel.setFrame(CGRect(x: x, y: max(y, area.minY), width: width, height: height), display: true)
        if let newScroll, let document = newScroll.documentView {
            let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - newScroll.contentSize.height
            newScroll.contentView.scroll(to: CGPoint(x: 0, y: top))
            newScroll.reflectScrolledClipView(newScroll.contentView)
        }
        panel.invalidateShadow()
    }

    private func fitCardContent(width: CGFloat, height: CGFloat, contentHeight: CGFloat) -> NSScrollView? {
        guard let cardHost else { return nil }
        if contentHeight <= height {
            if let cardScroll {
                cardScroll.documentView = nil
                self.cardScroll = nil
                panel.contentView = cardHost
            }
            return nil
        }

        if let cardScroll {
            cardScroll.documentView?.setFrameSize(CGSize(width: width, height: contentHeight))
            return nil
        }

        let scroll = NSScrollView(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        panel.contentView = scroll
        cardHost.setFrameSize(CGSize(width: width, height: contentHeight))
        scroll.documentView = cardHost
        cardScroll = scroll
        return scroll
    }
}
