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
    @State private var showsCarPlayUnavailable = false

    private static let carPlayBundleID = "com.apple.CarPlayApp"
    private static let carPlayTileID = "system:" + carPlayBundleID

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
                                 if id == Self.carPlayTileID {
                                     showsCarPlayUnavailable = true
                                 } else {
                                     entries.first(where: { $0.id == id })?.open(from: frame)
                                 }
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
                    var firstPage = await render(builtIns)
                    let libraryTiles = await render(entries.filter { $0.item != nil })
                    guard !Task.isCancelled else { return }
                    guard !firstPage.isEmpty, firstPage.count == builtIns.count else {
                        HuskLog.log("home", "Husk built-in tile artwork incomplete")
                        onReady(false)
                        return
                    }
                    if let carPlay = carPlayTile() { firstPage.append(carPlay) }
                    native = NativeBoard(revision: key, firstPage: firstPage, libraryTiles: libraryTiles)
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
        .alert("Can’t open CarPlay", isPresented: $showsCarPlayUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open CarPlay from the iOS Home Screen instead.")
        }
    }

    private func carPlayTile() -> HuskNativeHomeTile? {
        guard let image = systemArtwork(Self.carPlayBundleID, size: Springboard.Metrics.icon) else {
            HuskLog.log("home", "IconServices artwork unavailable: \(Self.carPlayBundleID); leaving it off the first page")
            return nil
        }
        return HuskNativeHomeTile(identifier: Self.carPlayTileID, title: "CarPlay", artwork: image)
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
            guard let image, image.cgImage != nil else {
                HuskLog.log("home", "tile artwork unavailable: \(entry.title); leaving it off")
                continue
            }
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
