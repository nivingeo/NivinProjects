import Foundation
import Security

/// One project on PSOhub's Add new line form, with the line IDs it offers.
struct CatalogItem: Hashable {
    var tab: String
    var customer: String
    var project: String
    var lines: [String]
    var tasks: [String] = []
    var role = ""
    /// True once its line IDs were read from PSOhub (even if there are none).
    var read: Bool

    init(tab: String, customer: String, project: String, lines: [String], tasks: [String] = [], role: String = "", read: Bool? = nil) {
        self.tab = tab; self.customer = customer; self.project = project; self.lines = lines
        self.tasks = tasks; self.role = role; self.read = read ?? !lines.isEmpty
    }

    var json: [String: Any] {
        ["tab": tab, "customer": customer, "project": project, "lines": lines, "tasks": tasks, "role": role, "read": read]
    }

    static func from(_ o: [String: Any], tabDefault: String = "Project") -> CatalogItem {
        let lines = o.strings("lines")
        let tab = o.str("tab")
        return CatalogItem(tab: tab.isEmpty ? tabDefault : tab, customer: o.str("customer"), project: o.str("project"),
                           lines: lines, tasks: o.strings("tasks"), role: o.str("role"),
                           read: o["read"] == nil ? !lines.isEmpty : o.bool("read"))
    }

    var key: String { tab + "|" + customer + "|" + project }
}

private let defaults = UserDefaults.standard

/**
 The customers, projects and line IDs PSOhub offers, kept on the phone so the
 pickers open at once and nothing is read twice. A pull reads only what is missing.
 */
/// A line ID found by a search, with the project it belongs to.
struct LineHit: Hashable {
    var item: CatalogItem
    var line: String
}

