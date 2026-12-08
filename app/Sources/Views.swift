import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct ClaudesSpotApp: App {
    @State private var store = Store()

    var body: some Scene {
        WindowGroup("Claude's spot") {
            ContentView()
                .environment(store)
                .frame(minWidth: 900, minHeight: 560)
                .alert("Error", isPresented: Binding(get: { store.errorText != nil }, set: { if !$0 { store.errorText = nil } })) {
                    Button("OK") {}
                } message: { Text(store.errorText ?? "") }
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload from Disk") { store.reload() }.keyboardShortcut("r")
            }
        }
    }
}

// MARK: - Window
struct ContentView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: $store.selection) {
                Section("Memories") {
                    ForEach(store.projects) { p in
                        DisclosureGroup(isExpanded: store.isOpen(p.id)) {
                            ForEach(p.files) { FileRow(file: $0) }
                            if !p.backups.isEmpty {
                                DisclosureGroup(isExpanded: store.isOpen(p.id + "/backup")) {
                                    ForEach(p.backups) { FileRow(file: $0) }
                                } label: {
                                    Label("Backup", systemImage: "clock.arrow.circlepath").badge(p.backups.count)
                                }
                            }
                        } label: {
                            Label(p.name, systemImage: "folder").badge(p.files.count)
                                .help(Core.tilde(Core.projects.appendingPathComponent(p.folder)))
                        }
                    }
                }
                Section("Library") {
                    Label("All Texts", systemImage: "books.vertical").badge(store.library.index.docs.count).tag(Item.library(.all))
                    Label("Words", systemImage: "textformat.abc").badge(store.library.words.count).tag(Item.library(.words))
                    if !store.library.tags.isEmpty {
                        DisclosureGroup {
                            ForEach(store.library.tags) { t in
                                Label(t.def.name, systemImage: "tag").badge(t.docs.count).tag(Item.library(.tag(t.def.name)))
                            }
                        } label: { Label("Tags", systemImage: "tag.circle") }
                    }
                    if !store.library.groups.isEmpty {
                        DisclosureGroup {
                            ForEach(store.library.groups) { g in
                                Label(g.name, systemImage: "sparkles").badge(g.docs.count).tag(Item.library(.group(g.name)))
                            }
                        } label: { Label("Suggested", systemImage: "wand.and.stars") }
                    }
                }
                Section("Skills") {
                    ForEach(store.skillSources, id: \.self) { src in
                        Label(src, systemImage: src.hasPrefix("Plugin") ? "puzzlepiece.extension" : src == "Personal" ? "person" : "icloud")
                            .badge(store.skills.filter { $0.source == src }.count)
                            .tag(Item.skills(src))
                    }
                }
                Section("Settings") {
                    ForEach(Pane.allCases) { Label($0.rawValue, systemImage: $0.icon).tag(Item.pane($0)) }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            detail
        }
    }

    @ViewBuilder private var detail: some View {
        let files = store.selectedFiles
        if store.selection.count == 1, case .library(let scope) = store.selection.first! {
            if scope == .words { WordsPane() } else { LibraryPane(scope: scope).id(scope) }
        } else if store.selection.count == 1, case .skills(let src) = store.selection.first! {
            SkillsPane(source: src).id(src)
        } else if store.selection.count == 1, case .pane(let p) = store.selection.first! {
            switch p {
            case .general: GeneralPane()
            case .permissions: PermissionsPane()
            case .raw: RawPane()
            case .rules: RulesPane()
            }
        } else if files.count == 1 {
            MemoryEditor(file: files[0]).id(files[0].url)
        } else if files.count > 1 {
            MultiSelection(files: files)
        } else {
            ContentUnavailableView("Nothing Selected", systemImage: "sidebar.left",
                                   description: Text("Pick a memory file or a settings page."))
        }
    }
}

struct FileRow: View {
    let file: Core.MemFile
    var body: some View {
        Label(file.name, systemImage: file.name == "MEMORY.md" ? "list.bullet.rectangle" : "doc.text")
            .tag(Item.file(file.url))
    }
}

// MARK: - Memories
struct MemoryEditor: View {
    @Environment(Store.self) private var store
    let file: Core.MemFile
    @State private var text = ""
    @State private var original = ""
    @State private var confirmTrash = false

