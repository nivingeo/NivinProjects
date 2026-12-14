import Foundation
import EventKit

/// One meeting from the work Outlook calendar.
struct Meeting: Hashable, Identifiable {
    let eventId: String
    let title: String
    let begin: Date
    let end: Date
    let calendar: String
    /// Stays the same for each time a repeating meeting happens.
    var key: String { "\(eventId)@\(Int(begin.timeIntervalSince1970))" }
    var id: String { key }
    var minutes: Int { Int(end.timeIntervalSince(begin) / 60) }
}

/// Tells company email accounts from personal ones.
enum WorkEmail {
    private static let personal: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com", "passport.com",
        "yahoo.com", "ymail.com", "icloud.com", "me.com", "mac.com", "aol.com", "proton.me", "protonmail.com",
        "gmx.com", "gmx.net", "mail.com", "zoho.com", "yandex.com", "qq.com", "163.com",
    ]

    /// True for a personal address or account name such as Gmail, Outlook.com or Hotmail.
    static func isPersonal(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        if ["outlook", "outlook.com", "hotmail", "live", "msn", "gmail", "google", "icloud", "yahoo"].contains(n) { return true }
        guard let at = n.lastIndex(of: "@") else { return false }
        let d = String(n[n.index(after: at)...])
        if personal.contains(d) { return true }
        return ["hotmail", "outlook", "live", "yahoo", "gmail", "msn", "windowslive"].contains(d.split(separator: ".").first.map(String.init) ?? "")
    }
}

/// A work Exchange or Microsoft 365 account added to the iPhone's Calendar.
struct WorkAccount: Hashable, Identifiable {
    let id: String
    let name: String
}

private let mprefs = UserDefaults.standard

/**
 Reads meetings from the one work Outlook (Exchange or Microsoft 365) account the person picks,
 as added in the iPhone's Settings. No sign-in or registration is needed in this app, and the
 calendars of other accounts, personal ones included, are never read.
 */
final class Meetings {
    let store = EKEventStore()

    var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    var denied: Bool {
        let st = EKEventStore.authorizationStatus(for: .event)
        return st == .denied || st == .restricted
    }

    func requestAccess() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    /// The work Outlook accounts on the iPhone, the one matching `prefer` first.
    func workAccounts(prefer: String = "") -> [WorkAccount] {
        guard hasAccess else { return [] }
        var seen = Set<String>()
        var out: [WorkAccount] = []
        for c in store.calendars(for: .event) {
            guard let src = c.source, src.sourceType == .exchange, !WorkEmail.isPersonal(src.title) else { continue }
            if seen.insert(src.sourceIdentifier).inserted { out.append(WorkAccount(id: src.sourceIdentifier, name: src.title)) }
        }
        let p = prefer.lowercased()
        return out.sorted { a, b in (a.name.lowercased() == p) != (b.name.lowercased() == p) ? a.name.lowercased() == p : a.name < b.name }
    }

    /// The work account whose calendar is read.
    var account: String? {
        get { mprefs.string(forKey: "meet.work").flatMap { $0.isEmpty ? nil : $0 } }
        set { mprefs.set(newValue ?? "", forKey: "meet.work") }
    }

    var accountName: String { workAccounts().first { $0.id == account }?.name ?? "" }