final class Catalog {
    private(set) var items: [CatalogItem] = []
    private var projectsRead: Set<String>
    private var byKey: [String: CatalogItem] = [:]
    private var projectsBy: [String: [String]] = [:]
    private var customersBy: [String: [String]] = [:]
    private var searchText: [String: String] = [:]

    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("catalog.json")
    }()

    init() {
        projectsRead = Set(defaults.stringArray(forKey: "cat.projects_read") ?? [])
        if let d = try? Data(contentsOf: Catalog.file),
           let a = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] {
            items = a.map { CatalogItem.from($0) }
        }
        reindex()
    }

    /// Forgets every list read from PSOhub, for Reset app.
    func clear() {
        items = []
        projectsRead = []
        reindex()
    }

    private func key(_ tab: String, _ customer: String) -> String { tab + "|" + customer }

    private func markProjectsRead(_ keys: [String], replace: Bool = false) {
        projectsRead = replace ? Set(keys) : projectsRead.union(keys)
        defaults.set(Array(projectsRead), forKey: "cat.projects_read")
    }

    private func reindex() {
        var k: [String: CatalogItem] = [:]
        var pb: [String: [String]] = [:]
        var st: [String: String] = [:]
        for it in items where !it.project.isEmpty {
            if k[it.key] == nil { k[it.key] = it }
            let ck = key(it.tab, it.customer)
            if !(pb[ck] ?? []).contains(it.project) { pb[ck, default: []].append(it.project) }
            st[it.key] = Catalog.searchable(it.customer, it.project, it.tasks.joined(separator: " "), it.role, it.lines.joined(separator: " "))
        }
        byKey = k; projectsBy = pb; searchText = st
        var cb: [String: [String]] = [:]
        for tab in ["Project", "Internal"] {
            let saved = defaults.stringArray(forKey: "cat.customers_" + tab) ?? []
            var seen = Set<String>()
            cb[tab] = (saved + items.filter { $0.tab == tab }.map { $0.customer })
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0).inserted }
        }
        customersBy = cb
    }

    private func store() {
        reindex()
        if let d = try? JSONSerialization.data(withJSONObject: items.map { $0.json }) { try? d.write(to: Catalog.file, options: .atomic) }
        defaults.set(Date().timeIntervalSince1970, forKey: "cat.updated")
    }

    var updatedAt: Date { Date(timeIntervalSince1970: defaults.double(forKey: "cat.updated")) }

    func customerDone(_ tab: String, _ customer: String) -> Bool {
        projectsRead.contains(key(tab, customer)) &&
            items.filter { $0.tab == tab && $0.customer == customer && !$0.project.isEmpty }.allSatisfy { $0.read }
    }

    /// What to ask PSOhub for: only what's missing, or with recheck every project list again.
    func pullArgs(_ tab: String, recheck: Bool = false) -> [String: Any] {
        let custs = customers(tab)
        let done = recheck ? [] : custs.filter { customerDone(tab, $0) }
        var known: [String: Any] = [:]
        for c in custs where !done.contains(c) {
            let read = items.filter { $0.tab == tab && $0.customer == c && !$0.project.isEmpty && $0.read }.map { $0.project }
            if !read.isEmpty { known[c] = read }
        }
        return ["tab": tab, "done": done, "known": known]
    }

    var complete: Bool {
        ["Project", "Internal"].allSatisfy { tab in
            let c = customers(tab)
            return !c.isEmpty && c.allSatisfy { customerDone(tab, $0) }
        }
    }

    /// Saves one tab of a pull. full means PSOhub was read from scratch, so anything it no longer lists is dropped.
    @discardableResult
    func applyPull(_ tab: String, _ result: [String: Any], full: Bool) -> Int {
        let fresh = Catalog.parseJob(result)
        let before = items.filter { $0.tab == tab }.reduce(0) { $0 + $1.lines.count }
        let custs = result.strings("customers")
        let opened = result["projectsOf"] as? [String: Any]
        let clean = !result.bool("stopped") && ((result["skipped"] as? [Any])?.isEmpty ?? true)
        var keep = items
        if let opened {
            for (c, v) in opened {
                let listed = Set(((v as? [Any]) ?? []).compactMap { $0 as? String })
                keep = keep.filter { !($0.tab == tab && $0.customer == c && ($0.project.isEmpty || !listed.contains($0.project))) } +
                    listed.filter { p in !keep.contains { $0.tab == tab && $0.customer == c && $0.project == p } }
                        .map { CatalogItem(tab: tab, customer: c, project: $0, lines: [], read: false) }
            }
        }
        if full && clean && !custs.isEmpty { keep = keep.filter { $0.tab != tab || custs.contains($0.customer) } }
        let keys = Set(fresh.map { $0.key })
        items = keep.filter { !keys.contains($0.key) } + fresh
        if !custs.isEmpty {
            let known = Set(items.filter { $0.tab == tab }.map { $0.customer })
            items += custs.filter { !known.contains($0) }.map { CatalogItem(tab: tab, customer: $0, project: "", lines: [], read: false) }
            defaults.set(custs, forKey: "cat.customers_" + tab)
        }
        let readNow = (opened?.keys.map { key(tab, $0) }) ?? []
        if full && clean { markProjectsRead(projectsRead.filter { !$0.hasPrefix(tab + "|") } + readNow, replace: true) }
        else { markProjectsRead(readNow) }
        store()
        return max(items.filter { $0.tab == tab }.reduce(0) { $0 + $1.lines.count } - before, 0)
    }

    func mergeCustomers(_ tab: String, _ customers: [String]) {
        let known = Set(items.filter { $0.tab == tab }.map { $0.customer })
        items = items.filter { $0.tab != tab || customers.contains($0.customer) || !$0.project.isEmpty } +
            customers.filter { !known.contains($0) }.map { CatalogItem(tab: tab, customer: $0, project: "", lines: []) }
        defaults.set(customers, forKey: "cat.customers_" + tab)
        store()
    }

    func mergeProjects(_ tab: String, _ customer: String, _ projects: [String]) {
        var have: [String: CatalogItem] = [:]
        for it in items where it.tab == tab && it.customer == customer && !it.project.isEmpty { have[it.project] = it }
        items = items.filter { !($0.tab == tab && $0.customer == customer) } +
            projects.map { have[$0] ?? CatalogItem(tab: tab, customer: customer, project: $0, lines: [], read: false) }
        markProjectsRead([key(tab, customer)])
        store()
    }

    func mergeLines(_ tab: String, _ customer: String, _ project: String, _ lines: [String], role: String = "") {
        let old = items.first { $0.tab == tab && $0.customer == customer && $0.project == project }
        let fresh = CatalogItem(tab: tab, customer: customer, project: project, lines: lines, tasks: old?.tasks ?? [],
                                role: role.isEmpty ? (old?.role ?? "") : role, read: true)
        items = items.filter { $0 != old && !($0.tab == tab && $0.customer == customer && $0.project.isEmpty) } + [fresh]
        store()
    }

    func customers(_ tab: String) -> [String] { customersBy[tab] ?? [] }
    func projects(_ tab: String, _ customer: String) -> [String] { projectsBy[key(tab, customer)] ?? [] }
    func item(_ tab: String, _ customer: String, _ project: String) -> CatalogItem? { byKey[tab + "|" + customer + "|" + project] }

    /// Projects whose customer, name or line IDs hold every word of the query.
    func search(_ query: String) -> [CatalogItem] {
        let words = Catalog.searchWords(query)
        return items.filter { it in
            !it.project.isEmpty && (words.isEmpty || (searchText[it.key].map { t in words.allSatisfy { t.contains($0) } } ?? false))
        }
    }

    /// Projects whose customer, project, tasks and role hold every word, and line IDs that do once their own text is added.
    func searchAll(_ query: String) -> (projects: [CatalogItem], lines: [LineHit]) { Catalog.searchAll(items, query) }

    /// Lower case, with a second copy where _ - . / ( ) become spaces, so "yvw" finds "AU_YVW_Professional".
    static func searchable(_ parts: String...) -> String {
        let t = parts.joined(separator: " ").lowercased()
        let spaced = t.replacingOccurrences(of: "[_\\-./()|,:;]+", with: " ", options: .regularExpression)
        return t + " " + spaced
    }

    static func searchWords(_ query: String) -> [String] {
        query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func searchAll(_ items: [CatalogItem], _ query: String) -> (projects: [CatalogItem], lines: [LineHit]) {
        let words = searchWords(query)
        if words.isEmpty { return (items.filter { !$0.project.isEmpty }, []) }
        var projects: [CatalogItem] = []
        var lines: [LineHit] = []
        for it in items where !it.project.isEmpty {
            let head = searchable(it.customer, it.project, it.tasks.joined(separator: " "), it.role)
            if words.allSatisfy({ head.contains($0) }) { projects.append(it); continue }
            for l in it.lines {
                let t = head + " " + searchable(l)
                if words.allSatisfy({ t.contains($0) }) { lines.append(LineHit(item: it, line: l)) }
            }
        }
        // Line IDs that hold a word themselves come first.
        let ranked = lines.enumerated().map { (i, h) -> (Int, Int, LineHit) in
            let t = searchable(h.line); return (words.filter { t.contains($0) }.count, i, h)
        }
        return (projects, ranked.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map { $0.2 })
    }

    var lineCount: Int { items.reduce(0) { $0 + $1.lines.count } }
    var projectCount: Int { items.filter { !$0.project.isEmpty }.count }
    var customerCount: Int { ["Project", "Internal"].reduce(0) { $0 + customers($1).count } }
    var missingCount: Int { ["Project", "Internal"].reduce(0) { n, tab in n + customers(tab).filter { !customerDone(tab, $0) }.count } }

    static func parseJob(_ result: [String: Any]?) -> [CatalogItem] {
        guard let r = result, let a = r["items"] as? [[String: Any]] else { return [] }
        let tab = r.str("tab").isEmpty ? "Project" : r.str("tab")
        return a.map { CatalogItem.from($0, tabDefault: tab) }
    }
}

