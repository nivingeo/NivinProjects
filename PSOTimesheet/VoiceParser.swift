import Foundation

/**
 Understands a spoken timesheet entry on the phone, with no internet call:

   "Monday 14 December 2026 project Acme task mobile start time 10 AM end time 4 PM"
   "today project Internal task sales support 9 to 5:30"
   "yesterday Acme go live 3 hours"
 */
enum VoiceParser {
    struct Entry {
        var date: Date?
        var project: String
        var task: String
        /// Words left over when neither "project" nor "task" was said.
        var freeText: String
        var start: Double?
        var end: Double?
        var hours: Double?
        var heard: String
        var searchText: String { [project, task, freeText].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ") }
    }

    static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5,
        "june": 6, "jun": 6, "july": 7, "jul": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9,
        "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12,
    ]
    /// Days after Monday.
    static let weekdays: [String: Int] = ["monday": 0, "tuesday": 1, "wednesday": 2, "thursday": 3, "friday": 4, "saturday": 5, "sunday": 6]
    static let numberWords: [(String, String)] = [
        ("zero", "0"), ("one", "1"), ("two", "2"), ("three", "3"), ("four", "4"), ("five", "5"), ("six", "6"),
        ("seven", "7"), ("eight", "8"), ("nine", "9"), ("ten", "10"), ("eleven", "11"), ("twelve", "12"),
        ("thirteen", "13"), ("fourteen", "14"), ("fifteen", "15"), ("sixteen", "16"), ("seventeen", "17"),
        ("eighteen", "18"), ("nineteen", "19"), ("twenty", "20"), ("thirty", "30"),
    ]

    // A clock time: 10, 10am, 10 a.m., 10:30, 16:00, 10.30 pm, "noon", "midnight".
    static let time = "(noon|midday|midnight|\\d{1,2}(?:[:.]\\d{2})?\\s*(?:a\\.?\\s?m\\.?|p\\.?\\s?m\\.?)?|\\d{1,2}\\s+o'?clock)"
    static let range = Rx("(?:start(?:ing)?(?:\\s+time)?(?:\\s+(?:at|is))?|from|between)\\s+\(time)\\s+" +
                          "(?:end(?:ing)?(?:\\s+time)?(?:\\s+(?:at|is))?|to|till|until|and|-)\\s+\(time)")
    static let bareRange = Rx("(?<![\\d:.])\(time)\\s+(?:to|till|until|-)\\s+\(time)")
    static let duration = Rx("(?:for\\s+)?(\\d+(?:[.,]\\d+)?)(\\s+and\\s+a\\s+half)?\\s*(?:hours?|hrs?|h)\\b")
    static let halfHour = Rx("(?:for\\s+)?(?:half\\s+an?\\s+hour|a\\s+half\\s+hour)")
    static let dateDMY = Rx("(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?([a-z]+)(?:,?\\s+(\\d{4}))?")
    static let dateMDY = Rx("([a-z]+)\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?")
    static let dateNum = Rx("(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?")
    static let relDay = Rx("\\b(today|yesterday|tomorrow)\\b")
    static let weekday = Rx("\\b(last |next |this )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\\b")
    static let filler = Rx("\\b(add|log|book|enter|put|record|timesheet|time sheet|on|for|the|at|i worked|worked|please|hours?)\\b")
    static let projectRx = Rx("\\bproject\\s+(.+?)(?=\\btask\\b|$)")
    static let taskRx = Rx("\\btask\\s+(.+?)(?=\\bproject\\b|$)")

