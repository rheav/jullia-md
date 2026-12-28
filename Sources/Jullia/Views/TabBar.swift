import AppKit
import JulliaCore
import SwiftUI

/// What the panes' tab bars share: the tab being dragged, which can leave its bar for another pane, and what holds
/// the window still under the pointer.
@MainActor @Observable
final class TabDrag {
    /// The space the drag is measured in: the whole reading area.
    nonisolated static let space = "panes"

    fileprivate(set) var tab: DocumentTab.ID?
    /// The other pane the tab is over, where letting go moves it; nil over its own.
    fileprivate(set) var target: Pane.ID?
    /// Where the tab is while it is over another pane.
    fileprivate(set) var frame = CGRect.zero
    /// The controls under the pointer (or in use) that must not move the window, though they sit in its title bar.
    fileprivate(set) var holds: Set<AnyHashable> = []

    @ObservationIgnored fileprivate var panes: [Pane.ID: CGRect] = [:]
    @ObservationIgnored fileprivate var chips: [DocumentTab.ID: CGRect] = [:]

    var holdsWindow: Bool { !holds.isEmpty || tab != nil }

    func setHold(_ held: Bool, by id: AnyHashable) {
        if held { holds.insert(id) } else { holds.remove(id) }
    }

    fileprivate func end() {
        tab = nil
        target = nil
    }
}

/// A pane's own tabs, across its top: where the tabs are says which pane they belong to. Tabs are as wide as their
/// names, share the width when it runs short, and scroll past a minimum. A tab dragged along the bar changes places
/// with the tabs it passes; let go over another pane, it moves there.
struct TabBar: View {
    let index: Int
    let paneID: Pane.ID
    let insets: PaneBarInsets
    let theme: Theme
    @Environment(AppModel.self) private var model
    @Environment(TabDrag.self) private var shared
    @State private var drag: Drag?

    /// The tab being dragged: the slot it started in, the tabs' widths then, its frame then, and how far the pointer
    /// has taken it from the slot it is in now.
    private struct Drag {
        let start: Int
        let widths: [CGFloat]
        let frame: CGRect
        var offset: CGFloat
    }

    static let height: CGFloat = 40
    private static let widest: CGFloat = 320
    private static let narrowest: CGFloat = 84
    static let spacing: CGFloat = 4
    /// The + button and some empty bar to drag the window by.
    private static let reserved: CGFloat = 52
    private static let closeButton: CGFloat = 24

