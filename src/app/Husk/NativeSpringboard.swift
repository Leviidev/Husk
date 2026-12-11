// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

// MARK: - Native icon source

/// Apple supplies the layout and icon views; Husk supplies every name, image, and action.
@available(iOS 16.0, *)
struct NativeSpringboard: View {
    let entries: [SpringboardEntry]
    let topInset: CGFloat
    let controller: HuskNativeHomeController
    let onReady: (Bool) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var native: NativeBoard?
    @State private var removal: LibraryItem?

    var body: some View {
        GeometryReader { geometry in
            let identity = entries.map {
                TileRevision(id: $0.id, title: $0.title, path: $0.item?.iconPath, stamp: IconCache.stamp($0.item?.iconPath))
            }
            let key = BoardRevision(tiles: identity, scheme: scheme, scale: scale, appIcon: HuskAppIcon.current)
            let usableHeight = geometry.size.height - max(topInset, Springboard.Metrics.statusBarHeight)
                - Springboard.Metrics.gridTop - Springboard.Metrics.dockHeight
                - Springboard.Metrics.dockBottom - Springboard.Metrics.dotsHeight
            let rows = max(2, Int((usableHeight / Springboard.Metrics.rowHeight).rounded(.down)))
            let capacity = rows * Springboard.Metrics.columns

            if let native, native.revision == key {
                let libraryPages = native.libraryTiles.isEmpty ? [] : SpringboardPager.chunks(native.libraryTiles, size: capacity)
                let pages = [native.firstPage] + libraryPages
                NativeFolder(controller: controller, board: native, capacity: capacity, pages: pages, onReady: onReady,
                             open: { id, frame in
                                 guard let entry = entries.first(where: { $0.id == id }) else {
                                     HuskLog.log("home", "tile action \(id) has no entry")
                                     return
                                 }
                                 let route = entry.app.map { "app \($0.rawValue)" } ?? "library item"
                                 HuskLog.log("home", "tile action \(id) -> \(route) from \(frame)")
                                 entry.open(from: frame)
                             }, menu: { id, frame in
                                 menu(for: entries.first(where: { $0.id == id }), frame: frame)
                             })
                    .accessibilityIdentifier("husk-native-home")
            }

            Color.clear
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: key) {
                    guard native?.revision != key else { return }
                    let builtIns = entries.filter { $0.app != nil }
                    let installed = entries.filter { $0.item != nil }
                    let builtInTiles = await render(builtIns)
                    let installedTiles = await render(installed)
                    guard !Task.isCancelled else { return }
                    guard !builtInTiles.isEmpty, builtInTiles.count == builtIns.count else {
                        HuskLog.log("home", "Husk built-in tile artwork incomplete")
                        onReady(false)
                        return
                    }
                    // An installed app is an icon on the home screen like any other: it
                    // follows Husk's own screens on the page they are on, and continues
                    // on a page of its own only once that one is full.
                    let room = max(0, capacity - builtInTiles.count)
                    let firstPage = builtInTiles + installedTiles.prefix(room)
                    let laterPages = Array(installedTiles.dropFirst(room))
                    HuskLog.log("home", "home: \(firstPage.count) icons on the first page "
                        + "(\(builtInTiles.count) Husk screens, \(firstPage.count - builtInTiles.count) installed); "
                        + "\(laterPages.count) on later pages")
                    native = NativeBoard(revision: key, firstPage: Array(firstPage), libraryTiles: laterPages)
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

    private func systemArtwork(_ bundleID: String, size: CGFloat) -> UIImage? {
        guard let image = HuskNativeHomeController.systemArtwork(bundleIdentifier: bundleID, pointSize: size, scale: scale),
              let pixels = image.cgImage else {
            return nil
        }
        HuskLog.log("home", "IconServices artwork: \(bundleID) at \(pixels.width)×\(pixels.height)")
        return image
    }

    private func render(_ entries: [SpringboardEntry]) async -> [HuskNativeHomeTile] {
        let size = max(Springboard.Metrics.icon, Springboard.Metrics.dockIcon)
        let pixels = Int((size * scale).rounded(.up))
        var tiles: [HuskNativeHomeTile] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            let image: UIImage?
            if let bundleID = entry.app?.artworkBundleID {
                if let artwork = systemArtwork(bundleID, size: size) {
                    image = artwork
                } else {
                    HuskLog.log("home", "IconServices artwork unavailable: \(bundleID); using Husk’s drawn artwork")
                    image = rasterize(SpringboardIconArt(entry: entry, size: size))
                }
            } else if let path = entry.item?.iconPath, let loaded = await IconCache.shared.load(path, pixels: pixels) {
                HuskLog.log("home", "icon for \(entry.title) from \(path)")
                image = rasterize(
                    Image(uiImage: loaded)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: size * Springboard.Metrics.cornerRatio, style: .continuous))
                )
            } else {
                HuskLog.log("home", "no icon of its own for \(entry.title) "
                    + "(\(entry.item?.iconPath == nil ? "none extracted" : "unreadable at \(entry.item!.iconPath!)")); "
                    + "drawing Husk’s placeholder")
                image = rasterize(SpringboardIconArt(entry: entry, size: size))
            }
            guard let image, image.cgImage != nil else {
                HuskLog.log("home", "tile artwork unavailable: \(entry.title); drawing a bare placeholder")
                tiles.append(HuskNativeHomeTile(identifier: entry.id, title: entry.title,
                                                artwork: Self.placeholder(title: entry.title, size: size, scale: scale)))
                continue
            }
            tiles.append(HuskNativeHomeTile(identifier: entry.id, title: entry.title, artwork: image))
        }
        return tiles
    }

    /// A tile's artwork even when nothing can be drawn from the app: a plain rounded
    /// square, so a person sees the app they installed rather than a hole in the grid.
    private static func placeholder(title: String, size: CGFloat, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        return renderer.image { _ in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            let path = UIBezierPath(roundedRect: rect,
                                    cornerRadius: size * Springboard.Metrics.cornerRatio)
            UIColor.tertiarySystemFill.setFill()
            path.fill()
            let initial = String(title.prefix(1)).uppercased() as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size * 0.42, weight: .semibold),
                .foregroundColor: UIColor.secondaryLabel,
            ]
            let drawn = initial.size(withAttributes: attributes)
            initial.draw(at: CGPoint(x: (size - drawn.width) / 2, y: (size - drawn.height) / 2),
                         withAttributes: attributes)
        }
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

