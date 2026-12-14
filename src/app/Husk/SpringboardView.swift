// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

// MARK: - the home screen

/// The SwiftUI replica for devices and accessibility modes that cannot use native home.
struct SpringboardView: View {
    let entries: [SpringboardEntry]
    let topInset: CGFloat

    @State private var page = 0
    /// How many pages the grid came out as, which is what the dots draw. The grid
    /// does the paging itself, because how many icons fit depends on the screen
    /// the app turned out to be on -- and on which way it is held.
    @State private var pageCount = 1

    var body: some View {
        VStack(spacing: 0) {
            SpringboardStatusBar(topInset: topInset)
            SpringboardPager(entries: entries, page: $page, pageCount: $pageCount)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, Springboard.Metrics.gridTop)
            SpringboardDots(count: pageCount, page: page)
            if !SpringboardApp.dock.isEmpty { SpringboardDock() }
            Color.clear.frame(height: Springboard.Metrics.dockBottom)
        }
        .accessibilityIdentifier("husk-replica-home")
    }
}

// MARK: - wallpaper

/// The built-in wallpaper shared by native home, the replica, and the picker.
///
/// Drawn rather than shipped as a photograph: it has to sit behind white labels
/// and a translucent dock at any size and in either appearance, and a picture
/// would have to be bundled at several sizes to do the same.
struct SpringboardWallpaper: View {
    @ObservedObject private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Springboard.WallpaperKind.key) private var selection = Springboard.WallpaperKind.classic
    private let preview: Springboard.WallpaperKind?

    init(preview: Springboard.WallpaperKind? = nil) { self.preview = preview }

    private var kind: Springboard.WallpaperKind { preview ?? selection }

    var body: some View {
        Group {
            if kind == .classic {
                Color(red: 0.05, green: 0.06, blue: 0.10)
            } else {
                ZStack {
                    LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                    ForEach(Array(glows.enumerated()), id: \.offset) { _, glow in
                        RadialGradient(colors: [glow.color, .clear],
                                       center: glow.center, startRadius: glow.start, endRadius: glow.end)
                    }
                }
                .overlay(
                    LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
                )
            }
        }
        .ignoresSafeArea()
    }

    private struct Glow {
        var color: Color
        var center: UnitPoint
        var start: CGFloat = 8
        var end: CGFloat
    }

    /// The wallpaper's own body: a gradient with two or three lights in it, drawn
    /// rather than shipped as a photograph so it is sharp at every size and both
    /// appearance settings, and picked by the person in Settings > Wallpaper.
    private var stops: [Gradient.Stop] {
        switch kind {
        case .classic: return []
        case .dusk:
            return [
                .init(color: Color(red: 0.04, green: 0.05, blue: 0.11), location: 0),
                .init(color: Color(red: 0.09, green: 0.09, blue: 0.24), location: 0.38),
                .init(color: Color(red: 0.20, green: 0.12, blue: 0.33), location: 0.70),
                .init(color: Color(red: 0.07, green: 0.06, blue: 0.13), location: 1),
            ]
        case .aurora:
            return [
                .init(color: Color(red: 0.02, green: 0.09, blue: 0.13), location: 0),
                .init(color: Color(red: 0.03, green: 0.22, blue: 0.26), location: 0.36),
                .init(color: Color(red: 0.10, green: 0.36, blue: 0.34), location: 0.66),
                .init(color: Color(red: 0.02, green: 0.06, blue: 0.12), location: 1),
            ]
        case .ember:
            return [
                .init(color: Color(red: 0.10, green: 0.03, blue: 0.05), location: 0),
                .init(color: Color(red: 0.28, green: 0.07, blue: 0.09), location: 0.40),
                .init(color: Color(red: 0.52, green: 0.19, blue: 0.09), location: 0.72),
                .init(color: Color(red: 0.10, green: 0.04, blue: 0.05), location: 1),
            ]
        case .midnight:
            return [
                .init(color: Color(red: 0.02, green: 0.03, blue: 0.06), location: 0),
                .init(color: Color(red: 0.05, green: 0.07, blue: 0.14), location: 0.45),
                .init(color: Color(red: 0.09, green: 0.12, blue: 0.21), location: 0.75),
                .init(color: Color(red: 0.01, green: 0.02, blue: 0.04), location: 1),
            ]
        }
    }

    private var glows: [Glow] {
        let accent = theme.accentColor.opacity(scheme == .dark ? 0.5 : 0.42)
        switch kind {
        case .classic: return []
        case .dusk:
            return [
                Glow(color: accent, center: UnitPoint(x: 0.16, y: 0.82), end: 430),
                Glow(color: Color(white: 1).opacity(0.18), center: UnitPoint(x: 0.88, y: 0.06), start: 4, end: 340),
                Glow(color: Color(red: 0.20, green: 0.55, blue: 0.85).opacity(0.28), center: UnitPoint(x: 0.70, y: 0.34), start: 10, end: 380),
            ]
        case .aurora:
            return [
                Glow(color: Color(red: 0.30, green: 0.95, blue: 0.70).opacity(0.30), center: UnitPoint(x: 0.74, y: 0.24), end: 460),
                Glow(color: Color(red: 0.30, green: 0.55, blue: 0.98).opacity(0.28), center: UnitPoint(x: 0.18, y: 0.52), end: 420),
                Glow(color: accent, center: UnitPoint(x: 0.5, y: 0.95), start: 10, end: 380),
            ]
        case .ember:
            return [
                Glow(color: Color(red: 1.0, green: 0.55, blue: 0.20).opacity(0.32), center: UnitPoint(x: 0.24, y: 0.72), end: 460),
                Glow(color: Color(red: 1.0, green: 0.30, blue: 0.35).opacity(0.22), center: UnitPoint(x: 0.82, y: 0.18), end: 380),
                Glow(color: accent, center: UnitPoint(x: 0.6, y: 0.98), start: 10, end: 320),
            ]
        case .midnight:
            return [
                Glow(color: Color(white: 0.85).opacity(0.10), center: UnitPoint(x: 0.5, y: 0.10), end: 420),
                Glow(color: accent, center: UnitPoint(x: 0.12, y: 0.90), start: 8, end: 360),
            ]
        }
    }
}