/// Unsaved hours and new lines, kept on the phone per week until they are saved to PSOhub.
final class Drafts {
    func load(_ week: String?) -> ([PendingLine], [DraftEntry]) {
        guard let week, let o = jsonObject(defaults.string(forKey: "draft|" + week)) else { return ([], []) }
        let lines = ((o["lines"] as? [[String: Any]]) ?? []).map { PendingLine.from($0) }
        let entries = ((o["entries"] as? [[String: Any]]) ?? []).map {
            DraftEntry(line: $0.str("line"), day: $0.int("day"), hours: ($0["hours"] as? Double) ?? ($0["hours"] as? NSNumber)?.doubleValue ?? 0)
        }
        return (lines, entries)
    }

    /// The weeks that have changes kept on the phone.
    func weeks() -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("draft|") }
            .filter { k in
                guard let o = jsonObject(defaults.string(forKey: k)) else { return false }
                return !((o["lines"] as? [Any]) ?? []).isEmpty || !((o["entries"] as? [Any]) ?? []).isEmpty
            }
            .map { String($0.dropFirst(6)) }
    }

    func save(_ week: String?, _ lines: [PendingLine], _ entries: [DraftEntry]) {
        guard let week else { return }
        let k = "draft|" + week
        if lines.isEmpty && entries.isEmpty { defaults.removeObject(forKey: k); return }
        let o: [String: Any] = [
            "lines": lines.map { $0.json },
            "entries": entries.map { ["line": $0.line, "day": $0.day, "hours": $0.hours] },
        ]
        defaults.set(jsonString(o), forKey: k)
    }
}