    /// All timed meetings of the chosen work account in the week from `monday`, skipping all-day events, cancelled ones and ones declined.
    func week(_ monday: Date, days: Int = 7) -> [Meeting] {
        guard hasAccess, let acct = account else { return [] }
        let skip = Rx("holiday|birthday", .caseInsensitive)
        let cals = store.calendars(for: .event).filter { $0.source?.sourceIdentifier == acct && !skip.test($0.title) }
        guard !cals.isEmpty else { return [] }
        let from = DateUtil.startOfDay(monday)
        let pred = store.predicateForEvents(withStart: from, end: DateUtil.addDays(from, days), calendars: cals)
        var seen = Set<String>()
        var out: [Meeting] = []
        for e in store.events(matching: pred) {
            if e.isAllDay || e.status == .canceled { continue }
            if let me = e.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined { continue }
            let t = (e.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let m = Meeting(eventId: e.calendarItemIdentifier, title: t.isEmpty ? "(No title)" : t, begin: e.startDate, end: e.endDate, calendar: "Outlook")
            if m.minutes >= 5 && m.minutes <= 12 * 60 && seen.insert(m.key).inserted { out.append(m) }
        }
        return out.sorted { $0.begin < $1.begin }
    }

    /// The line a meeting with this title went to last time.
    func lineFor(_ title: String) -> String? { mprefs.string(forKey: "meet.line|" + MeetingMatch.norm(title)) }
    func remember(_ title: String, _ target: String) { mprefs.set(target, forKey: "meet.line|" + MeetingMatch.norm(title)) }

    /// Meetings already put on a week, so they aren't added twice.
    func added(_ monday: String) -> Set<String> { Set(mprefs.stringArray(forKey: "meet.added|" + monday) ?? []) }
    func markAdded(_ monday: String, _ keys: [String]) { mprefs.set(Array(added(monday).union(keys)), forKey: "meet.added|" + monday) }
    func forget(_ monday: String, _ key: String) { mprefs.set(Array(added(monday).subtracting([key])), forKey: "meet.added|" + monday) }
}

/// Finds the timesheet line a meeting most likely belongs to, from the words they share.
enum MeetingMatch {
    static let stop: Set<String> = [
        "meeting", "meet", "call", "sync", "catch", "catchup", "weekly", "daily", "monthly", "with", "the", "and", "for",
        "re", "fw", "fwd", "teams", "zoom", "online", "invite", "updated", "accepted", "tentative", "session", "discussion",
        "review", "chat", "quick", "about", "from", "this", "that", "our", "your", "pty", "ltd", "group", "project", "au",
        "nz", "apac", "line", "internal", "services", "service", "support", "please", "other", "describe", "full",
        "stand", "standup", "team", "planning", "status", "update", "updates", "time", "recording", "training", "hours",
        "week", "workshop", "demo", "kick", "kickoff", "check", "touch", "base", "maximo", "implementation", "upgrade",
        "client", "customer", "general", "admin", "leave", "holiday", "absence", "public", "lunch", "test", "testing",
        "new", "all", "hands", "town", "hall", "one", "1on1", "phase", "task", "work", "mobile", "issue", "resolution",
    ]
    private static let prefix = Rx("^(re|fw|fwd|updated|accepted|tentative|canceled|cancelled)\\s*:\\s*")
    private static let nonWord = Rx("[^\\p{L}\\p{N}]+")

    static func norm(_ title: String) -> String {
        nonWord.replace(prefix.replace(title.lowercased(), with: ""), with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func words(_ text: String) -> Set<String> {
        Set(norm(text).split(separator: " ").map(String.init)
            .filter { $0.count >= 3 && !stop.contains($0) && !$0.allSatisfy { $0.isNumber } })
    }

    /// The one line in `targets` (project, line) that `title` clearly names, or nil when it isn't clear.
    /// A title word counts only when it belongs to the name of a single project; those words must all point
    /// at the same project, and that project must have one line, or one line whose name shares a word with the title.
    static func confident(_ title: String, _ targets: [(String, String)]) -> Int? {
        let w = words(title)
        if w.isEmpty || targets.isEmpty { return nil }
        var heads: [String] = []
        for t in targets where !heads.contains(t.0) { heads.append(t.0) }
        let hw = Dictionary(uniqueKeysWithValues: heads.map { ($0, words($0)) })
        var hits = Set<String>()
        for x in w {
            let owners = heads.filter { hw[$0]?.contains(x) == true }
            if owners.count == 1 { hits.insert(owners[0]) }
        }
        guard hits.count == 1, let head = hits.first else { return nil }
        let lines = targets.enumerated().filter { $0.element.0 == head }
        if lines.count == 1 { return lines[0].offset }
        let scored = lines.map { ($0.offset, words($0.element.1).intersection(w).count) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        if scored.isEmpty || (scored.count > 1 && scored[0].1 == scored[1].1) { return nil }
        return scored[0].0
    }

    /// Index of the best target for `title`, or nil when none shares a word. Project or customer words count double.
    static func best(_ title: String, _ targets: [(String, String)]) -> Int? {
        let w = words(title)
        if w.isEmpty { return nil }
        var best: Int?
        var bestScore = 0.0
        for (i, t) in targets.enumerated() {
            let hw = words(t.0), lw = words(t.1)
            var sc = 0.0
            for x in w {
                if hw.contains(x) || hw.contains(where: { $0.hasPrefix(x) || (x.hasPrefix($0) && $0.count >= 4) }) { sc += 2 }
                if lw.contains(x) || lw.contains(where: { $0.hasPrefix(x) || (x.hasPrefix($0) && $0.count >= 4) }) { sc += 1 }
            }
            if sc > bestScore { bestScore = sc; best = i }
        }
        return best
    }
}
