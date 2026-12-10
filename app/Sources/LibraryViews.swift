import AppKit
import SwiftUI

// MARK: - Library: search, tags, automatic groups, extracts
struct LibraryPane: View {
    @Environment(Store.self) private var store
    let scope: LibScope
    @State private var extracts = false
    @State private var sort = Sort.relevance
    @State private var selected: String?

    enum Sort: String, CaseIterable { case relevance = "Relevance", matches = "Matches", words = "Word Count", date = "Date" }

    private var m: Library.Model { store.library }

    /// Files + words that the sidebar scope adds (tag keywords, group words).
    private var scoped: (docs: [Int]?, terms: [Set<String>], title: String, group: Library.Group?) {
        switch scope {
        case .tag(let n):
            let t = m.tags.first { $0.def.name == n }
            return (t.map { Array($0.docs.keys) } ?? [], (t?.terms ?? []).map { [$0] }, n, nil)
        case .group(let n):
            let g = m.groups.first { $0.name == n }
            return (g?.docs ?? [], (g?.terms ?? []).map { [$0] }, n, g)
        case .type(let t):
            return (m.types[t] ?? [], [], t.capitalized, nil)
        default: return (nil, [], "All Texts", nil)
        }
    }

    private var query: Library.Model.Query { Library.Model.parseQuery(store.libQuery) }

    private var hits: [Library.Model.Hit] {
        let s = scoped, q = query
        let h = m.search(q, scopeDocs: s.docs, scopeTerms: s.terms, extracts: extracts)
        let docs = m.index.docs
        func words(_ x: Library.Model.Hit) -> Int { x.sentence.map { docs[x.doc].sentences[$0].terms.values.reduce(0, +) } ?? docs[x.doc].words }
        switch sort {
        case .relevance where h.allSatisfy({ $0.score == 0 }), .date: return h.sorted { docs[$0.doc].modified > docs[$1.doc].modified }
        case .relevance: return h.sorted { $0.score > $1.score }
        case .matches: return h.sorted { ($0.matches, $0.score) > ($1.matches, $1.score) }
        case .words: return h.sorted { words($0) > words($1) }
        }
    }

    /// Words to bold in extracts.
    private var stems: [String] {
        let q = query
        return (q.raw.isEmpty ? scoped.terms.flatMap { $0 } : q.raw + q.terms.flatMap { $0 })
            .map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    }

    var body: some View {
        @Bindable var store = store
        let s = scoped, list = hits
        Group {
            if m.index.docs.isEmpty {
                ContentUnavailableView {
                    Label(store.scanning ? "Scanning…" : "No Scan Yet", systemImage: "books.vertical")
                } description: {
                    Text("Scan reads memories, HANDOFF files and (if on) chats, and finds shared words. Files are never changed.")
                } actions: {
                    Button("Scan") { store.scanLibrary() }.glassButton().disabled(store.scanning)
                }
            } else if list.isEmpty {
                ContentUnavailableView.search(text: store.libQuery)
            } else {
                List(list, selection: $selected) { h in
                    HitRow(hit: h, model: m, stems: stems, terms: query.terms.isEmpty ? s.terms : query.terms, phrases: query.phrases)
                        .contextMenu { fileActions(m.index.docs[h.doc]) }
                }
            }
        }
        .searchable(text: $store.libQuery, prompt: "Words, \"exact phrase\", tag:name")
        .navigationTitle(s.title)
        .navigationSubtitle(subtitle(list.count))
        .inspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            // Stable container with a fixed width range: content loading later must not change
            // the column's minimum size (that caused an AppKit layout-loop crash).
            Group {
                if let h = list.first(where: { $0.id == selected }) {
                    DocInspector(doc: h.doc, sentence: h.sentence, stems: stems).id(h.id)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .inspectorColumnWidth(min: 300, ideal: 400, max: 600)
        }
        .toolbar {
            ToolbarItemGroup {
                Picker("Show", selection: $extracts) {
                    Text("Files").tag(false)
                    Text("Extracts").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Files = whole files. Extracts = single sentences that hold the words.")
                Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }
                    .fixedSize()
                if let g = s.group {
                    Button("Make Tag", systemImage: "tag") { store.makeTag(g) }
                        .help("Add “\(g.terms.first ?? g.name): \(g.terms.joined(separator: ", "))” to tags.md")
                }
                ScanMenu()
            }
        }
    }

    private func subtitle(_ n: Int) -> String {
        var t = "\(n) \(extracts ? "extracts" : "files")"
        if let d = m.index.lastScan { t += " · scanned \(d.formatted(date: .abbreviated, time: .shortened))" }
        return t
    }

    @ViewBuilder private func fileActions(_ d: Library.Doc) -> some View {
        Button("Copy Path") { copyPath(d) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.url]) }
    }
}

