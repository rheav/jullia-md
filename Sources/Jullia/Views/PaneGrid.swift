import AppKit
import JulliaCore
import SwiftUI

/// What surrounds a pane's tab bar: room kept clear at its ends, and whether it is in the window's title bar, whose
/// empty stretches drag the window.
struct PaneBarInsets {
    var leading: CGFloat = 4
    var trailing: CGFloat = 0
    var movesWindow = true
}

/// The reading area divided into the workspace's panes: columns side by side, or a 2×2 grid, with dividers to drag.
/// It reaches the top of the window, so the dividers part the tabs as well as the documents.
struct PaneGrid: View {
    let theme: Theme
    /// Kept clear in the top bars: the traffic lights on the left, the layout controls on the right.
    let leading: CGFloat
    let trailing: CGFloat
    @Environment(AppModel.self) private var model
    /// Sizes while a divider is being dragged; saved to the workspace when the drag ends.
    @State private var dragging: [Double]?
    @State private var dragStart: [Double]?
    @State private var tabDrag = TabDrag()

    /// The gap between panes, with the divider line in its middle.
    static let gap: CGFloat = 9
    static let minimumSide: CGFloat = 160

    var body: some View {
        let workspace = model.workspace
        GeometryReader { proxy in
            if workspace.layout == .grid, workspace.panes.count == 4 {
                grid(in: proxy.size)
            } else {
                columns(in: proxy.size)
            }
        }
        .overlay { TabDragOverlay(theme: theme) }
        .coordinateSpace(.named(TabDrag.space))
        .background(WindowMoveLock(locked: tabDrag.holdsWindow || dragging != nil))
        .environment(tabDrag)
    }

    private func topBar(first: Bool, last: Bool) -> PaneBarInsets {
        PaneBarInsets(leading: first ? leading : 4, trailing: last ? trailing : 0)
    }

    // MARK: Columns

    private func columns(in size: CGSize) -> some View {
        let panes = model.workspace.panes
        let fractions = dragging ?? columnFractions(panes.count)
        let usable = max(0, size.width - Self.gap * CGFloat(panes.count - 1))
        return HStack(spacing: 0) {
            ForEach(Array(panes.enumerated()), id: \.element.id) { index, pane in
                PaneView(paneID: pane.id, bar: topBar(first: index == 0, last: index == panes.count - 1), theme: theme)
                    .frame(width: usable * fractions[index])
                if index < panes.count - 1 {
                    DividerHandle(axis: .vertical, theme: theme) { translation in
                        resize(after: index, by: translation / max(usable, 1), current: fractions, count: panes.count)
                    } onEnd: {
                        finishDrag(.columns(panes.count))
                    }
                    .frame(width: Self.gap)
                }
            }
        }
    }

    private func columnFractions(_ count: Int) -> [Double] {
        let layout = PaneLayout.columns(count)
        if let saved = model.workspace.fractions[layout], saved.count == count { return saved }
        return Array(repeating: 1 / Double(count), count: count)
    }

    /// Moves the divider after column `index`: the columns either side trade width, each kept above a minimum.
    private func resize(after index: Int, by delta: Double, current: [Double], count: Int) {
        if dragStart == nil { dragStart = current }
        guard var sizes = dragStart else { return }
        let minimum = 0.08
        let pair = sizes[index] + sizes[index + 1]
        let left = min(max(sizes[index] + delta, minimum), pair - minimum)
        sizes[index] = left
        sizes[index + 1] = pair - left
        dragging = sizes
    }

    private func finishDrag(_ layout: PaneLayout) {
        if let dragging { model.workspace.setFractions(dragging, for: layout) }
        dragging = nil
        dragStart = nil
    }

    // MARK: Grid

