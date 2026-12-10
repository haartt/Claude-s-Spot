import Foundation
import NaturalLanguage

/// Library: groups knowledge from memories, HANDOFF files and (optionally) chats by shared words.
/// Method = TF-IDF: a word counts more the more often it repeats in a text and the rarer it is in all texts.
/// Similar texts = texts whose word weights point the same way (cosine similarity).
/// Everything runs on this Mac (Apple NaturalLanguage). Reads files, never changes them.
/// Writes only ~/.claude/library-index.json and appends to tags.md (Make Tag).
enum Library {
    static let indexURL = Core.claude.appendingPathComponent("library-index.json")
    static let tagsURL = Core.spot.appendingPathComponent("tags.md")
    /// Bump when Doc gains fields: an older saved index is then re-read in full.
    static let version = 2
    /// Memory types of Claude Code, in sidebar order.
    static let memoryTypes = ["user", "feedback", "project", "reference"]

    // MARK: stored index (what a scan reads from disk)
    enum Kind: String, Codable, Sendable { case memory = "Memory", handoff = "Handoff", chat = "Chat" }

    struct Sentence: Codable, Sendable {
        let text: String
        let section: Int          // index into Doc.sections
        let paragraph: Int
        let terms: [String: Int]  // normalized word → count
    }

    struct Doc: Codable, Identifiable, Sendable {
        let path: String
        let kind: Kind
        let project: String
        let title: String
        let modified: Date
        let sections: [String]    // headings ("" = text before the first heading)
        let sentences: [Sentence]
        var type: String? = nil   // memory type from frontmatter
        var tags: [String]? = nil // tags from frontmatter
        var id: String { path }
        var url: URL { URL(fileURLWithPath: path) }
        var words: Int { sentences.reduce(0) { $0 + $1.terms.values.reduce(0, +) } }
    }

    struct Index: Codable, Sendable {
        var docs: [Doc] = []
        var projectPaths: [String: String] = [:]  // ~/.claude/projects folder → real project folder (kept when chats die)
        var lastScan: Date?
        var version: Int?
    }

    static func load() -> Index {
        guard let d = Core.fm.contents(atPath: indexURL.path) else { return Index() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(Index.self, from: d)) ?? Index()
    }

    static func save(_ i: Index) throws {
        try Core.checkInside(indexURL)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(i).write(to: indexURL, options: .atomic)
    }

