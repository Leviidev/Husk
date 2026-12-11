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
    @State private var launchUnavailable: SystemHomeApp?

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
                let systemPages = native.systemTiles.isEmpty ? [] : [native.systemTiles]
                let pages = systemPages + SpringboardPager.chunks(native.tiles, size: capacity)
                NativeFolder(controller: controller, board: native, capacity: capacity, pages: pages, onReady: onReady,
                             open: { id, frame in
                                 if let app = SystemHomeApp.allCases.first(where: { $0.id == id }) {
                                     openSystemApp(app)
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
                    let systemTiles = systemTiles()
                    let tiles = await render(entries)
                    guard !Task.isCancelled else { return }
                    // A tile that cannot be rasterised is left off, the same as a
                    // missing Apple icon: the board mounts with what it has rather
                    // than falling back to a home screen with nothing on it.
                    guard !tiles.isEmpty else {
                        HuskLog.log("home", "no Husk tile artwork rendered")
                        onReady(false)
                        return
                    }
                    native = NativeBoard(revision: key, systemTiles: systemTiles, tiles: tiles)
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
        .alert(item: $launchUnavailable) { app in
            Alert(title: Text("Can’t open \(app.title)"),
                  message: Text("Open this app from the iOS Home Screen instead."),
                  dismissButton: .default(Text("OK")))
        }
    }

    private func systemTiles() -> [HuskNativeHomeTile] {
        var tiles: [HuskNativeHomeTile] = []
        for app in SystemHomeApp.allCases {
            // An Apple app this device does not have is left off the first page,
            // not treated as a failure. CarPlay is the case that matters: it is
            // not an iPadOS app, so IconServices has no artwork for it on an
            // iPad, and one missing icon used to discard the whole native board
            // and leave the replica behind it.
            guard let art = HuskNativeHomeController.systemArtwork(bundleIdentifier: app.rawValue,
                                                                  pointSize: Springboard.Metrics.icon,
                                                                  scale: scale),
                  let pixels = art.cgImage else {
                HuskLog.log("home", "IconServices artwork unavailable: \(app.rawValue); leaving it off the first page")
                continue
            }
            HuskLog.log("home", "IconServices artwork: \(app.rawValue) at \(pixels.width)×\(pixels.height)")
            tiles.append(HuskNativeHomeTile(identifier: app.id, title: app.title, artwork: art))
        }
        return tiles
    }

    private func openSystemApp(_ app: SystemHomeApp) {
        guard app == .settings, let url = URL(string: UIApplication.openSettingsURLString) else {
            launchUnavailable = app
            return
        }
        UIApplication.shared.open(url) { opened in
            if !opened { launchUnavailable = app }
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
        HuskLog.log("home", "Submitting \(pages.count) native pages, \(pages.first?.count ?? 0) icons on the first page, empty dock")
        controller.replacePages(pages, dock: [])
    }
}

private enum SystemHomeApp: String, CaseIterable, Identifiable {
    case settings = "com.apple.Preferences"
    case safari = "com.apple.mobilesafari"
    case carPlay = "com.apple.CarPlayApp"

    var id: String { "system:" + rawValue }

    var title: String {
        switch self {
        case .settings: return "Settings"
        case .safari: return "Safari"
        case .carPlay: return "CarPlay"
        }
    }
}

private struct NativeBoard {
    let revision: BoardRevision
    let systemTiles: [HuskNativeHomeTile]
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
