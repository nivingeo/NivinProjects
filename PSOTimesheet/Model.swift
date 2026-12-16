import Foundation

/// One day box on a timesheet line.
struct DayCell: Hashable {
    var value: String
    var locked: Bool
    var desc: String = ""
    var hours: Double { parseHours(value) ?? 0 }
}

/// One project/task line in the week grid. Lines added on the phone only have negative rows.
struct Line: Hashable, Identifiable {
    var row: Int
    var task: String
    var role: String
    var total: String
    var days: [DayCell]
    /// PSOhub shows the line as approved or invoiced, so it can't be deleted.
    var approved = false
    /// PSOhub shows a delete button for the line that can be pressed.
    var canDelete = false
    var id: Int { row }
}

struct LineGroup: Hashable {
    var title: String
    var lines: [Line]
}

/// What PSOhub's page shows right now.
struct PageState {
    var url = ""
    var login = false
    var app = false
    var timesheet = false
    var list = false
    var dialog = false
    var noLines = false
    var weekTitle = ""
    var weekLabel = ""
    var weekMonday: String?
    var dayLabels: [String] = []
    var total = ""
    var groups: [LineGroup] = []
    var loginError = ""
    /// When this is a copy kept on the phone: the time it was read from PSOhub. 0 for a fresh read.
    var fromPhone: Double = 0

    var lines: [Line] { groups.flatMap { $0.lines } }

    /// The grid has finished drawing for the week shown.
    var gridReady: Bool { timesheet && list && !weekLabel.isEmpty && (noLines || !lines.isEmpty) }

    var mondayDate: Date? { weekMonday.flatMap { DateUtil.parseDay($0) } }

    func projectOf(_ l: Line) -> String {
        let t = groups.first { $0.lines.contains { $0.row == l.row } }?.title ?? ""
        return t.isEmpty ? "Project" : t
    }

    static func parse(_ json: String) -> PageState? {
        guard let data = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var s = PageState()
        s.url = o.str("url")
        s.login = o.bool("login")
        s.app = o.bool("app")
        s.timesheet = o.bool("timesheet")
        s.list = o.bool("list")
        s.dialog = o.bool("dialog")
        s.noLines = o.bool("noLines")
        s.weekTitle = o.str("weekTitle")
        s.weekLabel = o.str("weekLabel")
        s.weekMonday = o["weekMonday"] as? String
        s.dayLabels = (o["dayLabels"] as? [Any])?.compactMap { $0 as? String } ?? []
        s.total = o.str("total")
        s.loginError = o.str("loginError")
        for g in (o["groups"] as? [[String: Any]]) ?? [] {
            var lines: [Line] = []
            for lo in (g["lines"] as? [[String: Any]]) ?? [] {
                let days = ((lo["days"] as? [[String: Any]]) ?? []).map {
                    DayCell(value: $0.str("value"), locked: $0.bool("locked"), desc: $0.str("desc"))
                }
                lines.append(Line(row: lo.int("row"), task: lo.str("task"), role: lo.str("role"), total: lo.str("total"), days: days,
                                  approved: lo.bool("approved"), canDelete: lo.bool("canDelete")))
            }
            s.groups.append(LineGroup(title: g.str("title"), lines: lines))
        }
        return s
    }

    /// The week in the same shape `parse` reads, to keep a copy on the phone.
    func toJson() -> [String: Any] {
        var o: [String: Any] = ["url": url, "login": login, "app": app, "timesheet": timesheet, "list": list,
                                "dialog": dialog, "noLines": noLines, "weekTitle": weekTitle, "weekLabel": weekLabel,
                                "dayLabels": dayLabels, "total": total, "loginError": loginError]
        if let weekMonday { o["weekMonday"] = weekMonday }
        o["groups"] = groups.map { g -> [String: Any] in
            ["title": g.title, "lines": g.lines.map { l -> [String: Any] in
                ["row": l.row, "task": l.task, "role": l.role, "total": l.total, "approved": l.approved, "canDelete": l.canDelete,
                 "days": l.days.map { ["value": $0.value, "locked": $0.locked, "desc": $0.desc] }]
            }]
        }
        return o
    }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String {
        if let s = self[k] as? String { return s }
        if let n = self[k] as? NSNumber { return n.stringValue }
        return ""
    }
    func bool(_ k: String) -> Bool { (self[k] as? Bool) ?? ((self[k] as? NSNumber)?.boolValue ?? false) }
    func int(_ k: String) -> Int { (self[k] as? Int) ?? ((self[k] as? NSNumber)?.intValue ?? 0) }
    func strings(_ k: String) -> [String] {
        ((self[k] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Reads "4", "4.5", "4,5", "4:30" (hours:minutes). Nil if not a number.
func parseHours(_ text: String) -> Double? {
    let t = text.trimmingCharacters(in: .whitespaces)
    if t.isEmpty { return 0 }
    let parts = t.split(separator: ":", omittingEmptySubsequences: false)
    if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), parts[1].count == 2 {
        return m < 60 ? Double(h) + Double(m) / 60 : nil
    }
    guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), v >= 0, !v.isNaN else { return nil }
    return v
}

/// The way PSOhub shows hours: two decimals.
func fmtHours(_ h: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), h) }

/// Short form: 4, 4.5, 0.25; blank for zero.
func shortHours(_ h: Double) -> String {
    if h == 0 { return "" }
    if h == h.rounded(.down) { return String(Int(h)) }
    var s = fmtHours(h)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s
}

func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : many }