// MARK: - status bar

/// The status bar of a home screen: the time, the signal and the battery.
///
/// The SwiftUI replica draws its own clock and indicators when the system bar is hidden.
struct SpringboardStatusBar: View {
    let topInset: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 7) {
                Text(Self.time(context.date))
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                Spacer(minLength: 0)
                Image(systemName: "cellularbars")
                    .font(.system(size: 15, weight: .semibold))
                Image(systemName: "wifi")
                    .font(.system(size: 16, weight: .semibold))
                SpringboardBattery()
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .padding(.horizontal, 28)
        .padding(.top, Springboard.Metrics.statusTop)
        .frame(height: Springboard.Metrics.statusBarHeight, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: max(topInset, Springboard.Metrics.statusBarHeight), alignment: .top)
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

/// The replica uses a standard battery symbol at the device's reported level.
struct SpringboardBattery: View {
    @State private var level: Float = SpringboardBattery.read()
    @State private var charging = SpringboardBattery.readCharging()

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(fill)
            .frame(width: 28, height: 14)
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
    }

    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        let percent = Int((level * 4).rounded()) * 25
        return "battery.\(percent)percent"
    }

    private var fill: Color {
        if charging { return .green }
        return level <= 0.2 ? .yellow : .white
    }

    /// The level, asked of the device: monitoring has to be on before there is
    /// one, and a machine that reports nothing (-1) draws as full, not empty.
    static func read() -> Float {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? 1 : max(0.04, level)
    }

    static func readCharging() -> Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    private func read() {
        level = Self.read()
        charging = Self.readCharging()
    }
}

// MARK: - pages

/// The icons, paged by a horizontal swipe.
///
/// A pager of its own rather than `TabView(.page)`: the tab UI is a `TabView`
/// already, and a second one inside it gives the home screen's touches to the
/// system's paging machinery, which then competes with the icons for long presses
/// and drags. This snaps on a predicted flick the way iOS does, and leaves the
/// icons to their own gestures.
struct SpringboardPager: View {
    let entries: [SpringboardEntry]
    @Binding var page: Int
    @Binding var pageCount: Int
    @GestureState private var drag: CGFloat = 0

