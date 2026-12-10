import AppKit
import Observation
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case general = "General", permissions = "Permissions", raw = "Raw JSON", rules = "Global CLAUDE.md"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .permissions: "lock.shield"
        case .raw: "curlybraces"
        case .rules: "text.book.closed"
        }
    }
}

/// What the Library shows: everything, one of the user's tags, one automatic group, one memory type, or the word list.
enum LibScope: Hashable { case all, tag(String), group(String), type(String), words }

enum Item: Hashable { case file(URL), pane(Pane), skills(String), library(LibScope) }

/// App state. Settings are kept as the raw JSON dictionary, so unknown keys survive a save.
@MainActor @Observable final class Store {
    var projects: [Core.Project] = []
    var skills: [Core.Skill] = []
    var selection: Set<Item> = []
    var expanded: Set<String> = []   // open sidebar groups (project folder, or folder + "/backup")
    var errorText: String?

    var S: [String: Any] = [:]
    var revision = 0          // bumps on every (re)load → editors refresh
    var rawError: String?     // Raw JSON tab has invalid text → saving disabled
    var plugins: [String] = []
    var latestBackup: String?
    let picks = Core.pickList()
    private var savedJSON = "{}"

    // library (search + tags)
    var library = Library.Model()
    var scanning = false
    var libQuery = ""   // shared so a click in Words can start a search
    var includeChats = UserDefaults.standard.bool(forKey: "includeChats") {
        didSet { UserDefaults.standard.set(includeChats, forKey: "includeChats") }
    }

    init() {
        _ = try? Core.backupSettings()  // settings changed elsewhere (e.g. /config) → new backup
        reload()
        // Saved index from an older app version lacks memory types → scan once.
        Task { await buildLibrary { [chats = includeChats] in
            let i = Library.load()
            return i.version == Library.version || i.docs.isEmpty ? i : try Library.scan(includeChats: chats)
        } }
    }

    /// Scan files (or just reload the saved index) off the main thread, then recompute weights, tags, groups.
    func scanLibrary() { Task { await buildLibrary { [chats = includeChats] in try Library.scan(includeChats: chats) } } }

    /// tags.md changed → recompute without rescanning files.
    func reloadTags() { Task { await buildLibrary { [i = library.index] in i } } }

