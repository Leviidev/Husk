// SPDX-License-Identifier: GPL-2.0-or-later
// Folders in the Library, hiding apps and folders, and the hidden apps behind Face ID.
import SwiftUI
import LocalAuthentication

/// A folder in the Library: a name, and the items in it in the order they were put there (LibraryItem.id).
struct LibraryFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var items: [String] = []
    var hidden = false
}

/// The Library's folders, and what is hidden.
///
/// Kept by item id rather than with the items, so it outlives them: a game removed and added again goes back into its folder,
/// and stays hidden. A hidden item is left out of `Launcher.items` -- the Library, Home, search, game links and the account's
/// library alike -- and is only listed behind Face ID (`HiddenAppsSheet`).
@MainActor
final class LibraryOrganizer: ObservableObject {
    static let shared = LibraryOrganizer()
    private static let key = "husk.library.organizer"

    private struct Saved: Codable {
        var folders: [LibraryFolder]
        var hiddenItems: [String]
    }

    @Published private(set) var folders: [LibraryFolder] = []
    @Published private(set) var hiddenItems: Set<String> = []
    /// A folder's name being asked for.
    @Published var naming: Naming?
    /// Folder and hidden-app sheets open: while one is, it asks for names itself (the root's alert is behind it).
    @Published var sheetsOpen = 0

    enum Naming: Identifiable, Equatable {
        /// A new folder, with the item that was long-pressed in it.
        case new(item: String?)
        case rename(UUID)
        var id: String {
            switch self {
            case .new(let item): return "new:" + (item ?? "")
            case .rename(let id): return "rename:" + id.uuidString
            }
        }
    }

    private init() {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        folders = saved.folders
        hiddenItems = Set(saved.hiddenItems)
    }

    private func save() {
        let saved = Saved(folders: folders, hiddenItems: hiddenItems.sorted())
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func folder(_ id: UUID) -> LibraryFolder? { folders.first { $0.id == id } }
    func folder(containing item: String) -> LibraryFolder? { folders.first { $0.items.contains(item) } }

    /// Hidden itself, or in a hidden folder.
    func isHidden(_ item: String) -> Bool {
        hiddenItems.contains(item) || folders.contains { $0.hidden && $0.items.contains(item) }
    }

    func name(for naming: Naming) -> String {
        if case .rename(let id) = naming { return folder(id)?.name ?? "" }
        return ""
    }

    /// Apply what was typed for `naming`.
    func finish(_ naming: Naming, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch naming {
        case .new(let item): createFolder(named: name.isEmpty ? "Folder" : name, with: item)
        case .rename(let id): if !name.isEmpty { rename(id, to: name) }
        }
    }

    func createFolder(named name: String, with item: String?) {
        var folder = LibraryFolder(name: name)
        if let item {
            removeFromFolders(item)
            folder.items = [item]
        }
        folders.append(folder)
        save()
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = name
        save()
    }

    /// The folder goes; what was in it goes back to the Library, hidden only if it was hidden on its own.
    func deleteFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        save()
    }

    /// Into a folder, or out of every folder with nil.
    func move(_ item: String, to folder: UUID?) {
        removeFromFolders(item)
        if let folder, let i = folders.firstIndex(where: { $0.id == folder }) { folders[i].items.append(item) }
        save()
    }

    func setHidden(_ item: String, _ hidden: Bool) {
        if hidden { hiddenItems.insert(item) } else { hiddenItems.remove(item) }
        save()
    }

    func setFolderHidden(_ id: UUID, _ hidden: Bool) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].hidden = hidden
        save()
    }

    private func removeFromFolders(_ item: String) {
        for i in folders.indices { folders[i].items.removeAll { $0 == item } }
    }
}

/// Face ID (or the passcode, where Face ID is not set up or fails) before the hidden apps are shown. No passcode on the
/// device: nothing can be checked, so nothing is shown.
@MainActor
enum LibraryVault {
    static func unlock(_ done: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            HuskLog.log("ui", "hidden apps: no Face ID or passcode to check (\(error?.localizedDescription ?? "unknown"))")
            done(false)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Show your hidden apps.")) { ok, _ in
            Task { @MainActor in done(ok) }
        }
    }
}

// MARK: - in the Library