/// Each entry's start and end time on the phone, and the start and end PSOhub's calendar last showed for it ("p|" keys).
final class TimeLog {
    private func key(_ m: String, _ p: String, _ t: String, _ d: Int) -> String { "time|\(m)|\(p)|\(t)|\(d)" }
    func get(_ m: String, _ p: String, _ t: String, _ d: Int) -> Times? { Times.decode(defaults.string(forKey: key(m, p, t, d))) }
    func put(_ m: String, _ p: String, _ t: String, _ d: Int, _ v: Times?) {
        if let v { defaults.set(v.encode(), forKey: key(m, p, t, d)) } else {
            // An entry with no times left has none in PSOhub to remember either.
            defaults.removeObject(forKey: key(m, p, t, d))
            defaults.removeObject(forKey: "p|" + key(m, p, t, d))
        }
    }
    /// The start and end PSOhub's calendar showed for the entry the last time the app read it.
    func pso(_ m: String, _ p: String, _ t: String, _ d: Int) -> Times? { Times.decode(defaults.string(forKey: "p|" + key(m, p, t, d))) }
    func putPso(_ m: String, _ p: String, _ t: String, _ d: Int, _ v: Times?) {
        if let v { defaults.set(v.encode(), forKey: "p|" + key(m, p, t, d)) } else { defaults.removeObject(forKey: "p|" + key(m, p, t, d)) }
    }
    var useTimes: Bool {
        get { defaults.object(forKey: "time.use") == nil ? true : defaults.bool(forKey: "time.use") }
        set { defaults.set(newValue, forKey: "time.use") }
    }
    var last: Times {
        get { Times.decode(defaults.string(forKey: "time.last")) ?? Times(start: 9 * 60, end: 17 * 60) }
        set { defaults.set(newValue.encode(), forKey: "time.last") }
    }

    /// Work hours officially start at 9:00 AM, so new times start there.
    static let workStart = 9 * 60