    private func buildLibrary(_ read: @escaping @Sendable () throws -> Library.Index) async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        do {
            library = try await Task.detached(priority: .userInitiated) {
                Library.Model(try read(), tagDefs: Library.readTags())
            }.value
        } catch { errorText = error.localizedDescription }
    }

    func makeTag(_ g: Library.Group) {
        run { try Library.appendTag(.init(name: g.terms.first ?? g.name, keywords: g.terms)) }
        reloadTags()
    }

    func run(_ f: () throws -> Void) {
        do { try f() } catch { errorText = error.localizedDescription }
    }

    func reload() {
        projects = Core.listMemories()
        loadSettings()
        reloadSkills()
    }

    /// Only the skill list: safe to run on every app activation (keeps unsaved settings edits).
    func reloadSkills() {
        skills = Core.listSkills(enabledPlugins: S["enabledPlugins"] as? [String: Any] ?? [:])
    }

    /// Personal, synced or plugin skill with this name is installed.
    func isSkillInstalled(_ name: String) -> Bool { skills.contains { $0.name == name } }

    /// Personal first, then synced, then plugins.
    var skillSources: [String] {
        let all = Set(skills.map(\.source))
        return ["Personal", "Synced from claude.ai"].filter(all.contains) + all.subtracting(["Personal", "Synced from claude.ai"]).sorted()
    }

    // MARK: export & import
    var transferNote: String?

    func exportBundle(to u: URL) {
        run { transferNote = "Exported " + (try Core.exportBundle(to: u)).joined(separator: ", ") + " → " + Core.tilde(u) }
    }

    func exportMemories(to u: URL) {
        run { transferNote = "Exported \(try Core.exportMemories(to: u)) memory files → " + Core.tilde(u) }
    }

    func exportHandoffs(to u: URL) {
        run { transferNote = "Exported \(try Core.exportHandoffs(to: u)) handoff files → " + Core.tilde(u) }
    }

    func importBundle(from u: URL) {
        run { transferNote = "Imported " + (try Core.importBundle(from: u)).joined(separator: ", ") }
        reload()
    }

    // MARK: memories
    /// Explicit open/closed state for a sidebar group. Kept here (not inside DisclosureGroup)
    /// so it survives list reloads and never mixes up two projects.
    func isOpen(_ key: String) -> Binding<Bool> {
        Binding(get: { self.expanded.contains(key) },
                set: { if $0 { self.expanded.insert(key) } else { self.expanded.remove(key) } })
    }

    func file(_ u: URL) -> Core.MemFile? {
        for p in projects { if let f = (p.files + p.backups + p.handoffs).first(where: { $0.url == u }) { return f } }
        return nil
    }

    var selectedFiles: [Core.MemFile] {
        selection.compactMap { if case .file(let u) = $0 { file(u) } else { nil } }.sorted { $0.url.path < $1.url.path }
    }

    func copyPaths(_ files: [Core.MemFile]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(files.map { "@" + $0.url.path }.joined(separator: " "), forType: .string)
    }

    func showInFinder(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }

    func trash(_ files: [Core.MemFile]) {
        run { for f in files { try Core.trash(f.url) } }
        selection = []
        projects = Core.listMemories()
    }

    func save(_ f: Core.MemFile, _ text: String) {
        run { try Core.saveMemory(f.url, text) }
        projects = Core.listMemories()
    }

    // MARK: settings
    func loadSettings() {
        run {
            S = try Core.loadSettings()
            savedJSON = Core.json(S)
            plugins = Core.installedPlugins()
            latestBackup = Core.backupFiles().last?.lastPathComponent
            rawError = nil
            revision += 1
        }
    }

    var settingsDirty: Bool { Core.json(S) != savedJSON }
    var bypass: Bool { perms["defaultMode"] as? String == "bypassPermissions" }

    func saveSettings() { run { try Core.saveSettings(S) }; loadSettings() }

    private static func empty(_ v: Any?) -> Bool {
        v == nil || (v as? String)?.isEmpty == true || (v as? [Any])?.isEmpty == true
    }

    var perms: [String: Any] { S["permissions"] as? [String: Any] ?? [:] }

    func setTop(_ k: String, _ v: Any?) { S[k] = Self.empty(v) ? nil : v }

    func setPerm(_ k: String, _ v: Any?) {
        var p = perms
        p[k] = Self.empty(v) ? nil : v
        S["permissions"] = p.isEmpty ? nil : p
    }

    func list(_ k: String) -> [String] { perms[k] as? [String] ?? [] }

    func top(_ k: String) -> Binding<String> {
        Binding(get: { self.S[k] as? String ?? "" }, set: { self.setTop(k, $0) })
    }

    var mode: Binding<String> {
        Binding(get: { self.perms["defaultMode"] as? String ?? "default" },
                set: { self.setPerm("defaultMode", $0 == "default" ? nil : $0) })
    }

    var days: Binding<Int?> {
        Binding(get: { self.S["cleanupPeriodDays"] as? Int }, set: { self.setTop("cleanupPeriodDays", $0) })
    }

    func plugin(_ n: String) -> Binding<Bool> {
        Binding(get: { (self.S["enabledPlugins"] as? [String: Any])?[n] as? Bool ?? false },
                set: { var d = self.S["enabledPlugins"] as? [String: Any] ?? [:]; d[n] = $0; self.S["enabledPlugins"] = d })
    }

    var allPlugins: [String] {
        Array(Set(plugins).union((S["enabledPlugins"] as? [String: Any])?.keys ?? [:].keys)).sorted()
    }
}