/// A folder in the Library grid: up to four of its icons in a rounded square, and its name.
struct LibraryFolderCell: View {
    let folder: LibraryFolder
    let items: [LibraryItem]
    var small = false

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 5 : 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        let gap = geo.size.width * 0.08
                        let side = (geo.size.width - gap * 3) / 2
                        LazyVGrid(columns: [GridItem(.fixed(side), spacing: gap), GridItem(.fixed(side), spacing: gap)], spacing: gap) {
                            ForEach(items.prefix(4)) { ItemIcon(item: $0, size: side) }
                        }
                        .padding(gap)
                    }
                }
                .background(Console.raised, in: RoundedRectangle(cornerRadius: small ? 12 : 18, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: small ? 3 : 6, y: small ? 2 : 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.system(size: small ? 11 : 13, weight: .semibold))
                    .foregroundStyle(Console.text)
                    .lineLimit(1)
                if !small {
                    Text(items.count == 1 ? String(localized: "1 item") : String(localized: "\(items.count) items")).font(.system(size: 11)).foregroundStyle(Console.textDim)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// A folder in the Library list.
struct LibraryFolderRow: View {
    let folder: LibraryFolder
    let items: [LibraryItem]

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "folder.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 50, height: 50)
                .background(Console.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Console.text).lineLimit(1)
                Text(items.count == 1 ? String(localized: "1 item") : String(localized: "\(items.count) items")).font(.system(size: 12)).foregroundStyle(Console.textDim)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Console.textDim)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// What can be done with a folder: rename, hide, delete.
struct LibraryFolderActions: View {
    let folder: LibraryFolder
    var onGone: () -> Void = {}

    var body: some View {
        let organizer = LibraryOrganizer.shared
        Button { organizer.naming = .rename(folder.id) } label: { Label("Rename", systemImage: "pencil") }
        Button {
            organizer.setFolderHidden(folder.id, !folder.hidden)
            if !folder.hidden { onGone() }
        } label: {
            Label(folder.hidden ? String(localized: "Unhide Folder") : String(localized: "Hide Folder"), systemImage: folder.hidden ? "eye" : "eye.slash")
        }
        Divider()
        Button(role: .destructive) { organizer.deleteFolder(folder.id); onGone() } label: {
            Label("Delete Folder", systemImage: "folder.badge.minus")
        }
    }
}

/// Folder and hiding entries for an item's long-press menu.
struct LibraryOrganizeActions: View {
    let item: LibraryItem

    var body: some View {
        let organizer = LibraryOrganizer.shared
        let current = organizer.folder(containing: item.id)
        let hidden = organizer.hiddenItems.contains(item.id)
        Menu {
            Button { organizer.naming = .new(item: item.id) } label: { Label("New Folder…", systemImage: "folder.badge.plus") }
            ForEach(organizer.folders.filter { !$0.hidden || $0.id == current?.id }) { f in
                Button { organizer.move(item.id, to: f.id) } label: {
                    if f.id == current?.id { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                }
            }
            if current != nil {
                Divider()
                Button { organizer.move(item.id, to: nil) } label: { Label("Remove from Folder", systemImage: "folder.badge.minus") }
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }
        Button { organizer.setHidden(item.id, !hidden) } label: {
            Label(hidden ? String(localized: "Unhide") : String(localized: "Hide"), systemImage: hidden ? "eye" : "eye.slash")
        }
    }
}

/// The alert that asks for a folder's name. On the root while no folder sheet is up, and on the sheet while one is.
private struct FolderNaming: ViewModifier {
    let active: Bool
    @ObservedObject private var organizer = LibraryOrganizer.shared
    @State private var text = ""

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { active && organizer.naming != nil },
                                                  set: { if !$0 { organizer.naming = nil } })) {
            TextField("Name", text: $text)
            Button(isRename ? String(localized: "Rename") : String(localized: "Create")) {
                if let n = organizer.naming { organizer.finish(n, name: text) }
                organizer.naming = nil
            }
            Button("Cancel", role: .cancel) { organizer.naming = nil }
        }
        .onChange(of: organizer.naming) { n in if let n { text = organizer.name(for: n) } }
    }

    private var isRename: Bool { if case .rename? = organizer.naming { return true }; return false }
    private var title: LocalizedStringKey { isRename ? "Rename Folder" : "New Folder" }
}

extension View {
    /// The root's copy: stands down while a folder or the hidden apps are open, which ask themselves.
    func libraryFolderNaming() -> some View { modifier(RootFolderNaming()) }
    fileprivate func folderNaming(active: Bool) -> some View { modifier(FolderNaming(active: active)) }
}

private struct RootFolderNaming: ViewModifier {
    @ObservedObject private var organizer = LibraryOrganizer.shared
    func body(content: Content) -> some View { content.folderNaming(active: organizer.sheetsOpen == 0) }
}

/// Items by id, in the order given, leaving out what is gone and what is hidden.
@MainActor
func libraryItems(_ ids: [String], from all: [LibraryItem], includeHidden: Bool = false) -> [LibraryItem] {
    let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let organizer = LibraryOrganizer.shared
    return ids.compactMap { byID[$0] }.filter { includeHidden || !organizer.hiddenItems.contains($0.id) }
}

/// Opening an item from a sheet: the sheet goes first, then the item's page is pushed onto the Library.
@MainActor
private func openFromSheet(_ route: LibraryRoute, dismiss: DismissAction) {
    dismiss()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Router.shared.library.append(route) }
}

