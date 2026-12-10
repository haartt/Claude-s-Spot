import Foundation

/// All file logic. Touches only ~/.claude of THIS computer (plus reading the Claude's spot folder).
/// Portable: every path starts from the home folder.
enum Core {
    static let fm = FileManager.default
    static let home = fm.homeDirectoryForCurrentUser
    static let claude = home.appendingPathComponent(".claude")
    static let projects = claude.appendingPathComponent("projects")
    static let settings = claude.appendingPathComponent("settings.json")
    static let backups = claude.appendingPathComponent("settings-backups")
    static let globalRules = claude.appendingPathComponent("CLAUDE.md")
    /// Claude's spot folder = nearest folder above the .app that holds permission-rules.md
    /// (so the app also works from a subfolder like app-v2.1/). Falls back to the .app's folder.
    static let spot: URL = {
        var d = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<4 {
            if fm.fileExists(atPath: d.appendingPathComponent("permission-rules.md").path) { return d }
            d = d.deletingLastPathComponent()
        }
        return Bundle.main.bundleURL.deletingLastPathComponent()
    }()
    static let keepBackups = 20

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    // MARK: helpers
    static func tilde(_ u: URL) -> String {
        u.path.hasPrefix(home.path) ? "~" + u.path.dropFirst(home.path.count) : u.path
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// Refuse any write outside ~/.claude.
    static func checkInside(_ u: URL, _ root: URL = claude) throws {
        let p = u.standardizedFileURL.resolvingSymlinksInPath().path
        guard p.hasPrefix(root.resolvingSymlinksInPath().path + "/") else { throw Failure("Outside ~/.claude — refused.") }
    }

    static func trash(_ u: URL) throws {
        try checkInside(u)
        try fm.trashItem(at: u, resultingItemURL: nil)  // macOS Trash, recoverable
    }

    // MARK: memories
    struct MemFile: Identifiable, Hashable {
        let url: URL
        let project: String
        let isBackup: Bool
        let modified: Date
        var description = ""     // from frontmatter
        var type = ""            // user · feedback · project · reference
        var isHandoff = false    // HANDOFF*.md in the real project folder: read-only here
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    struct Project: Identifiable {
        let folder: String       // real folder name in ~/.claude/projects — always unique
        var name: String         // display name — can repeat (e.g. Desktop/MyApp + iCloud/MyApp)
        var files: [MemFile] = []
        var backups: [MemFile] = []
        var handoffs: [MemFile] = []
        var real: URL?           // real project folder, if known
        var id: String { folder }
        var memory: URL { Core.projects.appendingPathComponent(folder).appendingPathComponent("memory") }
    }

    /// "-Users-me-Desktop-My-App" → "My-App"
    static func projectName(_ folder: String) -> String {
        let pre = home.path.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression)
        var n = folder.hasPrefix(pre) ? String(folder.dropFirst(pre.count)) : folder
        n = n.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let icloud = "Library-Mobile-Documents-com-apple-CloudDocs-"
        if n.hasPrefix(icloud) { n = "iCloud-" + n.dropFirst(icloud.count) }
        if n.hasPrefix("Desktop-") { n = String(n.dropFirst("Desktop-".count)) }
        return n.isEmpty ? "home" : n
    }

    static func modified(_ u: URL) -> Date? {
        try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// All .md in projects/*/memory, incl. each project's backup/ folder, plus HANDOFF*.md of the real project folder.
    static func listMemories() -> [Project] {
        let dirs = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        let paths = projectPaths()
        var out: [Project] = []
        for d in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var p = Project(folder: d.lastPathComponent, name: projectName(d.lastPathComponent), real: paths[d.lastPathComponent])
            let mem = p.memory
            if fm.fileExists(atPath: mem.path), let en = fm.enumerator(at: mem, includingPropertiesForKeys: [.contentModificationDateKey]) {
                for case let u as URL in en where u.pathExtension == "md" {
                    let rel = u.path.dropFirst(mem.path.count + 1).split(separator: "/")
                    let meta = frontmatter((try? String(contentsOf: u, encoding: .utf8)) ?? "")
                    let f = MemFile(url: u, project: p.name, isBackup: rel.contains("backup"), modified: modified(u) ?? .distantPast,
                                    description: meta.description, type: meta.type)
                    if f.isBackup { p.backups.append(f) } else { p.files.append(f) }
                }
            }
            if let real = p.real {
                p.handoffs = children(real).filter { $0.pathExtension == "md" && $0.lastPathComponent.hasPrefix("HANDOFF") }
                    .map { MemFile(url: $0, project: p.name, isBackup: false, modified: modified($0) ?? .distantPast, isHandoff: true) }
            }
            let order: (MemFile, MemFile) -> Bool = {  // MEMORY.md / HANDOFF.md first, then A–Z
                let top: (MemFile) -> Int = { $0.name == "MEMORY.md" || $0.name == "HANDOFF.md" ? 0 : 1 }
                return (top($0), $0.name.lowercased()) < (top($1), $1.name.lowercased())
            }
            p.files.sort(by: order); p.backups.sort(by: order); p.handoffs.sort(by: order)
            if !p.files.isEmpty || !p.backups.isEmpty || !p.handoffs.isEmpty { out.append(p) }
        }
        // Same display name twice → show the full folder name for those, so they can be told apart.
        let dupes = Dictionary(grouping: out, by: \.name).filter { $0.value.count > 1 }.keys
        for i in out.indices where dupes.contains(out[i].name) {
            out[i].name = out[i].folder.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    static func saveMemory(_ u: URL, _ text: String) throws {
        try checkInside(u, projects)
        guard u.pathExtension == "md", u.pathComponents.contains("memory") else { throw Failure("Not a memory file.") }
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    // MARK: permission suggestions (## Pick list in permission-rules.md)
    struct Pick: Hashable { let rule: String; let meaning: String }

    static func pickList() -> [String: [Pick]] {
        var out: [String: [Pick]] = ["deny": [], "ask": [], "allow": []]
        guard let text = try? String(contentsOf: spot.appendingPathComponent("permission-rules.md"), encoding: .utf8) else { return out }
        var inPick = false, cur = ""
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") { inPick = line.trimmingCharacters(in: .whitespaces) == "## Pick list" }
            else if inPick, line.hasPrefix("### ") { cur = line.dropFirst(4).trimmingCharacters(in: .whitespaces).lowercased() }
            else if inPick, out[cur] != nil, line.hasPrefix("- `") {
                let rest = line.dropFirst(3)
                guard let end = rest.firstIndex(of: "`") else { continue }
                var meaning = rest[rest.index(after: end)...].trimmingCharacters(in: .whitespaces)
                if meaning.hasPrefix("—") { meaning = meaning.dropFirst().trimmingCharacters(in: .whitespaces) }
                out[cur]?.append(Pick(rule: String(rest[..<end]), meaning: meaning))
            }
        }
        return out
    }

    // MARK: settings.json
    static func backupFiles() -> [URL] {
        ((try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("settings-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Copy settings.json to the backups folder if it changed since the latest backup. Keeps the last 20.
    @discardableResult
    static func backupSettings() throws -> String? {
        guard let now = fm.contents(atPath: settings.path) else { return nil }
        if let last = backupFiles().last, fm.contents(atPath: last.path) == now { return nil }
        try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        let dest = backups.appendingPathComponent("settings-\(stamp()).json")
        try fm.copyItem(at: settings, to: dest)
        for old in backupFiles().dropLast(keepBackups) { try? fm.removeItem(at: old) }
        return dest.lastPathComponent
    }

    static func parse(_ text: String) throws -> [String: Any] {
        let obj = try JSONSerialization.jsonObject(with: Data(text.utf8))
        guard let d = obj as? [String: Any] else { throw Failure("settings must be a JSON object") }
        return d
    }

    static func json(_ d: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func loadSettings() throws -> [String: Any] {
        guard let s = try? String(contentsOf: settings, encoding: .utf8) else { return [:] }
        return try parse(s)
    }

    /// Backup old version, write, backup new version.
    static func saveSettings(_ d: [String: Any]) throws {
        try backupSettings()
        try (json(d) + "\n").write(to: settings, atomically: true, encoding: .utf8)
        try backupSettings()
    }

    static func installedPlugins() -> [String] {
        guard let data = fm.contents(atPath: claude.appendingPathComponent("plugins/installed_plugins.json").path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return Array(((obj["plugins"] as? [String: Any]) ?? obj).keys)
    }

    // MARK: global CLAUDE.md
    static func readRules() -> String { (try? String(contentsOf: globalRules, encoding: .utf8)) ?? "" }

    /// Old version → backups folder. Empty text → file to Trash.
    static func saveRules(_ text: String) throws {
        if fm.fileExists(atPath: globalRules.path) {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            try fm.copyItem(at: globalRules, to: backups.appendingPathComponent("CLAUDE-global-\(stamp()).md"))
        }
        let t = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        if !t.isEmpty { try (t + "\n").write(to: globalRules, atomically: true, encoding: .utf8) }
        else if fm.fileExists(atPath: globalRules.path) { try trash(globalRules) }
    }
}

// MARK: - export & import
extension Core {
    /// What travels to another Mac: general behavior. Not chats, memories, login, plugin caches.
    static let portable = ["settings.json", "CLAUDE.md", "keybindings.json", "skills", "agents", "commands", "output-styles"]
    /// Holds the old Mac's home path, so paths in settings.json can be fixed on the new Mac (user names differ).
    static let homeMarker = "home-path.txt"

    private static func ditto(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")  // built-in macOS zip tool
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure("ditto: " + String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }

    private static func tempDir() throws -> URL {
        let d = fm.temporaryDirectory.appendingPathComponent("claudes-spot-\(UUID().uuidString)")
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func isDir(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    /// Children worth copying: no hidden files; in skills/ no claude.ai sync.
    private static func children(_ dir: URL, _ name: String = "") -> [URL] {
        ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter {
            let n = $0.lastPathComponent
            return !n.hasPrefix(".") && !(name == "skills" && n == "synced")
        }
    }

    /// Build a folder in temp, let `fill` put files in it, zip it. Returns how many items went in.
    private static func zipFolder(_ name: String, to zip: URL, extra: (URL) throws -> Void = { _ in },
                                  fill: (URL) throws -> Int) throws -> Int {
        let tmp = try tempDir()
        defer { try? fm.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent(name)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let n = try fill(out)
        guard n > 0 else { throw Failure("Nothing to export.") }
        try extra(out)
        if fm.fileExists(atPath: zip.path) { try fm.trashItem(at: zip, resultingItemURL: nil) }  // Save panel already asked
        try ditto(["-c", "-k", "--norsrc", "--noextattr", "--keepParent", out.path, zip.path])
        return n
    }

    private static func copy(_ s: URL, _ d: URL) throws {
        try fm.createDirectory(at: d.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: s.resolvingSymlinksInPath(), to: d)  // links → real files
    }

    // MARK: settings bundle
    /// Zip the portable parts of ~/.claude. Returns what was included.
    static func exportBundle(to zip: URL) throws -> [String] {
        var included: [String] = []
        _ = try zipFolder("claude", to: zip, extra: { out in
            try home.path.write(to: out.appendingPathComponent(homeMarker), atomically: true, encoding: .utf8)
        }) { out in
            for name in portable {
                let src = claude.appendingPathComponent(name)
                guard fm.fileExists(atPath: src.path) else { continue }
                let dst = out.appendingPathComponent(name)
                if isDir(src) {
                    try fm.createDirectory(at: dst, withIntermediateDirectories: true)
                    for c in children(src, name) { try copy(c, dst.appendingPathComponent(c.lastPathComponent)) }
                } else {
                    try copy(src, dst)
                }
                included.append(name)
            }
            return included.count
        }
        return included
    }

    /// Unzip a bundle into ~/.claude. Same-name files → Trash first; everything else stays. Returns what was imported.
    static func importBundle(from zip: URL) throws -> [String] {
        let tmp = try tempDir()
        defer { try? fm.removeItem(at: tmp) }
        try ditto(["-x", "-k", "--noqtn", zip.path, tmp.path])  // --noqtn: no "downloaded file" quarantine on skill scripts
        let src = tmp.appendingPathComponent("claude")
        guard let oldHome = try? String(contentsOf: src.appendingPathComponent(homeMarker), encoding: .utf8) else {
            throw Failure("Not a Claude's spot settings bundle.")
        }
        // Check settings.json first: a broken file stops the import before anything changes.
        var settingsText: String?
        if let t = try? String(contentsOf: src.appendingPathComponent("settings.json"), encoding: .utf8) {
            let old = oldHome.trimmingCharacters(in: .whitespacesAndNewlines)
            let fixed = old.isEmpty ? t : t.replacingOccurrences(of: old, with: home.path)
            _ = try parse(fixed)
            settingsText = fixed
        }
        try fm.createDirectory(at: claude, withIntermediateDirectories: true)
        try backupSettings()
        var done: [String] = []
        for name in portable {
            let s = src.appendingPathComponent(name)
            guard fm.fileExists(atPath: s.path) else { continue }
            let d = claude.appendingPathComponent(name)
            if isDir(s) {  // merge: only same-name items are replaced
                try fm.createDirectory(at: d, withIntermediateDirectories: true)
                for c in children(s, name) { try put(c, d.appendingPathComponent(c.lastPathComponent)) }
            } else if name == "settings.json", let t = settingsText {
                try moveAside(d)
                try t.write(to: d, atomically: true, encoding: .utf8)
            } else {
                try put(s, d)
            }
            done.append(name)
        }
        try backupSettings()
        return done
    }

    /// Existing file or link inside ~/.claude → Trash (recoverable).
    private static func moveAside(_ u: URL) throws {
        guard u.standardizedFileURL.path.hasPrefix(claude.path + "/") else { throw Failure("Outside ~/.claude — refused.") }
        if fm.fileExists(atPath: u.path) || (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil {
            try fm.trashItem(at: u, resultingItemURL: nil)
        }
    }

    private static func put(_ s: URL, _ d: URL) throws {
        try moveAside(d)
        try fm.copyItem(at: s, to: d)
    }

    // MARK: memories + handoffs → zip, one folder per project
    /// Real project folder for each ~/.claude/projects/<folder>. From ~/.claude.json, else from a chat's "cwd".
    /// Why: the folder name ("-Users-me-Desktop-My-App") can't be turned back into a path (/, space, ' all became -).
    static func projectPaths() -> [String: URL] {
        func encode(_ p: String) -> String { p.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression) }
        var out: [String: URL] = [:]
        if let data = fm.contents(atPath: home.appendingPathComponent(".claude.json").path),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for p in ((obj["projects"] as? [String: Any]) ?? [:]).keys { out[encode(p)] = URL(fileURLWithPath: p) }
        }
        for d in children(projects) where out[d.lastPathComponent] == nil {
            if let cwd = children(d).lazy.filter({ $0.pathExtension == "jsonl" }).compactMap(Library.projectFolder).first,
               encode(cwd) == d.lastPathComponent {
                out[d.lastPathComponent] = URL(fileURLWithPath: cwd)
            }
        }
        return out
    }

    /// One readable, unique folder name per project: real folder name if known ("Claude's spot"), else decoded guess.
    private static func projectFolders() -> [(dir: URL, name: String, real: URL?)] {
        let paths = projectPaths()
        var used = Set<String>()
        return children(projects).sorted { $0.lastPathComponent < $1.lastPathComponent }.map { d in
            let real = paths[d.lastPathComponent]
            let base = real?.lastPathComponent ?? projectName(d.lastPathComponent)
            var name = base, i = 2
            while used.contains(name.lowercased()) { name = "\(base) \(i)"; i += 1 }
            used.insert(name.lowercased())
            return (d, name, real)
        }
    }

    /// Every .md in projects/*/memory (incl. backup/), keeping sub-folders.
    static func exportMemories(to zip: URL) throws -> Int {
        try zipFolder("Claude memories", to: zip) { out in
            var n = 0
            for p in projectFolders() {
                let mem = p.dir.appendingPathComponent("memory")
                guard let en = fm.enumerator(at: mem, includingPropertiesForKeys: nil) else { continue }
                for case let u as URL in en where u.pathExtension == "md" {
                    try copy(u, out.appendingPathComponent(p.name).appendingPathComponent(String(u.path.dropFirst(mem.path.count + 1))))
                    n += 1
                }
            }
            return n
        }
    }

    /// HANDOFF.md + HANDOFF-APPENDIX-*.md from each project folder (read only), old versions from memory/backup/ → backup/.
    static func exportHandoffs(to zip: URL) throws -> Int {
        try zipFolder("Claude handoffs", to: zip) { out in
            var n = 0
            let isHandoff: (URL) -> Bool = { $0.pathExtension == "md" && $0.lastPathComponent.hasPrefix("HANDOFF") }
            for p in projectFolders() {
                let dst = out.appendingPathComponent(p.name)
                if let real = p.real {
                    for u in children(real) where isHandoff(u) { try copy(u, dst.appendingPathComponent(u.lastPathComponent)); n += 1 }
                }
                for u in children(p.dir.appendingPathComponent("memory/backup")) where isHandoff(u) {
                    try copy(u, dst.appendingPathComponent("backup/" + u.lastPathComponent)); n += 1
                }
            }
            return n
        }
    }
}

// MARK: - skills (read-only)
extension Core {
    struct Skill: Identifiable, Hashable {
        let name: String
        let description: String
        let source: String
        let url: URL
        let enabled: Bool
        var id: URL { url }
    }

    /// name, description, type, tags from a frontmatter (handles quoted and folded `>` / `|` values).
    /// type may sit under `metadata:` (memory files) or at top level. tags: "a, b" or "[a, b]".
    static func frontmatter(_ text: String) -> (name: String, description: String, type: String, tags: [String]) {
        var name = "", desc = "", type = "", tags: [String] = [], inDesc = false
        let lines = text.components(separatedBy: .newlines)
        guard lines.first == "---" else { return ("", "", "", []) }
        for line in lines.dropFirst() {
            if line == "---" { break }
            if inDesc, line.hasPrefix(" ") { desc += (desc.isEmpty ? "" : " ") + line.trimmingCharacters(in: .whitespaces); continue }
            inDesc = false
            func value(_ k: String) -> String? {
                guard line.hasPrefix(k + ":") else { return nil }
                return line.dropFirst(k.count + 1).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            if let v = value("name") { name = v }
            if let v = value("description") {
                if v == ">" || v == "|" || v == ">-" || v == "|-" { inDesc = true } else { desc = v }
            }
            if let v = value("tags") {
                tags = v.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",")
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }.filter { !$0.isEmpty }
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("type:") { type = t.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")).lowercased() }
        }
        return (name, desc, type, tags)
    }

    private static func skills(in dir: URL, source: String, enabled: Bool) -> [Skill] {
        let subs = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return subs.compactMap { d in
            let f = d.appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { return nil }
            let m = frontmatter(text)
            return Skill(name: m.name.isEmpty ? d.lastPathComponent : m.name, description: m.description,
                         source: source, url: f, enabled: enabled)
        }
    }

    /// Personal skills (~/.claude/skills), skills synced from claude.ai, and skills of installed plugins.
    static func listSkills(enabledPlugins: [String: Any]) -> [Skill] {
        let root = claude.appendingPathComponent("skills")
        var out = skills(in: root, source: "Personal", enabled: true)
        for d in (try? fm.contentsOfDirectory(at: root.appendingPathComponent("synced"), includingPropertiesForKeys: nil)) ?? [] {
            out += skills(in: d, source: "Synced from claude.ai", enabled: true)
        }
        let installed = fm.contents(atPath: claude.appendingPathComponent("plugins/installed_plugins.json").path)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        for (key, entries) in (installed?["plugins"] as? [String: Any]) ?? [:] {
            for e in entries as? [[String: Any]] ?? [] {
                guard let path = e["installPath"] as? String else { continue }
                var label = "Plugin: " + (key.split(separator: "@").first.map(String.init) ?? key)
                if let proj = e["projectPath"] as? String { label += " (\(URL(fileURLWithPath: proj).lastPathComponent) only)" }
                out += skills(in: URL(fileURLWithPath: path).appendingPathComponent("skills"), source: label,
                              enabled: enabledPlugins[key] as? Bool ?? false)
            }
        }
        return out.sorted { ($0.source, $0.name.lowercased()) < ($1.source, $1.name.lowercased()) }
    }
}
