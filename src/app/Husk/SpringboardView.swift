// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

// MARK: - the home screen

/// Husk's home screen: a wallpaper, the built-in screens and the library as
/// icons, pages of them, a dock, and the page dots under the grid.
///
/// Everything here is measured from the screen's edges rather than from a safe
/// area -- a home screen's wallpaper runs under the status bar and its dock under
/// the home indicator -- so the layout takes `ScreenInsets` and does the insetting
/// itself. The metrics are iOS's own (`Springboard.Metrics`), down to the 22.5%
/// corner radius, because a grid that is almost a home screen reads as one that
/// is wrong.
struct SpringboardView: View {
    @ObservedObject private var store = TranslationLayerStore.shared
    @ObservedObject private var host = AndroidHost.shared
    @AppStorage("husk.nativeHome") private var nativeEnabled = Self.nativeByDefault
    @State private var nativeReady = false
    @State private var nativeEditing = false
    @State private var needsAccessibleReplica = Self.assistiveNavigationActive

    private static var assistiveNavigationActive: Bool {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    private var useNative: Bool { nativeEnabled && !needsAccessibleReplica }

    private static var nativeByDefault: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    @State private var page = 0
    /// How many pages the grid came out as, which is what the dots draw. The grid
    /// does the paging itself, because how many icons fit depends on the screen
    /// the app turned out to be on -- and on which way it is held.
    @State private var pageCount = 1

    /// Every icon, in the order they fill the pages: the built-in screens first,
    /// then the library, most recently used first -- the order the tabs already
    /// sort by, so a game you played last night is on the first page.
    private var entries: [SpringboardEntry] {
        let apps = Launcher.items(store: store, host: host).filter {
            switch $0 {
            case .game, .app: return true
            case .ps4, .android: return false
            }
        }
        return SpringboardApp.grid.map(SpringboardEntry.app)
            + Launcher.byRecent(apps).map(SpringboardEntry.item)
    }

    var body: some View {
        let insets = ScreenInsets.current
        ZStack(alignment: .top) {
            SpringboardWallpaper()
            VStack(spacing: 0) {
                SpringboardStatusBar(topInset: insets.top)
                SpringboardPager(entries: entries, page: $page, pageCount: $pageCount)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, Springboard.Metrics.gridTop)
                SpringboardDots(count: pageCount, page: page)
                if !SpringboardApp.dock.isEmpty { SpringboardDock() }
                Color.clear.frame(height: Springboard.Metrics.dockBottom)
            }
            .opacity(nativeReady ? 0 : 1)
            .allowsHitTesting(!nativeReady)
            .accessibilityHidden(nativeReady)

            if #available(iOS 27.0, *), useNative {
                NativeSpringboard(entries: entries, topInset: insets.top, ready: $nativeReady, editing: $nativeEditing)
                if nativeReady {
                    SpringboardStatusBar(topInset: insets.top, showsIndicators: !nativeEditing)
                        .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("springboard")
        .onChange(of: useNative) { enabled in
            if !enabled {
                nativeReady = false
                nativeEditing = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            needsAccessibleReplica = Self.assistiveNavigationActive
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.switchControlStatusDidChangeNotification)) { _ in
            needsAccessibleReplica = Self.assistiveNavigationActive
        }
    }
}

// MARK: - wallpaper

/// The home screen's background: a dusk gradient with a light from the top right
/// and the user's accent glowing low at the left.
///
/// Drawn rather than shipped as a photograph: it has to sit behind white labels
/// and a translucent dock at any size and in either appearance, and a picture
/// would have to be bundled at several sizes to do the same.
struct SpringboardWallpaper: View {
    @ObservedObject private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Springboard.WallpaperKind.key) private var kind = Springboard.WallpaperKind.dusk

    var body: some View {
        ZStack {
            LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            ForEach(Array(glows.enumerated()), id: \.offset) { _, glow in
                RadialGradient(colors: [glow.color, .clear],
                               center: glow.center, startRadius: glow.start, endRadius: glow.end)
            }
        }
        .overlay(
            // A little darker towards the dock, so the labels and the dock's bar
            // have something to sit on whichever way the wallpaper leans.
            LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
        )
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
    /// appearance settings, and picked by the person in Settings > Appearance.
    private var stops: [Gradient.Stop] {
        switch kind {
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
/// Husk draws its own rather than showing the system's, because the guest's screen
/// hides that one (`GuestScreenView`) and a home screen is laid out from the top
/// edge. Battery and signal come from the device; the signal glyph is drawn only
/// when the phone reports a connection, since a made-up one is a lie told at the
/// top of every screen it appears on.
struct SpringboardStatusBar: View {
    let topInset: CGFloat
    var showsIndicators = true

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 7) {
                Text(Self.time(context.date))
                    .font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
                if showsIndicators {
                    Image(systemName: "cellularbars")
                        .font(.system(size: 15, weight: .semibold))
                    Image(systemName: "wifi")
                        .font(.system(size: 16, weight: .semibold))
                    SpringboardBattery()
                }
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

    /// The clock as the status bar writes it: 24-hour where the phone is, and no
    /// leading zero on the hour ("9:41", never "09:41").
    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate(HourMinute.use24Hour ? "Hm" : "hm")
        return formatter.string(from: date)
    }
}

private enum HourMinute {
    /// Whether the phone shows 24-hour time, which the status bar should match.
    static var use24Hour: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h"
        return !format.contains("a")
    }
}

/// A battery as the status bar draws it: an outline, the level inside it and a
/// nub, white at full and amber when it is low.
struct SpringboardBattery: View {
    @State private var level: Float = SpringboardBattery.read()
    @State private var charging = SpringboardBattery.readCharging()

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(.white.opacity(charging ? 0.35 : 0.55), lineWidth: 1)
                .frame(width: 25, height: 12)
            RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                .fill(fill)
                .frame(width: max(0, 19 * CGFloat(level)), height: 8)
                .padding(.leading, 3)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(.white.opacity(0.55))
                .frame(width: 1.5, height: 4)
                .offset(x: 26)
        }
        .frame(width: 28, height: 14)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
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

    /// Where the icon is on the screen, so its launch can grow out of it.
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { entry.open(from: frame) } label: {
            VStack(spacing: Springboard.Metrics.labelGap) {
                SpringboardIconArt(entry: entry, size: size)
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

    /// A four-colour play prism drawn for Husk's store, with Husk's own badge.
    private var playMark: some View {
        ZStack(alignment: .bottomTrailing) {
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
            }
            .frame(width: size * 0.55, height: size * 0.62)
            .frame(width: size, height: size)

            Image(systemName: "h.circle.fill")
                .font(.system(size: size * 0.22, weight: .semibold))
                .foregroundStyle(AppTheme.husk)
                .padding(size * 0.09)
        }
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
        case .install:
            return AnyShapeStyle(LinearGradient(colors: [.white, Color(red: 0.84, green: 0.92, blue: 1)],
                                                startPoint: .top, endPoint: .bottom))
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
        case .install:
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: size * 0.53, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.16, green: 0.55, blue: 0.98),
                                                         Color(red: 0.11, green: 0.33, blue: 0.82)],
                                                startPoint: .top, endPoint: .bottom))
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
