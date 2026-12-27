// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

// MARK: - the setting

/// Husk 3.5's home screen, and the setting that turns it on.
///
/// iOS has no third-party home-screen replacement -- none of this is the phone's
/// springboard, and pretending otherwise would be a lie about what iOS allows.
/// It is Husk's own home screen: the first thing the app shows, with its setup
/// tools and installed Android apps one tap away.
///
/// On by default, because it is what 3.5 is. The old tab UI is one switch away in
/// Settings > Appearance.
enum Springboard {
    static let key = "husk.springboard"

    /// How a home screen draws an icon: iOS's own measurements, taken off an
    /// iOS 27 springboard in the simulator rather than remembered -- the icons are
    /// 64 pt at 30 pt margins with a 92.5 pt column pitch and a 101 pt row pitch,
    /// which is not the 60 pt / 24 pt of older releases. A grid that is almost a
    /// home screen reads as one that is wrong, which is the whole point of
    /// measuring: this has to be indistinguishable from the phone's own.
    enum Metrics {
        private static var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

        static var columns: Int { pad ? 6 : 4 }
        static var icon: CGFloat { pad ? 76 : 64 }
        /// iOS rounds a home-screen icon at 22.5% of its side.
        static let cornerRatio: CGFloat = 0.225
        /// The grid's margin on each side.
        static var margin: CGFloat { pad ? 40 : 30 }
        /// Springboard labels are 11 pt, one line, white.
        static let label: CGFloat = 11
        /// The gap between an icon and its name.
        static let labelGap: CGFloat = 4
        /// One row, icon top to the next icon's top. How many rows a page holds
        /// follows from the screen: six on a phone in portrait, five on an iPad.
        static var rowHeight: CGFloat { pad ? 108 : 101 }
        /// The grid's first row, below the status bar's own height.
        static var gridTop: CGFloat { pad ? 40 : 28 }
        /// The dock's bar, the icons in it, and where the bar's bottom sits.
        static var dockHeight: CGFloat { pad ? 96 : 88 }
        static var dockIcon: CGFloat { pad ? 68 : 64 }
        static let dockRadius: CGFloat = 32
        /// The gap under the dock's bar: the home indicator's own room.
        static var dockBottom: CGFloat { pad ? 20 : 25 }
        /// The status bar's text sits 22 pt below the screen's top edge, which
        /// puts the clock's own ink at 26.3 pt -- where iOS draws it, measured
        /// rather than guessed.
        static let statusTop: CGFloat = 22
        static let statusBarHeight: CGFloat = 62
        /// The page dots' band, between the grid and the dock.
        static let dotsHeight: CGFloat = 26
    }

    /// The wallpaper, kept as a choice so it survives a launch like the phone's does.
    enum WallpaperKind: String, CaseIterable, Identifiable {
        case classic, dusk, aurora, ember, midnight

        static let key = "husk.springboard.wallpaper"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .classic: return "Classic"
            case .dusk: return "Dusk"
            case .aurora: return "Aurora"
            case .ember: return "Ember"
            case .midnight: return "Midnight"
            }
        }
    }
}

// MARK: - what the home screen opens

/// A screen Husk itself provides, as one icon: the built-in "apps" of the home
/// screen. The Play client, Settings and the tab UI are these; so are the sheets
/// Husk already shows for files, downloads and the account.
enum SpringboardApp: String, CaseIterable, Identifiable {
    case play, android, husk, settings, files, downloads, profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .play: return "App Store"
        case .android: return "Android"
        case .husk: return "Husk"
        case .settings: return "Settings"
        case .files: return "Files"
        case .downloads: return "Downloads"
        case .profile: return "Profile"
        }
    }

    var artworkBundleID: String? {
        switch self {
        case .settings: return "com.apple.Preferences"
        case .play: return "com.apple.AppStore"
        default: return nil
        }
    }

    static let grid: [SpringboardApp] = [.settings, .play]
    static let dock: [SpringboardApp] = []
}

/// One icon on the home screen: a built-in screen, or something from the library.
struct SpringboardEntry: Identifiable {
    let id: String
    let title: String
    let kind: Kind

    enum Kind {
        case app(SpringboardApp)
        case item(LibraryItem)
    }

    var item: LibraryItem? {
        if case .item(let item) = kind { return item }
        return nil
    }

    var app: SpringboardApp? {
        if case .app(let app) = kind { return app }
        return nil
    }

    static func app(_ app: SpringboardApp) -> SpringboardEntry {
        SpringboardEntry(id: "app:" + app.rawValue, title: app.title, kind: .app(app))
    }

    static func item(_ item: LibraryItem) -> SpringboardEntry {
        SpringboardEntry(id: item.id, title: item.title, kind: .item(item))
    }
}

// MARK: - state

/// Where the home screen is, and what is open over it.
///
/// The screens the home screen opens are not tabs: presenting one has to hide the
/// home screen and put the tab UI away with it, and both of those are decisions
/// only the root view can act on. The root observes this; the icons set it.
@MainActor final class SpringboardState: ObservableObject {
    static let shared = SpringboardState()

    /// What is open over the home screen, if anything. `nil` is the home screen.
    @Published var surface: Surface?