    var body: some View {
        let workspace = model.workspace
        let split = workspace.panes.count > 1
        let focused = split && workspace.focusedPane == index
        GeometryReader { proxy in
            let tabs = workspace.tabs(in: index)
            let available = max(0, proxy.size.width - Self.reserved - (split ? Self.closeButton : 0))
            let widths = Self.widths(names: tabs.map { TabChip.width(of: $0.name) }, in: available)
            let total = widths.reduce(0, +) + Self.spacing * CGFloat(max(tabs.count - 1, 0))
            HStack(spacing: 6) {
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: Self.spacing) {
                            ForEach(Array(tabs.enumerated()), id: \.element.id) { slot, tab in
                                let dragged = shared.tab == tab.id
                                TabChip(tab: tab, theme: theme)
                                    .frame(width: widths[slot])
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TabDrag.space)) } action: { shared.chips[tab.id] = $0 }
                                    .offset(x: dragged ? drag?.offset ?? 0 : 0)
                                    .opacity(dragged && shared.target != nil ? 0.35 : 1)
                                    .zIndex(dragged ? 1 : 0)
                                    // The dragged tab stays under the pointer while the others slide.
                                    .transaction { if dragged { $0.animation = nil } }
                                    .gesture(reorder(tab, widths: widths))
                                    .onDisappear { if shared.tab == tab.id { shared.end() } }
                                    .id(tab.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .frame(width: min(total, available))
                    .onHover { shared.setHold($0, by: paneID) }
                    .onDisappear { shared.setHold(false, by: paneID) }
                    .onChange(of: workspace.panes.indices.contains(index) ? workspace.panes[index].tabID : nil, initial: true) { _, id in
                        guard let id else { return }
                        withAnimation(.smooth(duration: 0.2)) { scroller.scrollTo(id) }
                    }
                }
                Button {
                    workspace.focus(index)
                    model.presentOpenPanel()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.secondaryText.color)
                .help(split ? "Abrir arquivo neste painel (⌘O)" : "Abrir arquivo (⌘O)")
                Spacer(minLength: 0)
                if split {
                    Button {
                        workspace.closePane(index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondaryText.color)
                    .help("Fechar painel (as abas continuam abertas)")
                    .accessibilityLabel("Fechar painel")
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing + 10)
        // Centred on the traffic lights' row.
        .frame(height: 32)
        .padding(.top, 2)
        .frame(height: Self.height, alignment: .top)
        .background {
            if insets.movesWindow {
                Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(focused ? theme.accent.color.opacity(0.8) : theme.rule.color)
                .frame(height: focused ? 2 : 1)
        }
    }

    /// Moves the tab to the slot the pointer has taken it to, past half of each tab on the way. Over another pane,
    /// the tab follows the pointer there and moves to that pane when it is let go.
    private func reorder(_ tab: DocumentTab, widths: [CGFloat]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TabDrag.space))
            .onChanged { value in
                let workspace = model.workspace
                let current = workspace.tabs(in: index).firstIndex { $0.id == tab.id } ?? 0
                let begun = shared.tab == tab.id ? drag : nil
                let start = begun ?? Drag(start: current, widths: widths, frame: shared.chips[tab.id] ?? .zero, offset: 0)
                shared.tab = tab.id
                let over = shared.panes.first { $0.value.contains(value.location) }?.key
                shared.target = over == paneID ? nil : over
                shared.frame = start.frame.offsetBy(dx: value.translation.width, dy: value.translation.height)
                var now = current
                if shared.target == nil {
                    now = Self.slot(from: start.start, moved: value.translation.width, widths: start.widths)
                    if now != current {
                        withAnimation(.smooth(duration: 0.18)) { workspace.move(tab, toSlot: now) }
                    }
                }
                let origin = Self.origin(of: start.start, widths: start.widths)
                var order = start.widths
                order.insert(order.remove(at: start.start), at: min(now, order.count - 1))
                drag = Drag(start: start.start, widths: start.widths, frame: start.frame,
                            offset: shared.target == nil ? origin + value.translation.width - Self.origin(of: now, widths: order) : 0)
            }
            .onEnded { _ in
                let workspace = model.workspace
                let pane = shared.target.flatMap { id in workspace.panes.firstIndex { $0.id == id } }
                withAnimation(.smooth(duration: 0.18)) {
                    drag = nil
                    shared.end()
                }
                if let pane { workspace.move(tab, toPane: pane) }
            }
    }

    /// Each tab's width: what its name asks for, up to a comfortable size. Short of room, the longest give way first.
    static func widths(names: [CGFloat], in available: CGFloat) -> [CGFloat] {
        var room = available - spacing * CGFloat(max(names.count - 1, 0))
        var limit = widest
        for (index, name) in names.sorted().enumerated() {
            let share = room / CGFloat(names.count - index)
            if name > share { limit = min(limit, share); break }
            room -= name
        }
        return names.map { min($0, max(narrowest, limit.rounded(.down))) }
    }

    /// Where the tab at `index` starts along the bar.
    private static func origin(of index: Int, widths: [CGFloat]) -> CGFloat {
        widths.prefix(index).reduce(0, +) + spacing * CGFloat(index)
    }

    /// The slot a tab dragged `moved` points from `start` lands in: past each tab whose middle its edge has crossed.
    static func slot(from start: Int, moved: CGFloat, widths: [CGFloat]) -> Int {
        guard widths.indices.contains(start) else { return start }
        let leading = origin(of: start, widths: widths) + moved
        let trailing = leading + widths[start]
        let middle = { (index: Int) in origin(of: index, widths: widths) + widths[index] / 2 }
        let after = widths.indices.filter { $0 > start && trailing > middle($0) }.count
        let before = widths.indices.filter { $0 < start && leading < middle($0) }.count
        return start + after - before
    }
}