    private static let snap = Animation.interactiveSpring(response: 0.36, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Rows that fit, rounded down: a phone in portrait gets iOS's six, an
            // iPad its five, and a phone on its side as many as there is room for
            // rather than a grid that runs off the bottom.
            let rows = max(2, Int((geo.size.height / Springboard.Metrics.rowHeight).rounded(.down)))
            let pages = Self.chunks(entries, size: Springboard.Metrics.columns * rows)
            HStack(spacing: 0) {
                ForEach(pages.indices, id: \.self) { index in
                    SpringboardPage(entries: pages[index], rows: rows)
                        .frame(width: width, height: geo.size.height)
                }
            }
            .frame(width: width * CGFloat(max(pages.count, 1)), height: geo.size.height, alignment: .leading)
            .offset(x: -CGFloat(page) * width + drag)
            .frame(width: width, height: geo.size.height, alignment: .leading)
            .clipped()
            .animation(Self.snap, value: page)
            .onAppear { settle(pages.count) }
            .onChange(of: pages.count) { settle($0) }
        }
        .gesture(
            DragGesture(minimumDistance: 18)
                .updating($drag) { value, state, _ in state = value.translation.width }
                .onEnded { value in
                    guard pageCount > 1 else { return }
                    // A flick counts as a page even when it is short; a slow drag
                    // has to have gone most of a page, as on a phone that pages.
                    let predicted = value.predictedEndTranslation.width
                    let step: Int
                    if abs(predicted) > 220 { step = predicted < 0 ? 1 : -1 }
                    else if abs(value.translation.width) > 90 { step = value.translation.width < 0 ? 1 : -1 }
                    else { step = 0 }
                    withAnimation(Self.snap) {
                        page = min(max(page + step, 0), pageCount - 1)
                    }
                }
        )
    }

    /// The page that no longer exists, after the grid was re-measured or the
    /// library shrank: back to the first, never out of range.
    private func settle(_ count: Int) {
        pageCount = max(count, 1)
        if page >= pageCount { page = pageCount - 1 }
    }

    static func chunks<Entry>(_ entries: [Entry], size: Int) -> [[Entry]] {
        guard size > 0, entries.count > size else { return [entries] }
        return stride(from: 0, to: entries.count, by: size).map {
            Array(entries[$0 ..< min($0 + size, entries.count)])
        }
    }
}

/// One page of the grid: four columns and six rows, as iOS lays them out. Rows
/// share the page's height evenly, so a page half full keeps its icons at the top
/// rather than spreading them down the page.
private struct SpringboardPage: View {
    let entries: [SpringboardEntry]
    let rows: Int

    private var columns: Int { Springboard.Metrics.columns }