    /// New times start at 9:00 AM. They run for `hours` when the entry has hours, else as long as the last entry did.
    func defaultTimes(_ hours: Double) -> Times {
        let start = TimeLog.workStart
        if hours > 0 { return Times(start: start, end: min(start + Int((hours * 60).rounded()), 24 * 60 - 1)) }
        let l = last
        let len = (15...(16 * 60)).contains(l.end - l.start) ? l.end - l.start : 8 * 60
        return Times(start: start, end: min(start + len, 24 * 60 - 1), breakMin: l.breakMin < len ? l.breakMin : 0)
    }
}

/// One meeting put on a week, with its own day, start and end. `target` is its timesheet line,
/// or nil while it waits for the person to choose one; one without a line never goes to PSOhub.
struct MeetEntry: Hashable, Identifiable {
    let key: String
    let title: String
    let day: Int
    let start: Int
    let end: Int
    var target: String?
    var id: String { key }
    var hours: Double { (Double(max(end - start, 0)) / 15).rounded() * 0.25 }

    var json: [String: Any] {
        var o: [String: Any] = ["k": key, "t": title, "d": day, "s": start, "e": end]
        if let target { o["g"] = target }
        return o
    }

    static func from(_ o: [String: Any]) -> MeetEntry {
        let g = o["g"] as? String
        return MeetEntry(key: o["k"] as? String ?? "", title: o["t"] as? String ?? "", day: o["d"] as? Int ?? 0,
                         start: o["s"] as? Int ?? 0, end: o["e"] as? Int ?? 0, target: (g?.isEmpty ?? true) ? nil : g)
    }

    /// Minutes after midnight of a meeting's start and end on its own day; one running past midnight ends at midnight.
    static func clockOf(_ begin: Date, _ end: Date) -> (Int, Int) {
        let c = DateUtil.cal
        let a = c.dateComponents([.hour, .minute], from: begin), b = c.dateComponents([.hour, .minute], from: end)
        let s = (a.hour ?? 0) * 60 + (a.minute ?? 0)
        let e = c.isDate(begin, inSameDayAs: end) ? (b.hour ?? 0) * 60 + (b.minute ?? 0) : 24 * 60
        return (s, max(e, s))
    }
}

/// The meetings put on each week, one entry per meeting.
final class MeetLog {
    func all(_ week: String) -> [MeetEntry] {
        guard let d = defaults.string(forKey: "meetlog|" + week)?.data(using: .utf8),
              let a = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return [] }
        return a.map(MeetEntry.from).sorted { ($0.day, $0.start) < ($1.day, $1.start) }
    }
    private func save(_ week: String, _ list: [MeetEntry]) {
        let d = (try? JSONSerialization.data(withJSONObject: list.map(\.json))) ?? Data("[]".utf8)
        defaults.set(String(data: d, encoding: .utf8), forKey: "meetlog|" + week)
    }
    /// Adds or replaces the entry with the same key.
    func put(_ week: String, _ e: MeetEntry) { save(week, all(week).filter { $0.key != e.key } + [e]) }
    func remove(_ week: String, _ key: String) { save(week, all(week).filter { $0.key != key }) }
}

/**
 Descriptions for each day's entry, kept on the phone by week, line and day. One marked
 as changed goes to PSOhub at the next Save, through PSOhub's own Edit description box.
 */