    // MARK: scan
    /// Incremental: files with unchanged modification date keep their old entry.
    static func scan(includeChats: Bool) throws -> Index {
        var idx = load()
        if idx.version != version { idx.docs = [] }  // old format → read every file again
        idx.version = version
        let old = Dictionary(idx.docs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [(url: URL, kind: Kind, project: String, backup: Bool)] = []

        for p in Core.listMemories() {
            for f in p.files { found.append((f.url, .memory, p.name, false)) }
            for f in p.backups { found.append((f.url, .memory, p.name, true)) }
        }
        let dirs = (try? Core.fm.contentsOfDirectory(at: Core.projects, includingPropertiesForKeys: nil)) ?? []
        for d in dirs {
            let name = Core.projectName(d.lastPathComponent)
            let chats = ((try? Core.fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "jsonl" }
            if idx.projectPaths[d.lastPathComponent] == nil, let cwd = chats.lazy.compactMap(projectFolder).first {
                idx.projectPaths[d.lastPathComponent] = cwd
            }
            if let folder = idx.projectPaths[d.lastPathComponent] {
                let files = (try? Core.fm.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []
                for f in files where f.lastPathComponent.hasPrefix("HANDOFF") && f.pathExtension == "md" {
                    found.append((f, .handoff, name, false))
                }
            }
            if includeChats { for c in chats { found.append((c, .chat, name, false)) } }
        }

        var docs: [Doc] = []
        var seen = Set<String>()
        for f in found where seen.insert(f.url.path).inserted {
            let mod = (try? f.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if let o = old[f.url.path], o.modified == mod { docs.append(o); continue }
            let title = f.backup ? "backup/" + f.url.lastPathComponent : f.url.lastPathComponent
            if f.kind == .chat {
                if let d = readChat(f.url, project: f.project, modified: mod) { docs.append(d) }
            } else if let text = try? String(contentsOf: f.url, encoding: .utf8) {
                docs.append(parse(text, path: f.url.path, kind: f.kind, project: f.project, title: title, modified: mod))
            }
        }
        idx.docs = docs.sorted { ($0.project, $0.title) < ($1.project, $1.title) }
        idx.lastScan = Date()
        try save(idx)
        return idx
    }

    /// Real project folder = "cwd" written in the first lines of a chat file.
    static func projectFolder(_ chat: URL) -> String? {
        guard let h = FileHandle(forReadingAtPath: chat.path) else { return nil }
        defer { try? h.close() }
        let head = String(decoding: h.readData(ofLength: 200_000), as: UTF8.self)
        guard let r = head.range(of: #""cwd":"((?:[^"\\]|\\.)*)""#, options: .regularExpression) else { return nil }
        let raw = head[r].dropFirst(7).dropLast()
        return raw.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Only typed text of the user and Claude: no tool output, no system tags, no subagents.
    static func readChat(_ u: URL, project: String, modified: Date) -> Doc? {
        guard let data = Core.fm.contents(atPath: u.path) else { return nil }
        var md = "", first = ""
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard line.contains(#""type":"user""#) || line.contains(#""type":"assistant""#),
                  let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["isSidechain"] as? Bool != true, o["isMeta"] as? Bool != true,
                  let msg = o["message"] as? [String: Any] else { continue }
            let who = (o["type"] as? String) == "user" ? "You" : "Claude"
            var parts: [String] = []
            if let s = msg["content"] as? String { parts = [s] }
            for b in msg["content"] as? [[String: Any]] ?? [] where b["type"] as? String == "text" {
                if let t = b["text"] as? String { parts.append(t) }
            }
            let text = parts.filter { !$0.hasPrefix("<") }.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if first.isEmpty, who == "You" { first = text }
            md += "## \(who)\n\(text)\n\n"
        }
        guard !md.isEmpty else { return nil }
        var title = first.components(separatedBy: .newlines).first ?? ""
        if title.count > 60 { title = title.prefix(60) + "…" }
        let date = modified.formatted(date: .numeric, time: .omitted)
        return parse(md, path: u.path, kind: .chat, project: project, title: "\(date) · \(title.isEmpty ? "Chat" : title)", modified: modified)
    }

    // MARK: split + normalize
    /// file → sections (# headings) → paragraphs (blank lines, list items) → sentences.
    static func parse(_ text: String, path: String, kind: Kind, project: String, title: String, modified: Date) -> Doc {
        let meta = Core.frontmatter(text)
        var body = text
        if body.hasPrefix("---\n"), let end = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 4)..<body.endIndex) {
            body = String(body[end.upperBound...])  // drop frontmatter
        }
        var sections = [""], paragraphs: [(Int, String)] = [], cur = "", inCode = false
        func flush() {
            let p = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty { paragraphs.append((sections.count - 1, p)) }
            cur = ""
        }
        for line in body.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { inCode.toggle(); continue }
            if inCode { continue }  // code blocks are not prose
            if t.hasPrefix("#") {
                flush(); sections.append(t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)); continue
            }
            if t.isEmpty || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("|") || t.first?.isNumber == true && t.contains(". ") {
                flush()
            }
            if !t.isEmpty, !t.allSatisfy({ "|-: ".contains($0) }) { cur += (cur.isEmpty ? "" : " ") + clean(t) }
        }
        flush()

        let lang = language(body)
        var sentences: [Sentence] = []
        for (pi, (si, p)) in paragraphs.enumerated() {
            let tok = NLTokenizer(unit: .sentence); tok.string = p
            tok.enumerateTokens(in: p.startIndex..<p.endIndex) { r, _ in
                let s = p[r].trimmingCharacters(in: .whitespacesAndNewlines)
                let terms = Self.terms(s, lang)
                if !terms.isEmpty { sentences.append(Sentence(text: s, section: si, paragraph: pi, terms: terms)) }
                return true
            }
        }
        return Doc(path: path, kind: kind, project: project, title: title, modified: modified, sections: sections, sentences: sentences,
                   type: meta.type.isEmpty ? nil : meta.type, tags: meta.tags.isEmpty ? nil : meta.tags)
    }

    /// Strip markdown marks so extracts read as plain sentences.
    static func clean(_ s: String) -> String {
        var t = s
        for p in ["- [ ] ", "- [x] ", "- ", "* ", "> "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)); break }
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)  // [text](link)
        t = t.replacingOccurrences(of: #"\[\[([^\]]*)\]\]"#, with: "$1", options: .regularExpression)       // [[link]]
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return t.replacingOccurrences(of: "|", with: " · ").trimmingCharacters(in: .whitespaces)
    }