    private func grid(in size: CGSize) -> some View {
        let panes = model.workspace.panes
        let split = dragging ?? gridFractions
        let width = max(0, size.width - Self.gap)
        let height = max(0, size.height - Self.gap)
        let columnDivider = DividerHandle(axis: .vertical, theme: theme) { translation in
            dragGrid(column: translation / max(width, 1), row: 0, current: split)
        } onEnd: {
            finishDrag(.grid)
        }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                PaneView(paneID: panes[0].id, bar: topBar(first: true, last: false), theme: theme).frame(width: width * split[0])
                columnDivider.frame(width: Self.gap)
                PaneView(paneID: panes[1].id, bar: topBar(first: false, last: true), theme: theme)
            }
            .frame(height: height * split[1])
            DividerHandle(axis: .horizontal, theme: theme) { translation in
                dragGrid(column: 0, row: translation / max(height, 1), current: split)
            } onEnd: {
                finishDrag(.grid)
            }
            .frame(height: Self.gap)
            HStack(spacing: 0) {
                PaneView(paneID: panes[2].id, bar: PaneBarInsets(movesWindow: false), theme: theme).frame(width: width * split[0])
                columnDivider.frame(width: Self.gap)
                PaneView(paneID: panes[3].id, bar: PaneBarInsets(movesWindow: false), theme: theme)
            }
        }
    }

    private var gridFractions: [Double] {
        if let saved = model.workspace.fractions[.grid], saved.count == 2 { return saved }
        return [0.5, 0.5]
    }

    private func dragGrid(column: Double, row: Double, current: [Double]) {
        if dragStart == nil { dragStart = current }
        guard let start = dragStart else { return }
        dragging = [min(max(start[0] + column, 0.15), 0.85), min(max(start[1] + row, 0.15), 0.85)]
    }
}

/// The gap between two panes: a thin line that brightens under the pointer and drags to resize.
private struct DividerHandle: View {
    let axis: Axis
    let theme: Theme
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    @Environment(TabDrag.self) private var tabDrag
    @State private var hovering = false
    @State private var id = UUID()

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
            Rectangle()
                .fill(hovering ? theme.accent.color.opacity(0.7) : theme.rule.color)
                .frame(width: axis == .vertical ? (hovering ? 2 : 1) : nil, height: axis == .horizontal ? (hovering ? 2 : 1) : nil)
        }
        .pointerStyle(axis == .vertical ? .columnResize : .rowResize)
        .onHover {
            hovering = $0
            tabDrag.setHold($0, by: id)
        }
        .onDisappear { tabDrag.setHold(false, by: id) }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    onDrag(axis == .vertical ? value.translation.width : value.translation.height)
                }
                .onEnded { _ in onEnd() }
        )
    }
}

/// One pane: its tabs, the document of the one it shows (or a choice of tabs), and a click anywhere in it focuses it.
struct PaneView: View {
    let paneID: Pane.ID
    let bar: PaneBarInsets
    let theme: Theme
    @Environment(AppModel.self) private var model
    @Environment(TabDrag.self) private var tabDrag

    var body: some View {
        let workspace = model.workspace
        if let index = workspace.panes.firstIndex(where: { $0.id == paneID }) {
            let tab = workspace.tab(workspace.panes[index].tabID)
            VStack(spacing: 0) {
                if !model.zen {
                    TabBar(index: index, paneID: paneID, insets: bar, theme: theme)
                }
                if let document = tab?.document {
                    DocumentReader(document: document, theme: theme)
                        .id(document.url)
                } else {
                    EmptyPane(index: index, theme: theme)
                }
            }
            .tabDropTarget(paneID, in: tabDrag)
            .background(PaneFocusMonitor { [weak workspace] in workspace?.focus(index) })
            .overlay {
                PaneDropTarget(
                    allowsSides: workspace.canAddPane && tab != nil,
                    color: theme.accent.ns
                ) { url, side in
                    model.dropFile(url, on: index, side: side)
                }
            }
        }
    }
}

/// Over a pane, for a file dragged from the sidebar or Finder: shows where it would land (the whole pane, or the half
/// where a new pane would open) and takes the drop. An AppKit view, so it sits above the PDF and text views, which
/// would otherwise receive the drag.
private struct PaneDropTarget: NSViewRepresentable {
    let allowsSides: Bool
    let color: NSColor
    let onDrop: @MainActor (URL, DropSide) -> Void

    func makeNSView(context: Context) -> DropTargetView {
        let view = DropTargetView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: DropTargetView, context: Context) {
        view.allowsSides = allowsSides
        view.color = color
        view.onDrop = onDrop
    }
}

final class DropTargetView: NSView {
    var allowsSides = true
    var color: NSColor = .controlAccentColor
    var onDrop: @MainActor (URL, DropSide) -> Void = { _, _ in }
    private let zone = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        zone.cornerRadius = 10
        zone.borderWidth = 2
        zone.isHidden = true
        layer?.addSublayer(zone)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Always over the pane, so never in the way of clicks: drags find it through their registered types.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The outer thirds open a new pane on that side, when there is room for one; the rest replaces the pane's file.
    func side(at point: NSPoint) -> DropSide {
        guard allowsSides, bounds.width > 0 else { return .center }
        if point.x < bounds.width * 0.3 { return .leading }
        if point.x > bounds.width * 0.7 { return .trailing }
        return .center
    }