    static func parse(_ spoken: String, today: Date = Date()) -> Entry {
        var t = " " + normalise(spoken) + " "
        let heard = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        func cut(_ m: Rx.Match) { t = " " + t.replacingCharacters(in: m.range, with: "") + " " }
        let day0 = DateUtil.startOfDay(today)

        // ---- date
        var date: Date?
        if let m = relDay.first(in: t) {
            switch m.g(0) {
            case "today": date = day0
            case "yesterday": date = DateUtil.addDays(day0, -1)
            default: date = DateUtil.addDays(day0, 1)
            }
            cut(m)
        }
        if date == nil, let m = dateDMY.all(in: t).first(where: { months[$0.g(2)] != nil }) {
            date = safeDate(m.g(3), months[m.g(2)]!, Int(m.g(1)) ?? 0, today)
            cut(m)
        }
        if date == nil, let m = dateMDY.all(in: t).first(where: { months[$0.g(1)] != nil }) {
            date = safeDate(m.g(3), months[m.g(1)]!, Int(m.g(2)) ?? 0, today)
            cut(m)
        }
        if date == nil, let m = dateNum.first(in: t) {
            // Day first, as written in Saudi Arabia, Australia and the UK.
            date = safeDate(m.g(3), Int(m.g(2)) ?? 0, Int(m.g(1)) ?? 0, today)
            cut(m)
        }
        if let w = weekday.first(in: t) {
            if date == nil {
                let off = weekdays[w.g(2)] ?? 0
                let monday = DateUtil.mondayOf(today)
                switch w.g(1).trimmingCharacters(in: .whitespaces) {
                case "last": date = DateUtil.addDays(monday, off - 7)
                case "next": date = DateUtil.addDays(monday, off + 7)
                default: date = DateUtil.addDays(monday, off)
                }
            }
            cut(w)
        }

        // ---- times
        var start: Double?, end: Double?, hours: Double?
        if let r = range.first(in: t) ?? bareRange.first(in: t) {
            if let a = clock(r.g(1)), let b = clock(r.g(2)) {
                let (s, e) = fixMeridiem(a, b, r.g(1), r.g(2))
                start = s; end = e
                hours = e - s > 0 ? e - s : nil
            }
            cut(r)
        }
        if hours == nil {
            if let m = duration.first(in: t) {
                hours = (Double(m.g(1).replacingOccurrences(of: ",", with: ".")) ?? 0) + (m.g(2).isEmpty ? 0 : 0.5)
                cut(m)
            } else if let m = halfHour.first(in: t) {
                hours = 0.5
                cut(m)
            }
        }

        // ---- project and task
        let cleaned = filler.replace(t, with: " ")
        let project = projectRx.first(in: cleaned).map { tidy($0.g(1)) } ?? ""
        let task = taskRx.first(in: cleaned).map { tidy($0.g(1)) } ?? ""
        let free = project.isEmpty && task.isEmpty ? tidy(cleaned) : ""
        return Entry(date: date, project: project, task: task, freeText: free, start: start, end: end,
                     hours: hours.map { ($0 * 100).rounded() / 100 }, heard: heard)
    }

    /// The timesheet lines that best match what was said, best first, with a score from 0 to 1.
    static func match(_ entry: Entry, _ groups: [LineGroup]) -> [(Line, Double)] {
        let pw = words(entry.project), tw0 = words(entry.task), fw = words(entry.freeText)
        var scored: [(Line, Double)] = []
        for g in groups {
            let gw = words(g.title)
            for l in g.lines {
                let tw = merge(words(l.task), words(l.role))
                var score = 0.0, parts = 0
                if !pw.isEmpty { score += cover(pw, merge(gw, scale(tw, 0.5))); parts += 1 }
                if !tw0.isEmpty { score += cover(tw0, merge(tw, scale(gw, 0.5))); parts += 1 }
                // A word that names the line itself counts more than one that only names its project.
                if !fw.isEmpty { score += cover(fw, merge(tw, scale(gw, 0.6))); parts += 1 }
                scored.append((l, parts == 0 ? 0 : score / Double(parts)))
            }
        }
        return scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    }

    // MARK: - helpers