    static func language(_ text: String) -> NLLanguage {
        let r = NLLanguageRecognizer(); r.languageConstraints = [.italian, .english]
        r.processString(String(text.prefix(4000)))
        return r.dominantLanguage ?? .english
    }

    /// Words → base form ("filosofie" → "filosofia", "running" → "run"), lowercase, no accents, no stopwords.
    static func terms(_ s: String, _ lang: NLLanguage) -> [String: Int] {
        var out: [String: Int] = [:]
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = s
        tagger.setLanguage(lang, range: s.startIndex..<s.endIndex)
        tagger.enumerateTags(in: s.startIndex..<s.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitPunctuation, .omitWhitespace, .omitOther]) { tag, r in
            if let w = norm(tag?.rawValue ?? String(s[r])) { out[w, default: 0] += 1 }
            return true
        }
        return out
    }

    static func norm(_ w: String) -> String? {
        let f = w.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard f.count >= 3, f.first?.isLetter == true, !stop.contains(f) else { return nil }
        return f
    }

    /// Query word → same base form as the index (no sentence context, so also keep the raw word).
    static func queryTerms(_ w: String) -> Set<String> {
        var s = Set(terms(w, language(w)).keys)
        if let n = norm(w) { s.insert(n) }
        return s
    }

    static let stop: Set<String> = Set("""
    the and for are but not you your all any can had has have was were will with this that these those from they them their \
    there then than what when where which who why how its into out our ours also just only very more most some such each other \
    about over after before under again been being does did doing would could should here off one two use used using via per \
    get got let lets yes now new non too way may might must shall onto upon both few own same lot like make made done \
    che chi cui non per con del della delle dei degli dal dalla dai dalle nel nella nei nelle sul sulla sui sulle tra fra \
    una uno gli lei lui loro noi voi mio mia tuo tua suo sua nostro vostro questo questa questi queste quello quella quelli \
    sono sei siamo siete era erano essere avere ho hai abbiamo hanno aveva come anche ancora piu meno molto poco tutto tutti \
    tutte gia sempre mai dove quando perche cosa qui qua poi pero quindi oppure ogni altro altra altri altre stesso fare \
    fatto puo possono deve devono solo cosi bene essere stare stato stata
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    // MARK: tags.md — one line per tag: "philosophy: kant, ethics, ontologia"
    struct TagDef: Hashable, Sendable { let name: String; let keywords: [String] }

    static func readTags() -> [TagDef] {
        guard let text = try? String(contentsOf: tagsURL, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines).compactMap { raw in
            var l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("- ") { l = String(l.dropFirst(2)) }
            guard !l.hasPrefix("#"), let c = l.firstIndex(of: ":") else { return nil }
            let name = l[..<c].trimmingCharacters(in: .whitespaces)
            let kw = l[l.index(after: c)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return name.isEmpty || kw.isEmpty ? nil : TagDef(name: name, keywords: kw)
        }
    }

    static func appendTag(_ t: TagDef) throws {
        try Core.checkInside(tagsURL, Core.spot)
        let line = "\(t.name): \(t.keywords.joined(separator: ", "))\n"
        if let h = FileHandle(forWritingAtPath: tagsURL.path) {
            defer { try? h.close() }
            h.seekToEndOfFile()
            let end = (try? String(contentsOf: tagsURL, encoding: .utf8))?.hasSuffix("\n") ?? true
            h.write(Data(((end ? "" : "\n") + line).utf8))
        } else {
            try line.write(to: tagsURL, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Model: everything computed from the index (weights, tags, groups, similar texts)
extension Library {
    typealias Vec = [String: Double]

    struct Group: Identifiable, Sendable { let name: String; let terms: [String]; let docs: [Int]; var id: String { name } }
    struct Tag: Identifiable, Sendable { let def: TagDef; let terms: Set<String>; var docs: [Int: Double]; var id: String { def.name } }
    struct Word: Identifiable, Sendable { let term: String; let count: Int; let files: Int; var id: String { term } }

    struct Model: Sendable {
        var index = Index()
        var idf: [String: Double] = [:]
        var docVecs: [Vec] = []
        var tags: [Tag] = []
        var groups: [Group] = []
        var words: [Word] = []
        var types: [String: [Int]] = [:]   // memory type → files

        init() {}

        init(_ i: Index, tagDefs: [TagDef]) {
            index = i
            let n = Double(max(i.docs.count, 1))
            var df: [String: Int] = [:], total: [String: Int] = [:]
            for d in i.docs {
                var tf: [String: Int] = [:]
                for s in d.sentences { for (t, c) in s.terms { tf[t, default: 0] += c } }
                for (t, c) in tf { df[t, default: 0] += 1; total[t, default: 0] += c }
            }
            idf = df.mapValues { log(n / Double($0)) + 1 }
            docVecs = i.docs.map { weigh($0.sentences.map(\.terms)) }
            words = total.map { Word(term: $0.key, count: $0.value, files: df[$0.key] ?? 0) }
                .sorted { ($0.count, $1.term) > ($1.count, $0.term) }
            tags = tagDefs.map { def in
                let ts = Set(def.keywords.flatMap { k in k.split(separator: " ").count > 1 ? [] : Array(queryTerms(k)) })
                let phrases = def.keywords.filter { $0.contains(" ") }.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
                var docs: [Int: Double] = [:]
                for (di, d) in i.docs.enumerated() {
                    let hits = ts.filter { docVecs[di][$0] != nil }
                    let raw = hits.reduce(0) { a, t in a + d.sentences.reduce(0) { $0 + ($1.terms[t] ?? 0) } }
                    let ph = phrases.filter { p in d.sentences.contains { $0.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(p) } }
                    // tagged: 2+ different keywords, or one keyword repeated 3+ times, or a keyword phrase
                    if hits.count >= 2 || raw >= 3 || !ph.isEmpty {
                        docs[di] = hits.reduce(Double(ph.count)) { $0 + (docVecs[di][$1] ?? 0) }
                    }
                }
                return Tag(def: def, terms: ts, docs: docs)
            }
            // `tags:` in a file's frontmatter: joins the tags.md tag of that name, or makes a new tag.
            var byName = Dictionary(tags.indices.map { (tags[$0].def.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            for (di, d) in i.docs.enumerated() {
                for n in d.tags ?? [] {
                    if let ti = byName[n.lowercased()] { tags[ti].docs[di, default: 0] += 10; continue }
                    byName[n.lowercased()] = tags.count
                    tags.append(Tag(def: TagDef(name: n, keywords: []), terms: [], docs: [di: 10]))
                }
            }
            for (di, d) in i.docs.enumerated() { if let t = d.type { types[t, default: []].append(di) } }
            groups = cluster()
        }

        func weigh(_ bags: [[String: Int]]) -> Vec {
            var v: Vec = [:]
            for b in bags { for (t, c) in b { v[t, default: 0] += Double(c) } }
            for (t, c) in v { v[t] = (1 + log(c)) * (idf[t] ?? 1) }
            return v
        }

        static func cosine(_ a: Vec, _ b: Vec) -> Double {
            let (s, l) = a.count < b.count ? (a, b) : (b, a)
            var dot = 0.0
            for (t, x) in s { if let y = l[t] { dot += x * y } }
            let na = a.values.reduce(0) { $0 + $1 * $1 }.squareRoot(), nb = b.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return na == 0 || nb == 0 ? 0 : dot / (na * nb)
        }

        /// Automatic groups: k-means on file word weights, each group named by its 3 strongest words.
        func cluster() -> [Group] {
            let ids = index.docs.indices.filter { !docVecs[$0].isEmpty && index.docs[$0].kind != .chat }  // chats: too long + noisy
            guard ids.count >= 4 else { return [] }
            let k = max(2, Int(Double(ids.count / 2).squareRoot().rounded()))
            var centers = [docVecs[ids[0]]]  // farthest-point start → same groups on every scan
            while centers.count < k {
                guard let far = ids.max(by: { a, b in
                    centers.map { Self.cosine($0, docVecs[a]) }.max()! > centers.map { Self.cosine($0, docVecs[b]) }.max()!
                }) else { break }
                centers.append(docVecs[far])
            }
            var assign = [Int](repeating: 0, count: ids.count)
            for _ in 0..<12 {
                assign = ids.map { d in centers.indices.max { Self.cosine(centers[$0], docVecs[d]) < Self.cosine(centers[$1], docVecs[d]) }! }
                centers = centers.indices.map { c in
                    var v: Vec = [:]
                    for (j, d) in ids.enumerated() where assign[j] == c { for (t, x) in docVecs[d] { v[t, default: 0] += x } }
                    return v
                }
            }
            return centers.indices.compactMap { c in
                let docs = ids.indices.filter { assign[$0] == c }.map { ids[$0] }
                guard docs.count >= 2 else { return nil }
                let df = Dictionary(grouping: docs.flatMap { docVecs[$0].keys }, by: { $0 }).mapValues(\.count)
                // name words: common inside the group, rare outside it (share in group ÷ share in all files)
                let n = Double(ids.count), g = Double(docs.count)
                let top = centers[c].compactMap { t, w -> (String, Double)? in
                    let inG = Double(df[t] ?? 0), all = n / exp((idf[t] ?? 1) - 1)  // idf → number of files with t
                    guard inG * 3 >= g || docs.count <= 3 else { return nil }
                    return (t, w / g * (inG / g) / (all / n))
                }.sorted { $0.1 > $1.1 }.prefix(8).map(\.0)
                guard !top.isEmpty else { return nil }
                return Group(name: top.prefix(3).joined(separator: " · "), terms: top, docs: docs)
            }
        }

        // MARK: similar files + sections
        func related(_ di: Int, limit: Int = 5) -> [(Int, Double)] {
            index.docs.indices.filter { $0 != di }
                .map { ($0, Self.cosine(docVecs[di], docVecs[$0])) }
                .filter { $0.1 >= 0.15 }.sorted { $0.1 > $1.1 }.prefix(limit).map { $0 }
        }

        struct SectionRef: Identifiable { let doc: Int; let section: Int; let score: Double; var id: String { "\(doc)-\(section)" } }

        /// For each section of a file: the most similar section in any other file.
        func similarSections(_ di: Int) -> [(own: Int, match: SectionRef)] {
            func vecs(_ d: Int) -> [Int: Vec] {
                Dictionary(grouping: index.docs[d].sentences, by: \.section).mapValues { weigh($0.map(\.terms)) }
            }
            let mine = vecs(di)
            let others = index.docs.indices.filter { $0 != di && index.docs[$0].kind != .chat }.map { ($0, vecs($0)) }
            return mine.keys.sorted().compactMap { s in
                guard (mine[s]?.count ?? 0) >= 4 else { return nil }  // too short to compare
                var best: SectionRef?
                for (d, secs) in others { for (o, v) in secs where v.count >= 4 {
                    let c = Self.cosine(mine[s]!, v)
                    if c > (best?.score ?? 0.2) { best = SectionRef(doc: d, section: o, score: c) }
                } }
                return best.map { (s, $0) }
            }
        }

        // MARK: search
        struct Query {
            var terms: [Set<String>] = []  // one set of forms per typed word
            var phrases: [String] = []
            var tag: String?
            var raw: [String] = []         // words to bold in extracts
            var isEmpty: Bool { terms.isEmpty && phrases.isEmpty && tag == nil }
        }

        static func parseQuery(_ q: String) -> Query {
            var out = Query(), s = q
            while let r = s.range(of: #""[^"]+""#, options: .regularExpression) {
                let p = String(s[r].dropFirst().dropLast())
                out.phrases.append(p.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)); out.raw.append(p)
                s.removeSubrange(r)
            }
            for w in s.split(separator: " ").map(String.init) {
                if w.lowercased().hasPrefix("tag:") { out.tag = String(w.dropFirst(4)); continue }
                let t = queryTerms(w)
                if !t.isEmpty { out.terms.append(t); out.raw.append(w) }
            }
            return out
        }

        struct Hit: Identifiable {
            let doc: Int
            let sentence: Int?   // nil = whole file
            let score: Double
            let matches: Int
            var id: String { "\(doc)-\(sentence ?? -1)" }
        }

        func sentenceScore(_ s: Sentence, _ terms: [Set<String>], _ phrases: [String]) -> (Double, Int) {
            var sc = 0.0, m = 0
            for forms in terms {
                let hit = forms.compactMap { f in s.terms[f].map { (f, $0) } }.max { $0.1 < $1.1 }
                if let (f, c) = hit { sc += Double(c) * (idf[f] ?? 1); m += c }
            }
            if !phrases.isEmpty {
                let t = s.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                for p in phrases where t.contains(p) { sc += 5; m += 1 }
            }
            return (sc, m)
        }

        /// docs = files allowed by the sidebar scope (all / tag / group). Extra terms come from the scope (tag keywords).
        func search(_ q: Query, scopeDocs: [Int]?, scopeTerms: [Set<String>], extracts: Bool) -> [Hit] {
            var allowed = scopeDocs.map(Set.init)
            if let t = q.tag, let tag = tags.first(where: { $0.def.name.lowercased() == t.lowercased() }) {
                allowed = (allowed ?? Set(tag.docs.keys)).intersection(tag.docs.keys)
            }
            let terms = q.terms.isEmpty ? scopeTerms : q.terms
            let need = q.terms.count + q.phrases.count
            var out: [Hit] = []
            for (di, d) in index.docs.enumerated() where allowed?.contains(di) ?? true {
                if terms.isEmpty && q.phrases.isEmpty {
                    if !extracts { out.append(Hit(doc: di, sentence: nil, score: 0, matches: 0)) }
                    continue
                }
                var docScore = 0.0, docM = 0, found = Set<Int>()
                for (si, s) in d.sentences.enumerated() {
                    let (sc, m) = sentenceScore(s, terms, q.phrases)
                    guard m > 0 else { continue }
                    docScore += sc; docM += m
                    for (k, forms) in q.terms.enumerated() where forms.contains(where: { s.terms[$0] != nil }) { found.insert(k) }
                    for (k, p) in q.phrases.enumerated() where s.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(p) {
                        found.insert(q.terms.count + k)
                    }
                    if extracts { out.append(Hit(doc: di, sentence: si, score: sc, matches: m)) }
                }
                if !extracts, docM > 0 {
                    // files holding ALL typed words first, then by weight per length
                    let cover = need == 0 ? 1 : Double(found.count) / Double(need)
                    out.append(Hit(doc: di, sentence: nil, score: cover * cover * docScore / log(Double(d.words) + 10), matches: docM))
                }
            }
            return out
        }

        /// Best sentence of a file for the current words (shown under the file name).
        func bestSentence(_ di: Int, _ terms: [Set<String>], _ phrases: [String]) -> Int? {
            let ss = index.docs[di].sentences
            guard !terms.isEmpty || !phrases.isEmpty else { return ss.isEmpty ? nil : 0 }
            return ss.indices.map { ($0, sentenceScore(ss[$0], terms, phrases).0) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
        }
    }
}