// MARK: - a folder, open

/// A folder's apps, over the Library, as iOS opens a folder.
struct LibraryFolderSheet: View {
    let folderID: UUID
    @ObservedObject private var organizer = LibraryOrganizer.shared
    @ObservedObject private var store = TranslationLayerStore.shared
    @ObservedObject private var host = AndroidHost.shared
    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 4)

    var body: some View {
        NavigationStack {
            Group {
                if let folder = organizer.folder(folderID) {
                    let items = libraryItems(folder.items, from: Launcher.allItems(store: store, host: host))
                    ScrollView {
                        if items.isEmpty {
                            Text("Nothing here yet. Long-press a game or app in the Library and choose Move to Folder.")
                                .font(.subheadline).foregroundStyle(Console.textDim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                                .background(Console.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .padding(20)
                        } else {
                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(items) { item in
                                    Button { openFromSheet(item.route, dismiss: dismiss) } label: {
                                        LibraryCell(item: item, caption: nil, small: true)
                                    }
                                    .buttonStyle(CardButtonStyle())
                                    .accessibilityLabel(item.title)
                                    .libraryItemMenu(item) { openFromSheet($0, dismiss: dismiss) }
                                }
                            }
                            .padding(20)
                        }
                    }
                    .navigationTitle(folder.name)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Menu { LibraryFolderActions(folder: folder) { dismiss() } } label: { Image(systemName: "ellipsis.circle") }
                                .accessibilityLabel("Folder options")
                        }
                    }
                } else {
                    Color.clear.onAppear { dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .background(Console.page.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .folderNaming(active: true)
        .onAppear { organizer.sheetsOpen += 1 }
        .onDisappear { organizer.sheetsOpen -= 1 }
    }
}

// MARK: - hidden apps

/// Every hidden app and folder, after Face ID. Leaving Husk closes it, so it asks again next time.
struct HiddenAppsSheet: View {
    @ObservedObject private var organizer = LibraryOrganizer.shared
    @ObservedObject private var store = TranslationLayerStore.shared
    @ObservedObject private var host = AndroidHost.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 4)

    var body: some View {
        let all = Launcher.allItems(store: store, host: host)
        let hiddenFolders = organizer.folders.filter(\.hidden)
        let inHiddenFolders = Set(hiddenFolders.flatMap(\.items))
        let hiddenApps = all.filter { organizer.hiddenItems.contains($0.id) && !inHiddenFolders.contains($0.id) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if hiddenFolders.isEmpty && hiddenApps.isEmpty {
                        Text("Nothing is hidden. Long-press a game, an app or a folder in the Library and choose Hide.")
                            .font(.subheadline).foregroundStyle(Console.textDim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(Console.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    ForEach(hiddenFolders) { folder in
                        group(folder.name, libraryItems(folder.items, from: all, includeHidden: true)) {
                            Menu { LibraryFolderActions(folder: folder) } label: {
                                Image(systemName: "ellipsis.circle").font(.system(size: 18)).foregroundStyle(Console.textDim)
                            }
                            .accessibilityLabel("Options for \(folder.name)")
                        }
                    }
                    if !hiddenApps.isEmpty { group(String(localized: "Apps"), hiddenApps) { EmptyView() } }
                }
                .padding(20)
            }
            .background(Console.page.ignoresSafeArea())
            .navigationTitle("Hidden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .folderNaming(active: true)
        .onAppear { organizer.sheetsOpen += 1 }
        .onDisappear { organizer.sheetsOpen -= 1 }
        .onChange(of: scenePhase) { phase in if phase != .active { dismiss() } }
    }

    private func group<Trailing: View>(_ title: String, _ items: [LibraryItem], @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Console.text)
                Text("\(items.count)").font(.system(size: 14, weight: .medium)).foregroundStyle(Console.textDim)
                Spacer(minLength: 0)
                trailing()
            }
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(items) { item in
                    Button { openFromSheet(item.route, dismiss: dismiss) } label: {
                        LibraryCell(item: item, caption: nil, small: true)
                    }
                    .buttonStyle(CardButtonStyle())
                    .accessibilityLabel(item.title)
                    .libraryItemMenu(item) { openFromSheet($0, dismiss: dismiss) }
                }
            }
        }
    }
}