/// A start and end time, in minutes after midnight, with an unpaid break.
struct Times: Hashable {
    var start: Int
    var end: Int
    var breakMin: Int = 0

    /// Worked hours, to the quarter hour. Zero if the end is not after the start.
    var hours: Double {
        guard end > start else { return 0 }
        return (Double(max(end - start - breakMin, 0)) / 15).rounded() * 0.25
    }

    func encode() -> String { "\(start),\(end),\(breakMin)" }

    static func decode(_ s: String?) -> Times? {
        guard let p = s?.split(separator: ",").compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), p.count >= 2 else { return nil }
        return Times(start: p[0], end: p[1], breakMin: p.count > 2 ? p[2] : 0)
    }

    static func fromHours(_ start: Double?, _ end: Double?) -> Times? {
        guard let a = start, let b = end else { return nil }
        return Times(start: Int((a * 60).rounded()), end: Int((b * 60).rounded()))
    }
}

/// A line that is on the phone only, waiting to be added to PSOhub at the next save.
struct PendingLine: Hashable, Identifiable {
    var id: String
    /// Project, Internal, Absence, Holiday or Public Holiday.
    var kind: String
    var tab = ""
    var customer = ""
    var project = ""
    var lineId = ""

    var isDirect: Bool { kind != "Project" && kind != "Internal" }
    var title: String { isDirect ? kind : [customer, project].filter { !$0.isEmpty }.joined(separator: " - ") }
    var task: String { isDirect ? kind : lineId }
    /// The first word of the line ID, such as 999.005, which PSOhub shows on the week.
    var code: String { String(lineId.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") }

    func sameAs(_ o: PendingLine) -> Bool {
        kind == o.kind && tab == o.tab && customer == o.customer && project == o.project && lineId == o.lineId
    }

    var json: [String: Any] { ["id": id, "kind": kind, "tab": tab, "customer": customer, "project": project, "lineId": lineId] }

    static func from(_ o: [String: Any]) -> PendingLine {
        let id = o.str("id")
        return PendingLine(id: id.isEmpty ? UUID().uuidString : id, kind: o.str("kind"), tab: o.str("tab"),
                           customer: o.str("customer"), project: o.str("project"), lineId: o.str("lineId"))
    }

    static func create(_ kind: String, tab: String = "", customer: String = "", project: String = "", lineId: String = "") -> PendingLine {
        PendingLine(id: String(UUID().uuidString.prefix(12)), kind: kind, tab: tab, customer: customer, project: project, lineId: lineId)
    }
}

/// One unsaved entry: which line (by a name that survives reloads), which day, how many hours.
struct DraftEntry: Hashable {
    var line: String
    var day: Int
    var hours: Double
}

/// A cell on the week: line row and day index.
struct CellKey: Hashable {
    var row: Int
    var day: Int
}

let directKinds = ["Absence", "Holiday", "Public Holiday"]

enum DateUtil {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.firstWeekday = 2
        return c
    }()

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parseDay(_ s: String) -> Date? { dayFmt.date(from: s) }
    static func dayString(_ d: Date) -> String { dayFmt.string(from: d) }
    static func addDays(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d) ?? d }
    static func startOfDay(_ d: Date) -> Date { cal.startOfDay(for: d) }
    static func mondayOf(_ d: Date) -> Date {
        let wd = cal.component(.weekday, from: d) // 1 = Sunday
        return startOfDay(addDays(d, -((wd + 5) % 7)))
    }
    static func daysBetween(_ a: Date, _ b: Date) -> Int {
        cal.dateComponents([.day], from: startOfDay(a), to: startOfDay(b)).day ?? 0
    }
    static func format(_ d: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.dateFormat = pattern
        return f.string(from: d)
    }
    static func clock(_ min: Int) -> String {
        var c = DateComponents()
        c.hour = min / 60
        c.minute = min % 60
        let d = cal.date(from: c) ?? Date()
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f.string(from: d)
    }
}

/// Small regular expression helpers on NSRegularExpression (it supports look-behind, which Swift's Regex does not).
struct Rx {
    let re: NSRegularExpression
    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        // Patterns are fixed in the source, so a bad one is a programming error.
        re = try! NSRegularExpression(pattern: pattern, options: options)
    }

    struct Match {
        let range: Range<String.Index>
        let groups: [String]
        func g(_ i: Int) -> String { i < groups.count ? groups[i] : "" }
    }

    private func make(_ m: NSTextCheckingResult, _ s: String) -> Match? {
        guard let r = Range(m.range, in: s) else { return nil }
        var gs: [String] = []
        for i in 0..<m.numberOfRanges {
            if let gr = Range(m.range(at: i), in: s) { gs.append(String(s[gr])) } else { gs.append("") }
        }
        return Match(range: r, groups: gs)
    }

    func first(in s: String) -> Match? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return make(m, s)
    }

    func all(in s: String) -> [Match] {
        re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { make($0, s) }
    }

    func test(_ s: String) -> Bool { first(in: s) != nil }

    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}

func jsonString(_ o: Any) -> String {
    guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else { return "{}" }
    return String(data: d, encoding: .utf8) ?? "{}"
}

func jsonObject(_ s: String?) -> [String: Any]? {
    guard let d = s?.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
}

/// A JavaScript string literal that is safe for any text.
func jsQuote(_ s: String) -> String {
    let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
    let arr = String(data: d, encoding: .utf8) ?? "[\"\"]"
    return String(arr.dropFirst().dropLast())
}