@available(iOS 16.0, *)
private struct NativeFolder: UIViewControllerRepresentable {
    let controller: HuskNativeHomeController
    let board: NativeBoard
    let capacity: Int
    let pages: [[HuskNativeHomeTile]]
    let onReady: (Bool) -> Void
    let open: (String, CGRect) -> Void
    let menu: (String, CGRect) -> [UIMenuElement]

    final class Coordinator {
        var revision: BoardRevision?
        var capacity: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> HuskNativeHomeController { controller }

    static func dismantleUIViewController(_ controller: HuskNativeHomeController, coordinator: Coordinator) {
        controller.onReady = nil
        controller.onOpen = nil
        controller.menuItems = nil
    }

    func updateUIViewController(_ controller: HuskNativeHomeController, context: Context) {
        controller.onReady = onReady
        controller.onOpen = open
        controller.menuItems = menu
        controller.dockMinimumHeight = Springboard.Metrics.dockHeight
        guard context.coordinator.revision != board.revision || context.coordinator.capacity != capacity else { return }
        context.coordinator.revision = board.revision
        context.coordinator.capacity = capacity
        let firstPage = pages.first?.map(\.title).joined(separator: ", ") ?? ""
        HuskLog.log("home", "Submitting \(pages.count) native pages; first page: \(firstPage); empty dock")
        controller.replacePages(pages, dock: [])
    }
}

private struct NativeBoard {
    let revision: BoardRevision
    let firstPage: [HuskNativeHomeTile]
    let libraryTiles: [HuskNativeHomeTile]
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