func copyPath(_ d: Library.Doc) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString("@" + d.path, forType: .string)
}

/// Scan button; its menu holds the options (chats on/off, edit tags.md).
struct ScanMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        Menu {
            Toggle("Include Chats", isOn: $store.includeChats)
            Divider()
            Button("Edit tags.md…") {
                if !Core.fm.fileExists(atPath: Library.tagsURL.path) {
                    try? "# Tags: one per line, \"name: keyword, keyword\"\n".write(to: Library.tagsURL, atomically: true, encoding: .utf8)
                }
                NSWorkspace.shared.open(Library.tagsURL)
            }
        } label: {
            Label(store.scanning ? "Scanning…" : "Scan", systemImage: "arrow.triangle.2.circlepath")
        } primaryAction: {
            store.scanLibrary()
        }
        .disabled(store.scanning)
        .help("Re-read changed files, find shared words, update tags and groups. Chats change daily and die after cleanupPeriodDays.")
    }
}

struct HitRow: View {
    let hit: Library.Model.Hit
    let model: Library.Model
    let stems: [String]
    let terms: [Set<String>]
    let phrases: [String]

    var body: some View {
        let d = model.index.docs[hit.doc]
        let si = hit.sentence ?? model.bestSentence(hit.doc, terms, phrases)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(d.title, systemImage: icon(d.kind)).lineLimit(1)
                Spacer()
                if hit.matches > 0 { Text("\(hit.matches)×").monospacedDigit().foregroundStyle(.secondary) }
            }
            if let si {
                let s = d.sentences[si]
                if hit.sentence != nil, !d.sections[s.section].isEmpty {
                    Text(d.sections[s.section]).font(.caption).foregroundStyle(.secondary)
                }
                Text(highlight(s.text, stems)).font(.callout).lineLimit(hit.sentence == nil ? 2 : 4)
            }
            Text("\(d.project) · \(d.kind.rawValue)\(d.type.map { " · " + $0 } ?? "") · \(d.words) words · \(d.modified.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

func icon(_ k: Library.Kind) -> String {
    switch k { case .memory: "doc.text"; case .handoff: "arrow.right.doc.on.clipboard"; case .chat: "bubble.left.and.bubble.right" }
}

/// Bold the words that match (same start, so "filosofie" also lights up for "filosofia").
func highlight(_ text: String, _ stems: [String]) -> AttributedString {
    var a = AttributedString(text)
    guard !stems.isEmpty else { return a }
    let keys = stems.map { $0.count >= 5 ? String($0.prefix($0.count - 2)) : $0 }
    let phrases = keys.filter { $0.contains(" ") }
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    guard folded.count == text.count else { return a }  // folding changed length: skip bold rather than misplace it
    func bold(_ r: Range<String.Index>) {
        let lo = text.distance(from: text.startIndex, to: r.lowerBound), n = text.distance(from: r.lowerBound, to: r.upperBound)
        let s = a.index(a.startIndex, offsetByCharacters: lo), e = a.index(s, offsetByCharacters: n)
        a[s..<e].inlinePresentationIntent = .stronglyEmphasized
    }
    text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, r, _, _ in
        let lo = text.distance(from: text.startIndex, to: r.lowerBound), n = text.distance(from: r.lowerBound, to: r.upperBound)
        let f = folded.index(folded.startIndex, offsetBy: lo), w = String(folded[f..<folded.index(f, offsetBy: n)])
        if keys.contains(where: { !$0.contains(" ") && ($0.count < 5 ? w == $0 : w.hasPrefix($0)) }) { bold(r) }
    }
    for p in phrases {
        var from = folded.startIndex
        while let r = folded.range(of: p, range: from..<folded.endIndex) {
            let lo = folded.distance(from: folded.startIndex, to: r.lowerBound), n = folded.distance(from: r.lowerBound, to: r.upperBound)
            let s = text.index(text.startIndex, offsetBy: lo)
            bold(s..<text.index(s, offsetBy: n)); from = r.upperBound
        }
    }
    return a
}

// MARK: - Inspector: the paragraph around an extract + similar files + similar sections
struct DocInspector: View {
    @Environment(Store.self) private var store
    let doc: Int
    let sentence: Int?
    let stems: [String]
    @State private var related: [(Int, Double)] = []
    @State private var sections: [(own: Int, match: Library.Model.SectionRef)] = []