    var body: some View {
        TextEditor(text: $text)
            .font(.body.monospaced())
            .padding(8)
            .navigationTitle(file.name)
            .navigationSubtitle("\(Core.tilde(file.url)) · \(file.modified.formatted(date: .abbreviated, time: .shortened))")
            .toolbar {
                ToolbarItemGroup {
                    Button("Copy Path", systemImage: "doc.on.doc") { store.copyPaths([file]) }
                        .help("Copy @path — paste in a chat to point Claude to this file")
                    Button("Move to Trash", systemImage: "trash") { confirmTrash = true }
                    Button("Save") { store.save(file, text); original = text }
                        .keyboardShortcut("s")
                        .prominentGlass()
                        .disabled(text == original)
                }
            }
            .confirmationDialog("Move \(file.name) to Trash?", isPresented: $confirmTrash) {
                Button("Move to Trash", role: .destructive) { store.trash([file]) }
            }
            .task {
                original = (try? String(contentsOf: file.url, encoding: .utf8)) ?? ""
                text = original
            }
    }
}

struct MultiSelection: View {
    @Environment(Store.self) private var store
    let files: [Core.MemFile]
    @State private var confirmTrash = false

    var body: some View {
        ContentUnavailableView {
            Label("\(files.count) Files Selected", systemImage: "doc.on.doc")
        } actions: {
            Button("Copy Paths") { store.copyPaths(files) }.glassButton()
            Button("Move to Trash…") { confirmTrash = true }.glassButton()
        }
        .confirmationDialog("Move \(files.count) files to Trash?", isPresented: $confirmTrash) {
            Button("Move to Trash", role: .destructive) { store.trash(files) }
        }
    }
}

// MARK: - Settings
/// Revert + Save for the settings.json panes.
struct SettingsToolbar: ViewModifier {
    @Environment(Store.self) private var store
    @State private var confirmBypass = false

    func body(content: Content) -> some View {
        content
            .navigationSubtitle(Core.tilde(Core.settings))
            .toolbar {
                ToolbarItemGroup {
                    Button("Revert") { store.loadSettings() }.disabled(!store.settingsDirty)
                    Button("Save") { store.bypass ? (confirmBypass = true) : store.saveSettings() }
                        .keyboardShortcut("s")
                        .prominentGlass()
                        .disabled(!store.settingsDirty || store.rawError != nil)
                }
            }
            .confirmationDialog("bypassPermissions lets Claude run anything without asking. Save anyway?",
                                isPresented: $confirmBypass) {
                Button("Save", role: .destructive) { store.saveSettings() }
            }
    }
}

struct GeneralPane: View {
    @Environment(Store.self) private var store
    static let models = ["", "opus", "sonnet", "haiku", "fable", "opusplan"]
    static let themes = ["", "dark", "light", "dark-daltonized", "light-daltonized", "dark-ansi", "light-ansi"]
    static let modes = ["default", "acceptEdits", "plan", "auto", "dontAsk", "bypassPermissions"]

    var body: some View {
        Form {
            Section {
                picker("Model", store.top("model"), Self.models)
                picker("Permission mode", store.mode, Self.modes)
                if store.bypass {
                    Label("Claude never asks before acting.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                TextField("Keep chats for (days)", value: store.days, format: .number, prompt: Text("30"))
            } footer: {
                Text("Chats older than this are deleted. memory/ folders are kept.").foregroundStyle(.secondary)
            }
            Section {
                ThemePicker(selection: store.top("theme"), themes: Self.themes)
            } header: {
                Text("Theme")
            } footer: {
                Text("Approximate preview of Claude Code's terminal colors. ANSI themes use your terminal's own palette.")
                    .foregroundStyle(.secondary)
            }
            if !store.allPlugins.isEmpty {
                Section("Plugins") {
                    ForEach(store.allPlugins, id: \.self) { Toggle($0, isOn: store.plugin($0)) }
                }
            }
            Section {
                LabeledContent("Backups", value: Core.tilde(Core.backups))
                if let b = store.latestBackup { LabeledContent("Latest", value: b) }
            } footer: {
                Text("Every change is backed up (last \(Core.keepBackups) kept).").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Settings, CLAUDE.md, skills, agents, commands") {
                    HStack {
                        Button("Export…") { save("Claude settings") { store.exportBundle(to: $0) } }
                        Button("Import…", action: pickImport)
                    }
                }
                LabeledContent("All memories") {
                    Button("Export…") { save("Claude memories") { store.exportMemories(to: $0) } }
                }
                LabeledContent("All handoffs") {
                    Button("Export…") { save("Claude handoffs") { store.exportHandoffs(to: $0) } }
                }
                if let n = store.transferNote { Text(n).foregroundStyle(.secondary) }
            } header: {
                Text("Export & Import")
            } footer: {
                Text("Each export is one .zip. Memories and handoffs: one folder per project (handoff backups in its backup/ folder). "
                     + "Settings import replaces same-name files (old ones go to Trash), keeps the rest. Chats and login are never exported.")
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Import \(importURL?.lastPathComponent ?? "")?", isPresented: $confirmImport, presenting: importURL) { u in
            Button("Import") { store.importBundle(from: u) }
        } message: { _ in
            Text("Same-name files in ~/.claude go to Trash first. Unsaved settings edits are discarded.")
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .modifier(SettingsToolbar())
    }

    @State private var importURL: URL?
    @State private var confirmImport = false

    /// Standard Save panel, default name "<name> <date>.zip".
    private func save(_ name: String, _ action: (URL) -> Void) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.zip]
        p.nameFieldStringValue = "\(name) \(Date().formatted(.iso8601.year().month().day())).zip"
        if p.runModal() == .OK, let u = p.url { action(u) }
    }

    private func pickImport() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.zip]
        if p.runModal() == .OK, let u = p.url { importURL = u; confirmImport = true }
    }

    private func picker(_ title: String, _ value: Binding<String>, _ options: [String]) -> some View {
        let all = options.contains(value.wrappedValue) ? options : options + [value.wrappedValue]
        return Picker(title, selection: value) {
            ForEach(all, id: \.self) { Text($0.isEmpty ? "Default" : $0).tag($0) }
        }
    }
}