final class DescLog {
    private func key(_ m: String, _ p: String, _ t: String, _ d: Int) -> String { "\(m)|\(p)|\(t)|\(d)" }
    func get(_ m: String, _ p: String, _ t: String, _ d: Int) -> String? { defaults.string(forKey: "desc.t|" + key(m, p, t, d)) }
    func isDirty(_ m: String, _ p: String, _ t: String, _ d: Int) -> Bool { defaults.bool(forKey: "desc.d|" + key(m, p, t, d)) }
    func put(_ m: String, _ p: String, _ t: String, _ d: Int, _ text: String) {
        let k = key(m, p, t, d)
        // Keep the text from before the first unsaved change, so Undo all can bring it back.
        if !defaults.bool(forKey: "desc.d|" + k), let old = defaults.string(forKey: "desc.t|" + k) { defaults.set(old, forKey: "desc.o|" + k) }
        defaults.set(text.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "desc.t|" + k)
        defaults.set(true, forKey: "desc.d|" + k)
    }
    /// Drops the unsaved change and brings back the text kept before it, if any.
    func revert(_ m: String, _ p: String, _ t: String, _ d: Int) {
        let k = key(m, p, t, d)
        if let old = defaults.string(forKey: "desc.o|" + k) { defaults.set(old, forKey: "desc.t|" + k) } else { defaults.removeObject(forKey: "desc.t|" + k) }
        defaults.removeObject(forKey: "desc.d|" + k)
        defaults.removeObject(forKey: "desc.o|" + k)
    }
    /// Keeps what PSOhub holds as the description, unless the phone has an unsaved change for it. Empty forgets it.
    func fromPso(_ m: String, _ p: String, _ t: String, _ d: Int, _ text: String) {
        if isDirty(m, p, t, d) { return }
        let k = key(m, p, t, d)
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { defaults.removeObject(forKey: "desc.t|" + k) } else { defaults.set(v, forKey: "desc.t|" + k) }
    }
    func sent(_ m: String, _ p: String, _ t: String, _ d: Int) {
        let k = key(m, p, t, d)
        defaults.removeObject(forKey: "desc.d|" + k)
        defaults.removeObject(forKey: "desc.o|" + k)
    }
    func forget(_ m: String, _ p: String, _ t: String, _ d: Int) {
        let k = key(m, p, t, d)
        defaults.removeObject(forKey: "desc.t|" + k)
        defaults.removeObject(forKey: "desc.d|" + k)
        defaults.removeObject(forKey: "desc.o|" + k)
    }
    func move(_ m: String, from fp: String, _ ft: String, to tp: String, _ tt: String, _ d: Int) {
        guard let text = get(m, fp, ft, d) else { return }
        let dirty = isDirty(m, fp, ft, d)
        forget(m, fp, ft, d)
        let k = key(m, tp, tt, d)
        defaults.set(text, forKey: "desc.t|" + k)
        if dirty { defaults.set(true, forKey: "desc.d|" + k) }
    }
    /// Descriptions changed on the phone for the week, as project, task and day.
    func dirty(_ m: String) -> [(String, String, Int)] {
        let prefix = "desc.d|\(m)|"
        return defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }.compactMap { DescLog.split(String($0.dropFirst(prefix.count))) }
    }

    /// "project|task|day" back to its parts; the project may itself hold a bar.
    static func split(_ rest: String) -> (String, String, Int)? {
        guard let bar = rest.lastIndex(of: "|"), let day = Int(rest[rest.index(after: bar)...]) else { return nil }
        let pt = String(rest[..<bar])
        guard let bar2 = pt.lastIndex(of: "|") else { return nil }
        return (String(pt[..<bar2]), String(pt[pt.index(after: bar2)...]), day)
    }
}

/// Small settings kept on the phone.
enum Settings {
    static var email: String {
        get { defaults.string(forKey: "set.email") ?? "" }
        set { defaults.set(newValue, forKey: "set.email") }
    }
    static var useClaude: Bool {
        get { defaults.object(forKey: "set.claude") == nil ? true : defaults.bool(forKey: "set.claude") }
        set { defaults.set(newValue, forKey: "set.claude") }
    }
    static var claudeKey: String? {
        get { Keychain.get("claude") }
        set { Keychain.set(newValue, for: "claude") }
    }
    static var password: String? {
        get { Keychain.get("pw") }
        set { Keychain.set(newValue, for: "pw") }
    }
    static var pullOnSignIn: Bool {
        get { defaults.object(forKey: "set.pull") == nil ? true : defaults.bool(forKey: "set.pull") }
        set { defaults.set(newValue, forKey: "set.pull") }
    }
}