/// Over the panes while a tab is dragged from one to another: the pane it would move to lights up, and the tab
/// follows the pointer.
struct TabDragOverlay: View {
    let theme: Theme
    @Environment(AppModel.self) private var model
    @Environment(TabDrag.self) private var shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let target = shared.target, let pane = shared.panes[target], let tab = model.workspace.tab(shared.tab) {
                let zone = pane.insetBy(dx: 6, dy: 6)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.accent.color.opacity(0.16))
                    .strokeBorder(theme.accent.color.opacity(0.75), lineWidth: 2)
                    .frame(width: zone.width, height: zone.height)
                    .offset(x: zone.minX, y: zone.minY)
                TabChip(tab: tab, theme: theme)
                    .frame(width: shared.frame.width)
                    .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.15), radius: 10, y: 4)
                    .offset(x: shared.frame.minX, y: shared.frame.minY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Records where a pane is, for tabs dragged over it.
    func tabDropTarget(_ pane: Pane.ID, in drag: TabDrag) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TabDrag.space)) } action: { drag.panes[pane] = $0 }
            .onDisappear { drag.panes[pane] = nil }
    }
}

/// Holds the window still while the pointer is over a tab or a divider. They sit in the title bar, where the window
/// server would move the whole window with what is being dragged; anywhere else on the bars still moves it.
struct WindowMoveLock: NSViewRepresentable {
    let locked: Bool

    final class Lock: NSView {
        var locked = false {
            didSet { window?.isMovable = !locked }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            window?.isMovable = true
            newWindow?.isMovable = !locked
        }
    }

    func makeNSView(context: Context) -> Lock { Lock() }

    func updateNSView(_ view: Lock, context: Context) { view.locked = locked }
}

/// One tab: icon, name (italic while it is a preview) and ✕. The one its pane shows stands out, and the focused
/// pane's is ringed in the accent colour.
private struct TabChip: View {
    let tab: DocumentTab
    let theme: Theme
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let workspace = model.workspace
        let active = workspace.focusedTab?.id == tab.id
        let shown = workspace.isVisible(tab)
        HStack(spacing: 6) {
            Image(systemName: tab.isPDF ? "doc.richtext" : "doc.text")
                .font(.system(size: 11))
                .frame(width: 14)
                .foregroundStyle(active ? theme.accent.color : theme.secondaryText.color)
            Text(tab.name)
                .italic(tab.isPreview)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(active ? theme.heading.color : (shown ? theme.text.color : theme.secondaryText.color))
            Spacer(minLength: 0)
            Button {
                workspace.close(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.secondaryText.color)
            .opacity(hovering || shown ? 1 : 0)
            .help("Fechar aba (⌘W)")
        }
        .font(.system(size: 12))
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 28)
        .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            if shown {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(active ? theme.accent.color.opacity(theme.isDark ? 0.45 : 0.55) : theme.rule.color, lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { workspace.select(tab) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.pin(tab) })
        .onHover { hovering = $0 }
        .help(tab.isPreview ? "\(tab.url.path)\nPrévia: dê duplo clique para manter a aba" : tab.url.path)
        .contextMenu {
            if tab.isPreview {
                Button("Manter aba") { workspace.pin(tab) }
            }
            Button("Abrir ao lado") { workspace.open(tab.url, as: .beside) }
                .disabled(workspace.isVisible(tab))
            if workspace.panes.count > 1 {
                Menu("Mover para o painel") {
                    ForEach(workspace.panes.indices, id: \.self) { index in
                        Button("Painel \(index + 1)") { workspace.move(tab, toPane: index) }
                            .disabled(workspace.group(of: tab) == index)
                    }
                }
            }
            Divider()
            Button("Fechar") { workspace.close(tab) }
            Button("Fechar outras") { workspace.closeOthers(than: tab) }
                .disabled(workspace.tabs(in: workspace.group(of: tab)).count < 2)
            Button("Fechar à direita") { workspace.closeTabsToRight(of: tab) }
                .disabled(workspace.tabs(in: workspace.group(of: tab)).last?.id == tab.id)
            Divider()
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([tab.url]) }
        }
    }

    private var background: Color {
        if model.workspace.isVisible(tab) { return theme.surface.color }
        return hovering ? theme.text.color.opacity(0.07) : .clear
    }

    /// The width that shows a name whole: the text, and the icon, ✕ and spacing around it.
    static func width(of name: String) -> CGFloat {
        ceil((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) + 66
    }
}