    /// Which of the home screen's own screens is showing. `.husk` is the tab UI
    /// with its tab bar, as Husk looked before 3.5 -- it stays whole, so nothing
    /// that used to be a tap away became unreachable.
    enum Surface: Identifiable, Hashable {
        /// The tab UI: Home, Library, Store, Settings, tab bar and all.
        case husk
        /// The Play client, full screen.
        case play
        /// Settings, full screen.
        case settings
        /// A game's or app's page, pushed from its icon. Its own stack, so a
        /// game opens from the home screen without the tab UI underneath.
        case library
        /// An app from the translation layer, running: its icon on the home screen
        /// opens the app itself, with no page about it in between.
        case game(String)

        var id: String {
            switch self {
            case .husk: return "husk"
            case .play: return "play"
            case .settings: return "settings"
            case .library: return "library"
            case .game(let id): return "game:" + id
            }
        }
    }

    /// Android was asked for from its icon while it was still starting: show the
    /// guest's screen once it is up, rather than dropping back to the tabs.
    @Published var pendingGuest = false

    /// Where the icon that was tapped is, so what it opens can grow out of it.
    ///
    /// On a phone an app opens from its icon's own frame; a screen that slides up
    /// instead reads as a sheet, and one that fades reads as a screen inside the
    /// app. This is the frame, in screen coordinates, that the launch is anchored
    /// to -- and the frame it shrinks back onto when the home indicator is swiped.
    @Published var launchOrigin: LaunchOrigin?

    struct LaunchOrigin: Equatable {
        /// The icon's centre, in screen coordinates.
        var center: CGPoint
        /// The icon's side: how small the screen starts out.
        var side: CGFloat
    }
}

// MARK: - what opens

extension SpringboardEntry {
    /// Open this icon, through the paths the rest of Husk already uses.
    ///
    /// A game goes to its page with `Launcher.play`, which starts it as the page
    /// appears; an Android app is launched straight into the guest when Android
    /// is up, and its page otherwise, which is what says "starting Android" and
    /// offers the launch once it can.
    /// Open from the icon's own frame on the home screen, which the launch grows
    /// out of.
    @MainActor func open(from frame: CGRect) {
        SpringboardState.shared.launchOrigin = SpringboardState.LaunchOrigin(
            center: CGPoint(x: frame.midX, y: frame.midY),
            side: min(frame.width, frame.height)
        )
        open()
    }

    @MainActor func open() {
        switch kind {
        case .app(let app):
            SpringboardState.open(app)
        case .item(let item):
            SpringboardState.open(item)
        }
    }
}

@MainActor
extension SpringboardState {
    static func open(_ app: SpringboardApp) {
        let router = Router.shared
        switch app {
        case .play:
            shared.surface = .play
        case .settings:
            shared.surface = .settings
        case .husk:
            router.tab = .home
            shared.surface = .husk
        case .files:
            router.showFiles = true
        case .downloads:
            router.showDownloads = true
        case .profile:
            router.showProfile = true
        case .android:
            if router.androidStarted, AndroidHost.shared.isReady {
                // Running: straight to its screen, as an app.
                router.openGuest()
            } else {
                // Its own page, which is where the runtime is downloaded, installed
                // and started. An icon cannot boot a guest whose image is not
                // there, and saying so is that page's job.
                push(.androidSystem)
            }
        }
    }

    static func open(_ item: LibraryItem) {
        let router = Router.shared
        switch item {
        case .game(let game):
            // A home-screen tile opens the app, not a page about it. With JIT off
            // there is nothing that can open yet, and saying so the way the phone
            // does beats a tap that does nothing.
            guard Launcher.jitOn || JITLess.enabled else {
                SpringboardScreens.alert(title: "Cannot Open App",
                                         message: "JIT is off, please enable it to open the app.")
                return
            }
            shared.surface = .game(game.id)
        case .ps4:
            Launcher.play(item) { route in push(route) }
        case .app(let package):
            let host = AndroidHost.shared
            if host.isReady, host.busy == nil {
                host.launch(package.name) { router.openGuest() }
            } else if router.androidStarted {
                // Android is up but busy: its page says so, and offers the launch.
                push(.android(package))
            } else {
                // What is missing is Android itself, not the app. `pendingAndroidLaunch`
                // is what ContentView answers once the guest is ready; with the runtime
                // installed that starts now, and without it Android's page is where it
                // gets downloaded.
                //
                // Either way this is the one path where a tap cannot be a launch: the
                // guest has to boot first, and that is minutes, not seconds.
                router.pendingAndroidLaunch = package.name
                if GuestImage.shared.state == .ready {
                    shared.pendingGuest = true
                    router.startAndroid()
                } else {
                    push(.androidEmulator)
                }
            }
        case .android:
            if router.androidStarted, AndroidHost.shared.isReady {
                router.openGuest()
            } else {
                push(.androidSystem)
            }
        }
    }

    /// Back to the home grid from a screen an icon opened.
    ///
    /// The screen goes and so does the page stack under it: leaving the path set
    /// would have the home screen stepped aside for a page nobody can see.
    static func returnHome() {
        shared.surface = nil
        Router.shared.springboardPath = []
    }

    /// A library page, in the home screen's own stack: the same pages the tabs
    /// push, without the tabs behind them.
    ///
    /// `router.springboardPath`, not `router.home`: the tab UI's stack is still
    /// mounted underneath, and two stacks bound to one path both build the route.
    /// The hidden one would take the game page that clears the one-shot autoplay,
    /// and the visible one would sit there doing nothing.
    static func push(_ route: LibraryRoute) {
        shared.surface = .library
        Router.shared.springboardPath = [route]
    }
}