    var body: some View {
        GeometryReader { geo in
            let icon = Springboard.Metrics.icon
            let margin = Springboard.Metrics.margin
            // iOS puts the icons at the margins' own edges with equal gaps between
            // them -- 30 and 28.7 points on a 402 point phone, so a 92.5 point
            // pitch -- rather than in equal shares of the width, which would pull
            // the first icon in to 40 points and drift every column after it.
            let pitch = columns > 1 ? (geo.size.width - 2 * margin - icon) / CGFloat(columns - 1) : 0
            // A name is centred under its icon and may reach into the gap beside
            // it, which is why the label is wider than the icon it belongs to.
            let label = max(icon, pitch - 6)
            VStack(spacing: 0) {
                ForEach(Array(0 ..< rows), id: \.self) { row in
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(0 ..< columns), id: \.self) { column in
                            let index = row * columns + column
                            if index < entries.count {
                                SpringboardIconButton(entry: entries[index])
                                    .frame(width: label)
                                    .offset(x: CGFloat(column) * pitch - (label - icon) / 2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: Springboard.Metrics.rowHeight, alignment: .top)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, margin)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
    }
}

/// The page dots, under the grid and above the dock. One page has no dots, as on
/// a phone whose first page is its only page.
struct SpringboardDots: View {
    let count: Int
    let page: Int

    var body: some View {
        if count > 1 {
            HStack(spacing: 8) {
                ForEach(Array(0 ..< count), id: \.self) { index in
                    Circle()
                        .fill(.white.opacity(index == page ? 0.95 : 0.35))
                        .frame(width: 7, height: 7)
                }
            }
            .frame(height: Springboard.Metrics.dotsHeight)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - icons

/// One icon with its name under it, pressed the way a home screen presses one.
struct SpringboardIconButton: View {
    let entry: SpringboardEntry
    var size: CGFloat = Springboard.Metrics.icon
    var showsLabel = true
    @Environment(\.displayScale) private var scale
    @State private var systemArtwork: UIImage?

    /// Where the icon is on the screen, so its launch can grow out of it.
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { entry.open(from: frame) } label: {
            VStack(spacing: Springboard.Metrics.labelGap) {
                Group {
                    if let systemArtwork {
                        Image(uiImage: systemArtwork)
                            .resizable()
                            .frame(width: size, height: size)
                            .clipShape(RoundedRectangle(cornerRadius: size * Springboard.Metrics.cornerRatio, style: .continuous))
                    } else {
                        SpringboardIconArt(entry: entry, size: size)
                    }
                }
                .background(iconFrame)
                .shadow(color: .black.opacity(0.32), radius: 7, x: 0, y: 4)
                if showsLabel {
                    Text(entry.title)
                        .font(.system(size: Springboard.Metrics.label, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SpringboardPressStyle())
        .springboardMenu(entry)
        .accessibilityLabel(entry.title)
        .task(id: entry.id) {
            systemArtwork = entry.app?.artworkBundleID.flatMap {
                HuskNativeHomeController.systemArtwork(bundleIdentifier: $0, pointSize: size, scale: scale)
            }
        }
    }

    private var iconFrame: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { frame = geo.frame(in: .global) }
                .onChange(of: geo.frame(in: .global)) { frame = $0 }
        }
    }
}

/// What an icon draws: the item's own artwork, or the built-in screen's mark.
struct SpringboardIconArt: View {
    let entry: SpringboardEntry
    let size: CGFloat

    var body: some View {
        switch entry.kind {
        case .item(let item):
            ItemIcon(item: item, size: size)
        case .app(let app):
            SpringboardAppIcon(app: app, size: size)
        }
    }
}

/// The icon of a screen Husk itself provides, drawn to look like an app icon: a
/// rounded square of its own colour with its mark on it.
struct SpringboardAppIcon: View {
    let app: SpringboardApp
    let size: CGFloat

    private var corner: CGFloat { size * Springboard.Metrics.cornerRatio }

    var body: some View {
        ZStack {
            if app == .android {
                // Android has its mark already, rounded square and all.
                AndroidMark(size: size)
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous).fill(tint)
                if app == .husk { husk } else if app == .play { playMark } else { mark }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
        )
    }

    /// Husk itself: the app's own icon, so the home screen and the phone's home
    /// screen show the same app.
    @ViewBuilder private var husk: some View {
        if let art = HuskAppIcon.current.preview() {
            Image(uiImage: art)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "house.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    /// Four separated facets give Husk's store its own play mark.
    private var playMark: some View {
        Canvas { context, canvas in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: canvas.width * x, y: canvas.height * y)
            }
            let center = point(0.51, 0.5)
            let upper = point(0.69, 0.29)
            let lower = point(0.69, 0.71)
            func facet(_ points: [CGPoint], _ color: Color) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            context.clip(to: PlayMark().path(in: CGRect(origin: .zero, size: canvas)))
            facet([point(0, 0), point(0, 1), center], Color(red: 0.19, green: 0.47, blue: 0.92))
            facet([point(0, 0), point(1, 0), upper, center], Color(red: 0.08, green: 0.67, blue: 0.35))
            facet([upper, point(1, 0), point(1, 1), lower, center], Color(red: 1, green: 0.73, blue: 0.08))
            facet([point(0, 1), point(1, 1), lower, center], Color(red: 0.92, green: 0.27, blue: 0.28))
            var seams = Path()
            for edge in [point(0, 0), point(0, 1), upper, lower] {
                seams.move(to: center)
                seams.addLine(to: edge)
            }
            context.stroke(seams, with: .color(Color(red: 0.96, green: 0.96, blue: 1)), lineWidth: size * 0.02)
        }
        .frame(width: size * 0.55, height: size * 0.62)
    }

    private var tint: AnyShapeStyle {
        switch app {
        case .husk:
            return AnyShapeStyle(AppTheme.husk)
        case .settings:
            return AnyShapeStyle(LinearGradient(colors: [Color(white: 0.91), Color(white: 0.57)],
                                                startPoint: .top, endPoint: .bottom))
        case .play:
            return AnyShapeStyle(LinearGradient(colors: [.white, Color(red: 0.91, green: 0.91, blue: 0.98)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        case .files, .downloads:
            return AnyShapeStyle(Color.white)
        case .profile:
            return AnyShapeStyle(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.88)],
                                                startPoint: .top, endPoint: .bottom))
        default:
            return AnyShapeStyle(Color(white: 0.95))
        }
    }

    @ViewBuilder private var mark: some View {
        switch app {
        case .settings:
            Image(systemName: "gearshape.fill")
                .font(.system(size: size * 0.66))
                .foregroundStyle(LinearGradient(colors: [Color(white: 0.38), Color(white: 0.19)],
                                                startPoint: .top, endPoint: .bottom))
                .shadow(color: .white.opacity(0.55), radius: 0.6, y: 1)
        case .files:
            Image(systemName: "folder.fill")
                .font(.system(size: size * 0.52))
                .foregroundStyle(Color(red: 0.16, green: 0.55, blue: 0.98))
        case .downloads:
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: size * 0.56))
                .foregroundStyle(Color(red: 0.16, green: 0.55, blue: 0.98))
        case .profile:
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: size * 0.62))
                .foregroundStyle(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.72)],
                                                startPoint: .top, endPoint: .bottom))
        default:
            Image(systemName: "app.fill")
                .font(.system(size: size * 0.5))
                .foregroundStyle(.secondary)
        }
    }