/// Secrets in the iPhone's Keychain, readable only on this device after it is first unlocked.
enum Keychain {
    private static let service = "app.psotime.timesheet"

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

/// Whether PSOhub kept a description, from what its boxes showed when read back.
enum DescCheck {
    static func plain(_ t: String) -> String {
        t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// True when every box read shows `want`; false when one shows something else; nil when none could be read.
    static func kept(_ want: String, _ seen: [String?]) -> Bool? {
        let got = seen.compactMap { $0 }.map(plain)
        if got.isEmpty { return nil }
        return got.allSatisfy { $0 == plain(want) }
    }

    /// What PSOhub shows instead of `want`, for the message.
    static func other(_ want: String, _ seen: [String?]) -> String {
        seen.compactMap { $0 }.map(plain).first { $0 != plain(want) } ?? ""
    }
}

/// Which weeks can still be changed. This week and later weeks can. Last week can until the end of
/// Monday of this week. Every week before that is read only.
enum WeekLock {
    /// Today's date. Tests can set a fixed day here.
    static var clock: () -> Date = { Date() }

    static func locked(_ anyDayOfWeek: Date, today: Date? = nil) -> Bool {
        let now = DateUtil.startOfDay(today ?? clock())
        let thisMon = DateUtil.mondayOf(now)
        let m = DateUtil.mondayOf(anyDayOfWeek)
        let back = DateUtil.daysBetween(m, thisMon)
        if back <= 0 { return false }
        if back == 7 { return DateUtil.daysBetween(thisMon, now) > 0 }
        return true
    }

    static func locked(monday: String?) -> Bool {
        guard let monday, let d = DateUtil.parseDay(monday) else { return false }
        return locked(d)
    }

    /// Why the week can't be changed, for the screen.
    static func reason(_ anyDayOfWeek: Date) -> String {
        let thisMon = DateUtil.mondayOf(DateUtil.startOfDay(clock()))
        if DateUtil.daysBetween(DateUtil.mondayOf(anyDayOfWeek), thisMon) == 7 {
            return "Last week could be changed until the end of Monday \(DateUtil.format(thisMon, "d MMMM")). It's read only now."
        }
        return "Weeks before last week are read only."
    }
}

/// A copy of every week read from PSOhub, kept on the phone for good (until Reset app), so a week shows
/// straight away while PSOhub loads, and still shows when PSOhub can't be reached.
final class WeekStore {
    func put(_ s: PageState) {
        guard let mon = s.weekMonday, s.gridReady, s.fromPhone == 0 else { return }
        defaults.set(jsonString(s.toJson()), forKey: "week.w|" + mon)
        defaults.set(Date().timeIntervalSince1970, forKey: "week.t|" + mon)
    }

    func get(_ monday: String?) -> PageState? {
        guard let monday, let json = defaults.string(forKey: "week.w|" + monday), var s = PageState.parse(json) else { return nil }
        s.fromPhone = max(defaults.double(forKey: "week.t|" + monday), 1)
        return s
    }
}

/// Reset app: removes everything the app keeps on the phone. The app itself stays.
enum Wipe {
    static func everything() {
        if let id = Bundle.main.bundleIdentifier { defaults.removePersistentDomain(forName: id) }
        for k in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: k) }
        defaults.synchronize()
        Keychain.set(nil, for: "pw")
        Keychain.set(nil, for: "claude")
        let fm = FileManager.default
        for dir in [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory, .documentDirectory] {
            guard let url = fm.urls(for: dir, in: .userDomainMask).first,
                  let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { continue }
            for f in items { try? fm.removeItem(at: f) }
        }
        if let items = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) {
            for f in items { try? fm.removeItem(at: f) }
        }
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
    }
}