    func rect(for side: DropSide) -> NSRect {
        let inset = bounds.insetBy(dx: 6, dy: 6)
        switch side {
        case .center: return inset
        case .leading: return NSRect(x: inset.minX, y: inset.minY, width: inset.width / 2, height: inset.height)
        case .trailing: return NSRect(x: inset.midX, y: inset.minY, width: inset.width / 2, height: inset.height)
        }
    }

    /// Lights the part of the pane the file would land in; nil puts it out.
    func highlight(_ side: DropSide?) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        if let side {
            zone.frame = rect(for: side)
            zone.backgroundColor = color.withAlphaComponent(0.16).cgColor
            zone.borderColor = color.withAlphaComponent(0.75).cgColor
        }
        zone.isHidden = side == nil
        CATransaction.commit()
    }

    private func fileURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard fileURL(sender) != nil else { return [] }
        highlight(side(at: convert(sender.draggingLocation, from: nil)))
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { highlight(nil) }

    override func draggingEnded(_ sender: NSDraggingInfo) { highlight(nil) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlight(nil)
        guard let url = fileURL(sender) else { return false }
        let side = side(at: convert(sender.draggingLocation, from: nil))
        // After the drag session returns: the drop rebuilds the panes, this view included.
        DispatchQueue.main.async { [onDrop] in onDrop(url, side) }
        return true
    }
}

/// A pane with nothing in it: the tabs not shown anywhere, to pick one, or a file to open.
private struct EmptyPane: View {
    let index: Int
    let theme: Theme
    @Environment(AppModel.self) private var model

    var body: some View {
        let workspace = model.workspace
        let hidden = workspace.tabs.filter { !workspace.isVisible($0) }
        VStack(alignment: .leading, spacing: 10) {
            Text(hidden.isEmpty ? "Nenhuma outra aba aberta" : "Mostrar neste painel")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.heading.color)
            ForEach(hidden) { tab in
                Button {
                    workspace.show(tab, in: index)
                } label: {
                    Label(tab.name, systemImage: tab.isPDF ? "doc.richtext" : "doc.text")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.text.color)
            }
            Button("Abrir arquivo…") {
                workspace.focus(index)
                model.presentOpenPanel()
            }
            .buttonStyle(.glass)
            .padding(.top, 4)
        }
        .font(.system(size: 12.5))
        .frame(maxWidth: 280)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Watches mouse-downs in the window and reports the ones inside this view, without taking them from the views that
/// handle them (the PDF and text views run their own tracking).
private struct PaneFocusMonitor: NSViewRepresentable {
    let onClick: @MainActor () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onClick = onClick
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stop()
    }

    final class MonitorView: NSView {
        var onClick: @MainActor () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window else { return }
                    if self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.onClick() }
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Never in the way of clicks: the panes' own views receive them.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The layouts of the reading area, as small drawings: one to four columns, and the grid.
struct LayoutPicker: View {
    let theme: Theme
    @Environment(AppModel.self) private var model

    var body: some View {
        let workspace = model.workspace
        HStack(spacing: 2) {
            ForEach(PaneLayout.allCases) { layout in
                let active = workspace.layout == layout
                Button {
                    workspace.setLayout(layout)
                } label: {
                    LayoutGlyph(layout: layout, color: active ? theme.accent.color : theme.secondaryText.color)
                        .frame(width: 26, height: 24)
                        .background(active ? theme.accent.color.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(layout.title) (⌥⌘\(PaneLayout.allCases.firstIndex(of: layout)! + 1))")
            }
        }
    }
}

private struct LayoutGlyph: View {
    let layout: PaneLayout
    let color: Color

    var body: some View {
        let cell = RoundedRectangle(cornerRadius: 1.5, style: .continuous)
        Group {
            if layout == .grid {
                VStack(spacing: 1.5) {
                    HStack(spacing: 1.5) { cell.stroke(color, lineWidth: 1.2); cell.stroke(color, lineWidth: 1.2) }
                    HStack(spacing: 1.5) { cell.stroke(color, lineWidth: 1.2); cell.stroke(color, lineWidth: 1.2) }
                }
            } else {
                HStack(spacing: 1.5) {
                    ForEach(0..<layout.slotCount, id: \.self) { _ in cell.stroke(color, lineWidth: 1.2) }
                }
            }
        }
        .frame(width: 17, height: 12)
    }
}