    /// A rounded silhouette for Husk's play prism.
    private struct PlayMark: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
            }
            path.move(to: point(0.06, 0.16))
            path.addQuadCurve(to: point(0.21, 0.08), control: point(0.06, 0.01))
            path.addLine(to: point(0.88, 0.42))
            path.addQuadCurve(to: point(0.88, 0.58), control: point(1, 0.5))
            path.addLine(to: point(0.21, 0.92))
            path.addQuadCurve(to: point(0.06, 0.84), control: point(0.06, 0.99))
            path.closeSubpath()
            return path
        }
    }
}

/// The dock: four icons on a frosted bar over the wallpaper.
struct SpringboardDock: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(SpringboardApp.dock) { app in
                SpringboardIconButton(entry: .app(app), size: Springboard.Metrics.dockIcon, showsLabel: false)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Springboard.Metrics.dockHeight)
        .background(
            RoundedRectangle(cornerRadius: Springboard.Metrics.dockRadius, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Springboard.Metrics.dockRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        // 17 points a side: the dock's bar measures 367 points across on a 402
        // point phone, which is what puts its icons where the phone's are.
        .padding(.horizontal, 17)
    }
}

/// A press dims an icon and shrinks it a little, as a home screen does.
private struct SpringboardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A long press on an icon keeps the menu the library's tiles have -- play,
/// details, settings, remove -- and opens its page in the home screen's stack.
private struct SpringboardMenu: ViewModifier {
    let entry: SpringboardEntry

    func body(content: Content) -> some View {
        if let item = entry.item {
            content.libraryItemMenu(item) { SpringboardState.push($0) }
        } else {
            content
        }
    }
}

private extension View {
    func springboardMenu(_ entry: SpringboardEntry) -> some View {
        modifier(SpringboardMenu(entry: entry))
    }
}

// MARK: - screens the home screen opens

/// A screen the home screen opens, drawn full screen over the tabs: no tab bar,
/// no navigation chrome of Husk's own, the way an app covers a home screen.
struct SpringboardSurface<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Console.page.ignoresSafeArea())
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { HuskLog.log("home", "surface on screen at \(geo.frame(in: .global))") }
                        .onDisappear { HuskLog.log("home", "surface left the screen") }
                }
            )
    }
}

/// A game's or app's page, in a stack of its own: the page the Home tab would
/// push, without the tabs underneath it. Popping its last page goes home, which
/// the root notices and answers by putting the home screen back.
struct SpringboardLibrarySurface: View {
    @ObservedObject private var router = Router.shared

    var body: some View {
        NavigationStack(path: $router.springboardPath) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .libraryDestinations()
        }
    }
}

// MARK: - the way home