struct PermissionsPane: View {
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            RuleSection(key: "deny", title: "Deny — always blocked", hint: "Wins over ask and allow. e.g. Read(~/.ssh/**)")
            RuleSection(key: "ask", title: "Ask — always ask first", hint: "e.g. Bash(git push *)")
            RuleSection(key: "allow", title: "Allow — run without asking", hint: "e.g. Bash(npm test)")
            RuleSection(key: "additionalDirectories", title: "Extra folders (all sessions)", hint: "e.g. ~/Desktop/MyProject")
        }
        .formStyle(.grouped)
        .navigationTitle("Permissions")
        .modifier(SettingsToolbar())
    }
}

struct RuleSection: View {
    @Environment(Store.self) private var store
    let key: String, title: String, hint: String
    @State private var new = ""

    var body: some View {
        let items = store.list(key)
        let picks = store.picks[key] ?? []
        Section {
            ForEach(items, id: \.self) { r in
                HStack {
                    Text(r).font(.body.monospaced())
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") { store.setPerm(key, items.filter { $0 != r }) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("Add", text: $new, prompt: Text("New rule")).font(.body.monospaced()).onSubmit(add)
                if !picks.isEmpty {
                    Menu("Suggestions") {
                        ForEach(picks, id: \.self) { p in
                            Button(p.meaning.isEmpty ? p.rule : "\(p.rule) — \(p.meaning)") { add(p.rule) }
                                .disabled(items.contains(p.rule))
                        }
                    }
                    .fixedSize()
                }
                Button("Add") { add() }.disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text(title)
        } footer: {
            Text(hint + (picks.isEmpty ? "" : " · Suggestions come from permission-rules.md.")).foregroundStyle(.secondary)
        }
    }

    private func add() { add(new); new = "" }

    private func add(_ rule: String) {
        let r = rule.trimmingCharacters(in: .whitespaces)
        let items = store.list(key)
        if !r.isEmpty, !items.contains(r) { store.setPerm(key, items + [r]) }
    }
}

struct RawPane: View {
    @Environment(Store.self) private var store
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $text).font(.body.monospaced())
            if let e = store.rawError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
        .padding(8)
        .navigationTitle("Raw JSON")
        .modifier(SettingsToolbar())
        .task(id: store.revision) { text = Core.json(store.S) }
        .onChange(of: text) {
            do { store.S = try Core.parse(text); store.rawError = nil }
            catch { store.rawError = "Invalid JSON — can't save. \(error.localizedDescription)" }
        }
        .onDisappear { store.rawError = nil }
    }
}

struct RulesPane: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var original = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $text).font(.body.monospaced())
            Text("Instructions Claude reads at every session start, in all projects. Empty + Save = file moved to Trash. "
                 + "Old version backed up in \(Core.tilde(Core.backups)).")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(8)
        .navigationTitle("Global CLAUDE.md")
        .navigationSubtitle(Core.tilde(Core.globalRules))
        .toolbar {
            Button("Save") {
                store.run { try Core.saveRules(text) }
                original = Core.readRules(); text = original
            }
            .keyboardShortcut("s")
            .prominentGlass()
            .disabled(text == original)
        }
        .task { original = Core.readRules(); text = original }
    }
}