    var body: some View {
        let m = store.library, d = m.index.docs[doc]
        Form {
            Section {
                LabeledContent("Project", value: d.project)
                LabeledContent("Type", value: d.kind.rawValue)
                if let t = d.type { LabeledContent("Memory type", value: t) }
                LabeledContent("Words", value: "\(d.words)")
                HStack {
                    if d.kind == .memory {
                        Button("Open in Memories") { store.selection = [.file(d.url)] }
                    } else {
                        Button("Open") { NSWorkspace.shared.open(d.url) }
                    }
                    Button("Copy Path") { copyPath(d) }
                    Button("Show in Finder") { store.showInFinder([d.url]) }
                }
            } header: { Text(d.title).lineLimit(2) } footer: { Text(Core.tilde(d.url)).lineLimit(3).textSelection(.enabled) }

            if let sentence {
                let s = d.sentences[sentence]
                Section(d.sections[s.section].isEmpty ? "Paragraph" : d.sections[s.section]) {
                    Text(highlight(d.sentences.filter { $0.paragraph == s.paragraph }.map(\.text).joined(separator: " "), stems))
                        .textSelection(.enabled)
                }
            }
            Section("Similar Files") {
                if related.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(related, id: \.0) { r in
                    LabeledContent { Text(r.1, format: .percent.precision(.fractionLength(0))) } label: {
                        Label(m.index.docs[r.0].title, systemImage: icon(m.index.docs[r.0].kind)).lineLimit(1)
                        Text(m.index.docs[r.0].project).lineLimit(1)
                    }
                }
            }
            Section {
                if sections.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(sections, id: \.own) { s in
                    let o = m.index.docs[s.match.doc]
                    LabeledContent { Text(s.match.score, format: .percent.precision(.fractionLength(0))) } label: {
                        Text(d.sections[s.own].isEmpty ? "(start)" : d.sections[s.own]).lineLimit(2)
                        Text("≈ \(o.title) › \(o.sections[s.match.section].isEmpty ? "(start)" : o.sections[s.match.section])").lineLimit(2)
                    }
                }
            } header: { Text("Similar Sections") } footer: {
                Text("Share of weighted words in common (cosine similarity).").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            related = m.related(doc)
            sections = m.similarSections(doc)
        }
    }
}

// MARK: - Words: every word of all texts, sortable by count / files
struct WordsPane: View {
    @Environment(Store.self) private var store
    @State private var order = [KeyPathComparator(\Library.Word.count, order: .reverse)]
    @State private var selected: Set<String> = []

    var body: some View {
        let words = store.library.words.sorted(using: order)
        Table(words, selection: $selected, sortOrder: $order) {
            TableColumn("Word", value: \.term)
            TableColumn("Count", value: \.count) { Text("\($0.count)").monospacedDigit() }
            TableColumn("Files", value: \.files) { Text("\($0.files)").monospacedDigit() }
        }
        .contextMenu(forSelectionType: String.self) { sel in
            Button("Search") { search(sel) }
        } primaryAction: { search($0) }
        .navigationTitle("Words")
        .navigationSubtitle("\(words.count) words · base forms, without common words · double-click to search")
        .toolbar { ScanMenu() }
    }

    private func search(_ sel: Set<String>) {
        guard !sel.isEmpty else { return }
        store.libQuery = sel.sorted().joined(separator: " ")
        store.selection = [.library(.all)]
    }
}
