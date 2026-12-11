// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

// MARK: - Native icon source

/// Apple supplies the layout and icon views; Husk supplies every name, image, and action.
@available(iOS 27.0, *)
struct NativeSpringboard: View {
    let entries: [SpringboardEntry]
    let topInset: CGFloat
    @Binding var ready: Bool
    @Binding var editing: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var native: NativeBoard?
    @State private var removal: LibraryItem?

    private var dock: [SpringboardEntry] { SpringboardApp.dock.map(SpringboardEntry.app) }

    var body: some View {
        GeometryReader { geometry in
            let visible = entries + dock
            let identity = visible.map {
                TileRevision(id: $0.id, title: $0.title, path: $0.item?.iconPath, stamp: IconCache.stamp($0.item?.iconPath))
            }
            let key = BoardRevision(tiles: identity, scheme: scheme, scale: scale, appIcon: HuskAppIcon.current)
            let usableHeight = geometry.size.height - max(topInset, Springboard.Metrics.statusBarHeight)
                - Springboard.Metrics.gridTop - Springboard.Metrics.dockHeight
                - Springboard.Metrics.dockBottom - Springboard.Metrics.dotsHeight
            let rows = max(2, Int((usableHeight / Springboard.Metrics.rowHeight).rounded(.down)))
            let capacity = rows * Springboard.Metrics.columns

            if let native, native.revision == key {
                let grid = Array(native.tiles.prefix(entries.count))
                NativeFolder(board: native, capacity: capacity, pages: SpringboardPager.chunks(grid, size: capacity),
                             dock: Array(native.tiles.suffix(dock.count)), ready: $ready, editing: $editing,
                             open: { id, frame in
                                 visible.first(where: { $0.id == id })?.open(from: frame)
                             }, menu: { id, frame in
                                 menu(for: visible.first(where: { $0.id == id }), frame: frame)
                             })
                    .allowsHitTesting(ready)
                    .accessibilityHidden(!ready)
                    .accessibilityIdentifier("husk-native-home")
            }

            Color.clear
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: key) {
                    ready = false
                    let tiles = await render(visible)
                    if !Task.isCancelled, tiles.count == visible.count {
                        native = NativeBoard(revision: key, tiles: tiles)
                    }
                }
        }
        .background {
            if let removal {
                Color.clear
                    .removeItemDialog(removal, isPresented: Binding(
                        get: { self.removal != nil },
                        set: { if !$0 { self.removal = nil } }
                    ))
                    .allowsHitTesting(false)
            }
        }
    }

    private func render(_ entries: [SpringboardEntry]) async -> [HuskNativeHomeTile] {
        let size = max(Springboard.Metrics.icon, Springboard.Metrics.dockIcon)
        let pixels = Int((size * scale).rounded(.up))
        var tiles: [HuskNativeHomeTile] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            let image: UIImage?
            if let path = entry.item?.iconPath, let loaded = await IconCache.shared.load(path, pixels: pixels) {
                image = rasterize(
                    Image(uiImage: loaded)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: size * Springboard.Metrics.cornerRatio, style: .continuous))
                )
            } else {
                image = rasterize(SpringboardIconArt(entry: entry, size: size))
            }
            guard let image, image.cgImage != nil else { return [] }
            tiles.append(HuskNativeHomeTile(identifier: entry.id, title: entry.title, artwork: image))
        }
        return tiles
    }

    private func rasterize<V: View>(_ view: V) -> UIImage? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = scale
        return renderer.uiImage
    }

    private func menu(for entry: SpringboardEntry?, frame: CGRect) -> [UIMenuElement] {
        guard let entry, let item = entry.item else { return [] }
        var elements: [UIMenuElement] = [
            UIAction(title: item.isGame ? String(localized: "Play") : String(localized: "Open"),
                     image: UIImage(systemName: item.isGame ? "play.fill" : "arrow.up.forward.app")) { _ in
                entry.open(from: frame)
            }
        ]
        if case .game(let game) = item {
            elements.append(UIAction(title: String(localized: "Settings"), image: UIImage(systemName: "slider.horizontal.3")) { _ in
                SpringboardState.push(.gameSettings(game.id))
            })
        }
        let remove: String?
        switch item {
        case .game: remove = String(localized: "Remove")
        case .app where AndroidHost.shared.isReady: remove = String(localized: "Uninstall")
        default: remove = nil
        }
        if let remove {
            elements.append(UIMenu(options: .displayInline, children: [
                UIAction(title: remove, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in removal = item }
            ]))
        }
        return elements
    }
}

@available(iOS 27.0, *)
private struct NativeFolder: UIViewControllerRepresentable {
    let board: NativeBoard
    let capacity: Int
    let pages: [[HuskNativeHomeTile]]
    let dock: [HuskNativeHomeTile]
    @Binding var ready: Bool
    @Binding var editing: Bool
    let open: (String, CGRect) -> Void
    let menu: (String, CGRect) -> [UIMenuElement]

    final class Coordinator {
        var revision: BoardRevision?
        var capacity: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        HuskNativeHomeController.make() ?? UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let controller = controller as? HuskNativeHomeController else { return }
        let readiness = $ready
        let editing = $editing
        controller.onReady = { available in readiness.wrappedValue = available }
        controller.onEditingChanged = { active in editing.wrappedValue = active }
        controller.onOpen = open
        controller.menuItems = menu
        controller.dockMinimumHeight = Springboard.Metrics.dockHeight
        guard context.coordinator.revision != board.revision || context.coordinator.capacity != capacity else { return }
        context.coordinator.revision = board.revision
        context.coordinator.capacity = capacity
        controller.replacePages(pages, dock: dock)
    }
}

private struct NativeBoard {
    let revision: BoardRevision
    let tiles: [HuskNativeHomeTile]
}

private struct TileRevision: Equatable {
    let id: String
    let title: String
    let path: String?
    let stamp: TimeInterval
}

private struct BoardRevision: Equatable {
    let tiles: [TileRevision]
    let scheme: ColorScheme
    let scale: CGFloat
    let appIcon: HuskAppIcon
}