/// The home indicator's swipe: drag up from the bottom edge of the screen, inside
/// an app, to go back to the home screen.
///
/// The strip is the bottom 30 points of the screen, which is under the safe area
/// and below the chrome the guest and the games draw, so it takes no touch from
/// anything they show. It is only mounted while there is something to go home from.
struct HomeIndicatorSwipe: View {
    let action: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .frame(height: 34)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 10).onEnded { value in
                        // Up and roughly straight: a sideways swipe at the bottom
                        // of a screen is a game's, not the system's.
                        if value.translation.height < -28, abs(value.translation.width) < 90 {
                            action()
                        }
                    }
                )
            // The indicator itself, as iOS draws it over an app: a short white
            // bar, 8 points above the bottom edge.
            Capsule()
                .fill(.white.opacity(0.9))
                .frame(width: 134, height: 5)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
        .accessibilityHidden(true)
    }
}

/// A pull down from the top edge over a guest drawn without its chrome: it brings
/// back the pill that holds the keyboard, the console and the way out.
///
/// The strip is the top 34 points, which is Android's own status bar; a downward
/// drag there is not a gesture its apps use, and the system's own status bar is
/// hidden app-wide, so nothing else wants it.
struct GuestChromeSummon: View {
    let reveal: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 34)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12).onEnded { value in
                        if value.translation.height > 24, abs(value.translation.width) < 90 {
                            reveal()
                        }
                    }
                )
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
    }
}

// MARK: - the screen's edges

/// The insets a view drawn edge to edge has to apply itself.
///
/// A home screen is laid out from the screen's edges -- wallpaper under the status
/// bar, dock above the home indicator -- so it cannot simply honour the safe area:
/// it needs the numbers. SwiftUI reports them through a geometry proxy, but a
/// proxy inside an inset view reports zero, so they are asked of the window the
/// view is in, which is where the safe area comes from in the first place.
/// The screen's own size, for turning a frame on it into a unit point: a view
/// anchored on an icon needs its anchor as a fraction of the screen.
enum ScreenBounds {
    static var current: CGSize {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.size }
            .first ?? CGSize(width: 402, height: 874)
    }
}

enum ScreenInsets {
    static var current: EdgeInsets {
        let insets = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets }
            .first ?? .zero
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
}

// MARK: - a screen opened from a home-screen icon

/// What a home-screen icon opens, as one view: the Play client, Settings, or a
/// game's page in a stack of its own.
///
/// Drawn in a controller of its own, put into the window by `SpringboardScreens`.
/// The home screen hosts Apple's `SpringBoardHome` in a UIKit view, and a hosted
/// view sits above SwiftUI drawing whatever the sibling order says, so a screen
/// the person asked for has to be its own view in the window, raised to the front.
struct SpringboardRoute: View {
    let surface: SpringboardState.Surface
    @ObservedObject private var router = Router.shared
    @ObservedObject private var incoming = IncomingFiles.shared
    @ObservedObject private var apps = TranslationLayerStore.shared
    @ObservedObject private var jit = JITCoordinator.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch surface {
            case .play:
                SpringboardSurface { StoreView() }
            case .settings:
                SpringboardSurface { SettingsTab() }
            case .library:
                SpringboardLibrarySurface()
            case .game(let id):
                SpringboardGameLaunch(app: apps.apps.first { $0.id == id })
            case .husk:
                EmptyView()
            }
            HomeExitButton()
        }
        // A sheet belongs to the screen that asks for it: presented from the app
        // root it would land behind this full-screen controller.
        // The root stands down for these same flags while this screen exists, so
        // only one of them presents and it presents from here.
        .sheet(isPresented: $router.showFiles) { FilesTab() }
        .sheet(isPresented: $router.showDownloads) { DownloadsTab() }
        .sheet(isPresented: $router.showProfile) { ProfileView() }
        .sheet(isPresented: $router.showImport) { ImportView() }
        // Turning JIT on is the one thing that cannot wait for the home screen: with
        // the root's copy stood down, the walkthrough presents from this screen.
        .sheet(isPresented: $jit.showSetup) { JITSetupFlow() }
        // Where a picked or shared APK goes. A sheet asked for by the root would be
        // asked for by a view this screen covers, so this screen asks instead.
        .sheet(isPresented: Binding(get: { !incoming.waiting.isEmpty },
                                    set: { if !$0 { incoming.discard() } })) {
            IncomingChooser()
                .huskDetents([.medium, .large], dragIndicator: true)     // three choices when it is an update of a game here
        }
    }
}

