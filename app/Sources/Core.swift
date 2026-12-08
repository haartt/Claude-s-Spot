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
    static let skills = ["memorize", "handoff"]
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

    // MARK: skills
    /// Link shipped skills into ~/.claude/skills so they work in every project (also repairs links after moving the folder).
    static func installSkills() {
        let root = claude.appendingPathComponent("skills")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in skills {
            let src = spot.appendingPathComponent(".claude/skills/\(name)")
            let dst = root.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if let link = try? fm.destinationOfSymbolicLink(atPath: dst.path),
               URL(fileURLWithPath: link).standardizedFileURL.path != src.standardizedFileURL.path {
                try? fm.removeItem(at: dst)  // stale link (folder moved): removes the link only
            }
            if (try? fm.destinationOfSymbolicLink(atPath: dst.path)) == nil, !fm.fileExists(atPath: dst.path) {
                try? fm.createSymbolicLink(at: dst, withDestinationURL: src)
            }
        }
    }

    // MARK: memories
    struct MemFile: Identifiable, Hashable {
        let url: URL
        let project: String
        let isBackup: Bool
        let modified: Date
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    struct Project: Identifiable {
        let folder: String       // real folder name in ~/.claude/projects — always unique
        var name: String         // display name — can repeat (e.g. Desktop/MyApp + iCloud/MyApp)
        var files: [MemFile] = []
        var backups: [MemFile] = []
        var id: String { folder }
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

    /// All .md in projects/*/memory, incl. each project's backup/ folder.
    static func listMemories() -> [Project] {
        let dirs = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        var out: [Project] = []
        for d in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let mem = d.appendingPathComponent("memory")
            guard fm.fileExists(atPath: mem.path),
                  let en = fm.enumerator(at: mem, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            var p = Project(folder: d.lastPathComponent, name: projectName(d.lastPathComponent))
            for case let u as URL in en where u.pathExtension == "md" {
                let rel = u.path.dropFirst(mem.path.count + 1).split(separator: "/")
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let f = MemFile(url: u, project: p.name, isBackup: rel.contains("backup"), modified: date)
                if f.isBackup { p.backups.append(f) } else { p.files.append(f) }
            }
            let order: (MemFile, MemFile) -> Bool = {  // MEMORY.md first, then A–Z
                ($0.name == "MEMORY.md" ? 0 : 1, $0.name.lowercased()) < ($1.name == "MEMORY.md" ? 0 : 1, $1.name.lowercased())
            }
            p.files.sort(by: order); p.backups.sort(by: order)
            if !p.files.isEmpty || !p.backups.isEmpty { out.append(p) }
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

    /// name + description from a SKILL.md frontmatter (handles quoted and folded `>` / `|` values).
    static func frontmatter(_ text: String) -> (name: String, description: String) {
        var name = "", desc = "", inDesc = false
        let lines = text.components(separatedBy: .newlines)
        guard lines.first == "---" else { return ("", "") }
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
        }
        return (name, desc)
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