    static func normalise(_ s: String) -> String {
        var t = Rx("[,;!?]").replace(s.lowercased(), with: " ")
        t = Rx("(\\d)(st|nd|rd|th)\\b").replace(t, with: "$1")
        t = Rx("\\s+").replace(t, with: " ")
        for (w, n) in numberWords { t = Rx("\\b\(w)\\b").replace(t, with: n) }
        t = Rx("\\b(\\d{1,2}) (\\d{2}) ?(a\\.?m\\.?|p\\.?m\\.?)").replace(t, with: "$1:$2 $3")
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func tidy(_ s: String) -> String {
        Rx("\\s+").replace(Rx("\\b(and|time|start|end|from|to)\\b").replace(s, with: " "), with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func safeDate(_ year: String, _ month: Int, _ day: Int, _ today: Date) -> Date? {
        let y: Int
        if year.isEmpty { y = DateUtil.cal.component(.year, from: today) }
        else if year.count == 2 { y = 2000 + (Int(year) ?? 0) }
        else { y = Int(year) ?? 0 }
        var c = DateComponents()
        c.year = y; c.month = month; c.day = day
        guard (1...12).contains(month), day >= 1, let d = DateUtil.cal.date(from: c),
              DateUtil.cal.component(.day, from: d) == day, DateUtil.cal.component(.month, from: d) == month else { return nil }
        return d
    }

    /// Clock text to hours since midnight.
    static func clock(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s == "noon" || s == "midday" { return 12 }
        if s == "midnight" { return 0 }
        guard let m = Rx("(\\d{1,2})(?:[:.](\\d{2}))?").first(in: s), var h = Int(m.g(1)) else { return nil }
        let min = Int(m.g(2)) ?? 0
        if h > 23 || min > 59 { return nil }
        let pm = Rx("p\\.?\\s?m").test(s), am = Rx("a\\.?\\s?m").test(s)
        if pm && h < 12 { h += 12 }
        if am && h == 12 { h = 0 }
        return Double(h) + Double(min) / 60
    }

    /// "9 to 5" means 9 AM to 5 PM; "10 AM to 4" means 4 PM.
    static func fixMeridiem(_ a: Double, _ b: Double, _ rawA: String, _ rawB: String) -> (Double, Double) {
        let said = Rx("[ap]\\.?\\s?m")
        let saidA = said.test(rawA) || a >= 13
        let saidB = said.test(rawB) || b >= 13
        var s = a, e = b
        if !saidA && s < 7 { s += 12 }
        if !saidB && e <= s && e + 12 > s { e += 12 }
        return (s, e)
    }

    static let stop: Set<String> = ["the", "and", "of", "for", "au", "to", "in", "on", "at", "a", "an"]

    static func words(_ s: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for w in Rx("[^a-z0-9&]+").replace(s.lowercased(), with: " ").split(separator: " ").map(String.init) {
            if (w.count >= 2 || w.allSatisfy { $0.isNumber }) && !w.isEmpty && !stop.contains(w) { out[w] = 1 }
        }
        return out
    }

    static func scale(_ m: [String: Double], _ w: Double) -> [String: Double] { m.mapValues { $0 * w } }
    static func merge(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] {
        var r = a
        for (k, v) in b { r[k] = max(r[k] ?? 0, v) }
        return r
    }

    /// Share of the spoken words found in the line, allowing prefixes ("mobile" ~ "mobilisation").
    static func cover(_ said: [String: Double], _ target: [String: Double]) -> Double {
        if said.isEmpty { return 0 }
        var hit = 0.0
        for w in said.keys {
            var best = 0.0
            for (tw, weight) in target {
                let s: Double
                if tw == w { s = 1 }
                else if w.count >= 4 && tw.hasPrefix(String(w.prefix(max(4, w.count - 2)))) { s = 0.8 }
                else if tw.count >= 4 && w.hasPrefix(tw) { s = 0.7 }
                else if w.count >= 5 && tw.count >= 5 && tw.prefix(5) == w.prefix(5) { s = 0.6 }
                else { s = 0 }
                best = max(best, s * weight)
            }
            hit += best
        }
        return hit / Double(said.count)
    }

    static func clockText(_ h: Double) -> String {
        let hh = Int(h)
        let mm = Int(((h - Double(hh)) * 60).rounded())
        return String(format: "%d:%02d", hh, mm)
    }
}