/// The way back to the home screen, where an iOS app puts its own: a back
/// chevron at the top left, at the size and weight the system draws one.
///
/// A real phone can also go home with the bottom-edge gesture, which this screen
/// answers too; the chevron is for the eye that looks for one.
private struct HomeExitButton: View {
    var body: some View {
        Button {
            HuskLog.log("home", "back to the home screen")
            SpringboardState.returnHome()
        } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44, alignment: .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Home")
        .padding(.leading, 16)
    }
}

/// Holds the screen a home-screen icon opened, as a child of the window's root
/// controller and the last subview of its view.
///
/// Not a presentation. UIKit presentation is a state machine with a presenter to
/// keep alive and a dismissal that can leave the home screen off the window;
/// subview order is deterministic, and being the last subview of the root is what
/// puts this above Apple's board and above anything SwiftUI draws.
final class SpringboardRouteHost: UIHostingController<SpringboardRouteHostView> {
    /// Where the tapped icon is, in window coordinates: what the screen grows out of.
    var origin: CGRect?

    init() {
        super.init(rootView: SpringboardRouteHostView(state: RouteHostState()))
        view.backgroundColor = UIColor.systemBackground
        view.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SpringboardRouteHost is created in code") }

    /// SwiftUI redraws the root around the same tap that opened this screen, and a
    /// redraw can reorder the window's subviews; being last is what keeps this
    /// visible, so it is re-asserted whenever this lays out.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !view.isHidden, let parent = view.superview, parent.subviews.last !== view else { return }
        parent.bringSubviewToFront(view)
    }

    private var state: RouteHostState { rootView.state }

    var surface: SpringboardState.Surface? { state.surface }

    func show(_ surface: SpringboardState.Surface, origin: CGRect?, in container: UIView) {
        self.origin = origin
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        state.surface = surface
        view.isHidden = false
        container.bringSubviewToFront(view)
        view.layoutIfNeeded()
        grow(from: origin)
        log(container, event: "open \(surface.id)")
    }

    func hide(in container: UIView?) {
        guard !view.isHidden else { return }
        let finish = {
            self.state.surface = nil
            self.view.isHidden = true
            self.view.transform = .identity
            self.view.alpha = 1
            if let parent = self.view.superview { self.log(parent, event: "closed") }
        }
        UIView.animate(withDuration: 0.24, delay: 0, options: .curveEaseIn) {
            self.shrinkToOrigin()
            self.view.alpha = 0
        } completion: { _ in finish() }
    }

    /// A line per change naming every fact that decides whether this is on top.
    func log(_ container: UIView, event: String) {
        HuskLog.log("home", "route host \(event): window=\(view.window != nil) frame=\(view.frame) "
            + "hidden=\(view.isHidden) subviews=\(container.subviews.count) "
            + "front=\(container.subviews.last === view)")
    }

    private func grow(from origin: CGRect?) {
        guard view.bounds.width > 0 else { return }
        let start = transform(into: origin)
        view.transform = start
        view.alpha = 0.4
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.9,
                       initialSpringVelocity: 0, options: .curveEaseOut) {
            self.view.transform = .identity
            self.view.alpha = 1
        }
    }

    private func shrinkToOrigin() {
        view.transform = transform(into: origin)
    }

    /// How small the screen starts: the icon's side against the screen's width,
    /// placed where the icon is.
    private func transform(into origin: CGRect?) -> CGAffineTransform {
        let bounds = view.bounds
        guard let origin, bounds.width > 0, origin.width > 0 else {
            return CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
        let scale = max(0.05, origin.width / bounds.width)
        return CGAffineTransform(translationX: origin.midX - bounds.midX, y: origin.midY - bounds.midY)
            .scaledBy(x: scale, y: scale)
    }
}

/// What the host is showing: nothing while the home screen is in front.
final class RouteHostState: ObservableObject {
    @Published var surface: SpringboardState.Surface?
}

struct SpringboardRouteHostView: View {
    @ObservedObject var state: RouteHostState

    var body: some View {
        if let surface = state.surface {
            SpringboardRoute(surface: surface)
        } else {
            Color.clear
        }
    }
}

// MARK: - a game, straight from its icon