// MARK: - Liquid Glass (macOS 26+), standard styles on older systems
extension View {
    /// Primary action (Save): tinted glass.
    @ViewBuilder func prominentGlass() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }

    @ViewBuilder func glassButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }
}

// MARK: - Theme picker
/// Horizontal row of theme cards, each showing a small mock of Claude Code's terminal.
struct ThemePicker: View {
    @Binding var selection: String
    let themes: [String]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(themes, id: \.self) { t in
                    Button { selection = t } label: {
                        VStack(spacing: 6) {
                            ThemePreview(palette: .for(t))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(selection == t ? Color.accentColor : Color.secondary.opacity(0.3),
                                                      lineWidth: selection == t ? 3 : 1)
                                }
                            Label(t.isEmpty ? "Default" : t, systemImage: selection == t ? "checkmark.circle.fill" : "circle")
                                .font(.callout)
                                .foregroundStyle(selection == t ? Color.accentColor : .primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Theme \(t.isEmpty ? "Default" : t)")
                    .accessibilityAddTraits(selection == t ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.automatic)
    }
}

struct ThemePalette {
    let background, text, dim, accent, added, removed: Color

    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static func `for`(_ theme: String) -> ThemePalette {
        let light = theme.hasPrefix("light")
        let bg = light ? hex(0xFFFFFF) : hex(0x1E1E1E)
        let text = light ? hex(0x1F1F1F) : hex(0xEDEDED)
        let dim = light ? hex(0x8A8A8A) : hex(0x8C8C8C)
        if theme.hasSuffix("ansi") {   // terminal's basic 16 colors
            return .init(background: light ? hex(0xFFFFFF) : hex(0x000000), text: text, dim: dim,
                         accent: light ? hex(0xA0A000) : hex(0xFFFF55), added: light ? hex(0x00A000) : hex(0x55FF55),
                         removed: light ? hex(0xC00000) : hex(0xFF5555))
        }
        if theme.hasSuffix("daltonized") {   // colorblind-friendly: blue / orange instead of green / red
            return .init(background: bg, text: text, dim: dim, accent: hex(0xD97757),
                         added: light ? hex(0x0060B0) : hex(0x5AA8F0), removed: light ? hex(0xC06000) : hex(0xF0A040))
        }
        return .init(background: bg, text: text, dim: dim, accent: hex(0xD97757),
                     added: light ? hex(0x2E8B3A) : hex(0x6CCB6C), removed: light ? hex(0xC0392B) : hex(0xF07070))
    }
}

struct ThemePreview: View {
    let palette: ThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("> fix the login check").foregroundStyle(palette.text)
            Text("⏺ Update(auth.swift)").foregroundStyle(palette.accent)
            Text("- if token < now").foregroundStyle(palette.removed)
            Text("+ if token <= now").foregroundStyle(palette.added)
            Text("  1 file changed").foregroundStyle(palette.dim)
        }
        .font(.system(size: 9, design: .monospaced))
        .padding(8)
        .frame(width: 150, height: 86, alignment: .topLeading)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Skills
struct SkillsPane: View {
    @Environment(Store.self) private var store
    let source: String
    @State private var selected: Core.Skill.ID?
    @State private var showInspector = false

    var body: some View {
        let items = store.skills.filter { $0.source == source }
        List(items, selection: $selected) { s in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("/" + s.name).font(.body.monospaced())
                    if !s.enabled { Text("Plugin off").font(.caption).foregroundStyle(.secondary) }
                }
                Text(s.description).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.vertical, 2)
        }
        .navigationTitle(source)
        .navigationSubtitle("\(items.count) skills")
        .onChange(of: selected) { showInspector = selected != nil }
        .inspector(isPresented: $showInspector) {
            if let s = items.first(where: { $0.id == selected }) {
                ScrollView {
                    Text((try? String(contentsOf: s.url, encoding: .utf8)) ?? "")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .inspectorColumnWidth(min: 280, ideal: 380)
            }
        }
        .toolbar {
            Button("Show SKILL.md", systemImage: "sidebar.trailing") { showInspector.toggle() }
                .disabled(selected == nil)
        }
    }
}