/// An app opened from its icon: the app's own screen, with nothing between it and
/// the home screen.
///
/// The game is a full-screen cover rather than the host's own content, because the
/// game screens are written against a presentation: their Close button dismisses
/// one. When it closes, the person is back on the home screen, not on a page about
/// the app -- that page is Settings > Apps, for the work the tap is not for.
private struct SpringboardGameLaunch: View {
    let app: TLApp?
    @State private var started = false
    @State private var playing = false
    @State private var preparing: String?
    @State private var failure: String?
    @State private var confirmQuit = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let preparing {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text(preparing).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                }
            }
        }
        .onAppear(perform: begin)
        .fullScreenCover(isPresented: $playing, onDismiss: {
            HuskLog.log("home", "\(app?.label ?? "game") closed; back to the home screen")
            SpringboardState.shared.surface = nil
        }) {
            if let app { TLAttemptView(app: app) } else { Color.clear }
        }
        .alert("Husk could not prepare \(app?.label ?? "this app")", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { SpringboardState.shared.surface = nil }
        } message: {
            Text(failure ?? "")
        }
        .confirmationDialog("Close Husk?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Close Husk", role: .destructive) {
                guard let app else { return }
                Router.shared.switchTo(app.id)
                CrashReport.gameEnded()
                HuskLog.flushNow()
                exit(0)
            }
        } message: {
            Text("\(blockedName) is still loaded and only one game can run per session. Husk closes; open it again and \(app?.label ?? "the app") starts by itself.")
        }
    }

    @State private var blockedName = "Another game"

    /// The launch a page would run, with the page left out: the app's own session
    /// conflict, JIT-less preparation, Geode and the window preference all come from
    /// the one shared sequence.
    private func begin() {
        guard !started else { return }
        started = true
        guard let app else {
            HuskLog.log("home", "game is gone; back to the home screen")
            SpringboardState.shared.surface = nil
            return
        }
        let blocked = TLAppStartup.blockedBy(app)
        HuskLog.log("home", "launching \(app.label) from its icon"
            + (blocked.map { "; \($0) still holds this session" } ?? ""))
        if let blocked {
            blockedName = blocked
            confirmQuit = true
            return
        }
        TLAppStartup.play(app,
                          progress: { preparing = $0 },
                          fail: { preparing = nil; failure = $0 },
                          started: {
                              preparing = nil
                              TLAppStartup.present(app) { playing = true }
                              // In a window, the app is over Husk rather than instead
                              // of it: the home screen is what it sits on.
                              if !playing, AppWindows.shared.app?.id == app.id {
                                  SpringboardState.shared.surface = nil
                              }
                          })
    }
}

// MARK: - showing it

/// The one screen the home screen has open, kept as a subview of the window so
/// nothing in the app can draw over it.
@MainActor
enum SpringboardScreens {
    private static weak var host: SpringboardRouteHost?

    static func open(_ surface: SpringboardState.Surface, origin: CGRect?) {
        guard surface != .husk else { return }
        guard let window = keyWindow, let root = window.rootViewController else {
            HuskLog.log("home", "no window to host \(surface.id)")
            return
        }
        let host = existing(root: root) ?? make(root: root)
        guard let host else { return }
        self.host = host
        host.show(surface, origin: origin, in: root.view)
    }

    static func close() {
        host?.hide(in: host?.view.superview)
        host = nil
    }

    /// A system alert, in the phone's own style: one title, one message, one way out.
    /// Presented from wherever is in front, like every other popup.
    static func alert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        HuskTop.present(alert)
    }

    private static var keyWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first
    }

    private static func existing(root: UIViewController) -> SpringboardRouteHost? {
        if let host, host.parent === root { return host }
        return root.children.compactMap { $0 as? SpringboardRouteHost }.first
    }

    /// A child's view belongs inside its parent's view. The host is a child of the
    /// root controller because sheets need a real controller to present from, and
    /// its view goes into the root's view — last, which is what puts the route
    /// above the board the root view hosts.
    private static func make(root: UIViewController) -> SpringboardRouteHost? {
        let host = SpringboardRouteHost()
        root.addChild(host)
        host.view.frame = root.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        HuskLog.log("home", "route host added to root view; subviews=\(root.view.subviews.count) "
            + "front=\(root.view.subviews.last === host.view)")
        return host
    }
}
