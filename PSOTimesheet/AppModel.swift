import Foundation
import SwiftUI

/// A question or message with buttons.
struct AppAlert: Identifiable {
    struct Action { let label: String; var role: ButtonRole? = nil; let run: () -> Void }
    let id = UUID()
    let title: String
    let message: String
    var actions: [Action] = []
}

/// A list to choose from, with a search box.
struct PickList: Identifiable {
    let id = UUID()
    let title: String
    let items: [(String, String)]
    var again: (() -> Void)? = nil
    let pick: (Int) -> Void
}

/// What the hours sheet needs: the line, the days and what to do with the answer.
struct HoursRequest: Identifiable {
    let id = UUID()
    let line: Line
    let startDays: Set<Int>
    var subtitle: String? = nil
    var startHours: Double? = nil
    var startTimes: Times? = nil
    var footer: String? = nil
    var withDesc = true
    var descProject: String? = nil
    /// A line added on the phone, which the sheet can take off again.
    var removable: PendingLine? = nil
    /// A line already in PSOhub, which the sheet offers to delete unless PSOhub shows it as approved.
    var deletable: Line? = nil
    /// Hours, days, start and end times, and the description (nil when the sheet has no description box).
    let done: (Double, Set<Int>, Times?, String?) -> Void
}

enum Sheet: Identifiable {
    case addTime
    case hours(HoursRequest)
    case addLine(String)
    case meetings
    case settings
    case typeEntry(String)
    case pick(PickList)
    case voice(VoiceDraft)
    case undo

    var id: String {
        switch self {
        case .addTime: return "addTime"
        case .hours(let r): return "hours" + r.id.uuidString
        case .addLine(let k): return "addLine" + k
        case .meetings: return "meetings"
        case .settings: return "settings"
        case .typeEntry: return "type"
        case .pick(let p): return "pick" + p.id.uuidString
        case .voice(let d): return "voice" + d.id.uuidString
        case .undo: return "undo"
        }
    }
}

enum Screen {
    case busy(String)
    case login(String?)
    case problem(String, retry: () -> Void, showPage: (() -> Void)?)
    case week
}

enum ViewMode { case week, month }

/// Everything the app knows and does. PSOhub's page is read and filled through PsoBridge.
@MainActor
final class AppModel: ObservableObject {
    let bridge = PsoBridge()
    let catalog = Catalog()
    let drafts = Drafts()
    let timeLog = TimeLog()
    static let outlookNote = "Added to PSOhub from Outlook calendar"
    let meetLog = MeetLog()
    let descLog = DescLog()
    let meetings = Meetings()
    let dictation = Dictation()
    let weeks = WeekStore()

    @Published var screen: Screen = .busy("Opening PSOhub…")
    @Published var state: PageState?
    @Published var edits: [CellKey: Double] = [:]
    @Published var pending: [PendingLine] = []
    @Published var selectedDay = 0
    @Published var showAll = false
    /// The day view shows every entry of the week that can be copied, not only the first few.
    @Published var showAllReuse = false
    @Published var mode: ViewMode = .week
    @Published var month = DateUtil.startOfDay(Date())
    @Published var sheet: Sheet? {
        didSet {
            // Sheets that change hours can't open on a read-only week or a copy kept on the phone.
            guard let sh = sheet else { return }
            switch sh {
            case .addTime, .hours, .addLine, .meetings, .typeEntry, .voice:
                if !canEdit() { sheet = nil }
            default: break
            }
        }
    }
    /// The week shown is the copy kept on the phone, and PSOhub is still loading it.
    @Published var loadingCopy = false
    @Published var alert: AppAlert?
    @Published var toastText: String?
    @Published var jobTitle: String?
    @Published var jobStep = ""
    @Published var jobCanStop = false
    @Published var webMode = false
    @Published var webHint = ""

    private var draftsWeek: String?
    private var draftsLoaded = false
    private var reloadDrafts = false
    private var triedAutoLogin = false
    private var pulledThisLaunch = false
    private var shownWeek: String?
    private var pendingSelect: Date?
    private var onWebDone: (() -> Void)?
    private var toastToken = 0
    var jobRunning: Bool { jobTitle != nil }
    var lastLoad = Date.distantPast
    var showingWeek: Bool { if case .week = screen { return true }; return false }

    // MARK: - Messages

    func toast(_ text: String) {
        toastText = text
        toastToken += 1
        let t = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.toastToken == t { self?.toastText = nil }
        }
    }

    func say(_ title: String, _ text: String) {
        alert = AppAlert(title: title, message: text, actions: [.init(label: "OK", run: {})])
    }

    func confirm(_ title: String, _ text: String, _ yes: String, destructive: Bool = false, _ action: @escaping () -> Void) {
        alert = AppAlert(title: title, message: text, actions: [
            .init(label: yes, role: destructive ? .destructive : nil, run: action),
            .init(label: "Cancel", role: .cancel, run: {}),
        ])
    }

    // MARK: - Opening PSOhub

    func start() {
        Task {
            screen = .busy("Opening PSOhub…")
            bridge.load()
            let (s, ok) = await bridge.waitFor(40, until: { $0.login || $0.app })
            guard ok, let s else {
                screen = .problem("PSOhub didn't open. Check your internet connection.", retry: { [weak self] in self?.start() }, showPage: nil)
                return
            }
            if s.app { await openTimesheet(); return }
            if !triedAutoLogin, !Settings.email.isEmpty, let pw = Settings.password {
                triedAutoLogin = true
                await signIn(Settings.email, pw, remember: true)
            } else {
                screen = .login(nil)
            }
        }
    }

    func signIn(_ email: String, _ password: String, remember: Bool) async {
        screen = .busy("Signing in…")
        // After a sign-out PSOhub's page may still be opening: wait for its sign-in form first.
        let (first, opened) = await bridge.waitFor(30, until: { $0.login || $0.app })
        guard opened, let first else {
            screen = .login("PSOhub didn't open. Check your internet connection and try again.")
            return
        }
        if first.app {
            Settings.email = email
            Settings.password = remember ? password : nil
            await openTimesheet()
            return
        }
        let r = await bridge.login(email, password)
        guard r == "ok" else {
            screen = .login("PSOhub's sign-in page looks different than expected (\(r ?? "no answer")). Use \"Sign in on PSOhub's page\".")
            return
        }
        let (s, ok) = await bridge.waitFor(30, until: { $0.app || !$0.loginError.isEmpty })
        if ok, let s, s.app {
            Settings.email = email
            Settings.password = remember ? password : nil
            await openTimesheet()
        } else if ok, let s {
            screen = .login("PSOhub says: \(s.loginError)")
        } else {
            screen = .login("Sign-in didn't finish. Check your email and password, or use \"Sign in on PSOhub's page\".")
        }
    }

    func openTimesheet() async {
        if state == nil, let copy = weeks.get(DateUtil.dayString(DateUtil.mondayOf(Date()))) {
            loadingCopy = true
            render(copy)
        } else if !loadingCopy || state == nil {
            screen = .busy("Opening your timesheet…")
        }
        var tries = 0
        _ = await bridge.openTimesheets()
        let (s, ok) = await bridge.waitFor(45, until: { $0.gridReady }, tick: { [weak self] s, elapsed in
            // Nudge the page again every few seconds until the grid shows.
            guard let self else { return }
            if elapsed > Double(tries + 1) * 4 && tries < 8 {
                tries += 1
                if s?.login == true { return }
                _ = await self.bridge.openTimesheets()
            }
        })
        if ok, let s {
            reloadDrafts = true
            render(s)
            if !pulledThisLaunch && Settings.pullOnSignIn {
                pulledThisLaunch = true
                try? await Task.sleep(nanoseconds: 800_000_000)
                if !jobRunning && showingWeek { await syncAll(auto: true) }
            }
        } else if s?.login == true {
            loadingCopy = false
            screen = .login("You were signed out. Please sign in again.")
        } else if let copy = weeks.get(state?.weekMonday ?? DateUtil.dayString(DateUtil.mondayOf(Date()))) {
            // PSOhub couldn't be reached: show the copy kept on the phone. ⟳ tries again.
            loadingCopy = false
            if let cur = state, cur.fromPhone > 0 { render(cur) } else { render(copy) }
            toast("PSOhub couldn't be reached. This is the copy kept on this phone.")
        } else {
            loadingCopy = false
            screen = .problem("Your timesheet didn't open. You can open it yourself on PSOhub's page and come back.",
                              retry: { [weak self] in Task { await self?.openTimesheet() } },
                              showPage: { [weak self] in
                                  self?.showWeb("Open Time & Expenses > My Timesheets, then tap Back to app.") { Task { await self?.refresh() } }
                              })
        }
    }

    func refresh(_ message: String? = nil) async {
        if let s = state, s.fromPhone > 0 { loadingCopy = true; render(s) } else { screen = .busy(message ?? "Loading the week…") }
        _ = await bridge.openTimesheets()
        let (s, ok) = await bridge.waitFor(30, until: { $0.gridReady })
        if ok, let s { reloadDrafts = true; render(s) } else { await openTimesheet() }
    }

    func changeWeek(_ dir: Int) {
        if loadingCopy { toast("PSOhub is still loading the week. One moment."); return }
        Task {
            let old = state?.weekLabel ?? ""
            if let mon = state?.mondayDate, let copy = weeks.get(DateUtil.dayString(DateUtil.addDays(mon, 7 * dir))) {
                loadingCopy = true
                render(copy)
            } else {
                screen = .busy(dir < 0 ? "Previous week…" : "Next week…")
            }
            guard await bridge.week(dir) == "ok" else { await refresh(); return }
            let (s, ok) = await bridge.waitFor(30, until: { $0.gridReady && $0.weekLabel != old })
            if ok, let s { reloadDrafts = true; render(s) } else { await refresh() }
        }
    }

    /// Opens the week starting `target`, one step at a time.
    func goToWeek(_ target: Date) async -> PageState? {
        if loadingCopy { toast("PSOhub is still loading the week. One moment."); return nil }
        screen = .busy("Opening the week of \(DateUtil.format(target, "d MMMM"))…")
        var steps = 0
        var cur = state
        while true {
            guard let s = cur, let shown = s.mondayDate, steps <= 26 else {
                if let st = state { render(st) }
                say("Couldn't reach that week", "Use the arrows to open the week, then try again.")
                return nil
            }
            if DateUtil.daysBetween(shown, target) == 0 { render(s); return state }
            steps += 1
            let old = s.weekLabel
            guard await bridge.week(shown > target ? -1 : 1) == "ok" else {
                if let st = state { render(st) }
                toast("PSOhub's week arrows didn't respond.")
                return nil
            }
            let (ns, ok) = await bridge.waitFor(30, until: { $0.gridReady && $0.weekLabel != old })
            guard ok, let ns else { await refresh(); return nil }
            cur = ns
        }
    }

    func signOut() {
        confirm("Sign out?", "The app will forget your saved password.", "Sign out", destructive: true) { [weak self] in
            guard let self else { return }
            // Show the sign-in screen at once; PSOhub's page is cleared behind it.
            self.bridge.cancelWaits()
            if self.jobRunning { self.bridge.stopJob() }
            Settings.password = nil
            self.triedAutoLogin = true
            self.pulledThisLaunch = false
            self.edits.removeAll()
            self.pending.removeAll()
            self.draftsLoaded = false
            self.state = nil
            self.sheet = nil
            self.screen = .login(nil)
            Task {
                self.bridge.stopLoading()
                await self.bridge.clearSession()
                self.bridge.load()
            }
        }
    }

    // MARK: - PSOhub's own page

    func showWeb(_ hint: String, done: @escaping () -> Void) {
        webHint = hint
        onWebDone = done
        sheet = nil
        webMode = true
    }

    func leaveWeb() {
        webMode = false
        let d = onWebDone
        onWebDone = nil
        if let d { d() } else { Task { await refresh() } }
    }

    func pressThenWeb(_ name: String, _ hint: String) {
        guard canEdit() else { return }
        Task {
            guard await bridge.press(name) == "ok" else { toast("PSOhub doesn't show that button on this week."); return }
            showWeb(hint) { [weak self] in Task { await self?.refresh() } }
        }
    }

    func openPsoForSubmit() {
        showWeb("This is PSOhub's own page. Submit for approval here. Tap Back to app when done.") { [weak self] in Task { await self?.refresh() } }
    }

    // MARK: - The week with the phone's own changes

    func rowOf(_ p: PendingLine) -> Int { -((pending.firstIndex(where: { $0.id == p.id }) ?? -1) + 1) }
    func pendingAt(_ row: Int) -> PendingLine? { row < 0 && -row - 1 < pending.count ? pending[-row - 1] : nil }
    func pageOnly(_ s: PageState) -> PageState {
        var c = s
        c.groups = s.groups.filter { g in !g.lines.contains { $0.row < 0 } }
        return c
    }

    func withPending(_ raw: PageState) -> PageState {
        var base = pageOnly(raw)
        if pending.isEmpty { return base }
        let template = base.lines.first?.days ?? base.dayLabels.map { _ in DayCell(value: "", locked: false) }
        for p in pending {
            base.groups.append(LineGroup(title: p.title, lines: [
                Line(row: rowOf(p), task: p.task, role: "Not in PSOhub yet", total: "",
                     days: template.map { DayCell(value: "", locked: $0.locked) }),
            ]))
        }
        return base
    }

    /// A name for each row that stays the same when the week is read again: heading, task and which copy.
    func lineNames(_ s: PageState) -> [Int: String] {
        var out: [Int: String] = [:]
        var seen: [String: Int] = [:]
        for g in s.groups {
            for l in g.lines {
                if l.row < 0 { if let p = pendingAt(l.row) { out[l.row] = "new:" + p.id }; continue }
                let base = g.title + "|" + l.task
                let n = (seen[base] ?? 0) + 1
                seen[base] = n
                out[l.row] = "\(base)#\(n)"
            }
        }
        return out
    }

    func draftEntries(_ s: PageState) -> [DraftEntry] {
        let names = lineNames(s)
        return edits.sorted { ($0.key.row, $0.key.day) < ($1.key.row, $1.key.day) }
            .compactMap { k, h in names[k.row].map { DraftEntry(line: $0, day: k.day, hours: h) } }
    }

    func persistDrafts(_ s: PageState) { drafts.save(s.weekMonday, pending, draftEntries(s)) }

    /// Puts the phone's unsaved lines and hours for this week back on it.
    func restoreDrafts(_ raw: PageState) -> PageState {
        let (lines, entries) = drafts.load(raw.weekMonday)
        pending = lines
        let s = withPending(raw)
        var rows: [String: Int] = [:]
        for (r, n) in lineNames(s) { rows[n] = r }
        edits.removeAll()
        for e in entries {
            guard let r = rows[e.line], let line = s.lines.first(where: { $0.row == r }), e.day < line.days.count else { continue }
            let cell = line.days[e.day]
            if !cell.locked && (r < 0 || abs(cell.hours - e.hours) > 0.001) { edits[CellKey(row: r, day: e.day)] = e.hours }
        }
        return s
    }

    /// Puts the phone's changes on the week, keeps them on the phone and shows the week.
    func render(_ input: PageState) {
        if input.fromPhone == 0 { loadingCopy = false; weeks.put(pageOnly(input)) }
        let s: PageState
        if input.weekMonday != draftsWeek || reloadDrafts || !draftsLoaded {
            draftsWeek = input.weekMonday; reloadDrafts = false; draftsLoaded = true
            s = restoreDrafts(input)
        } else {
            s = withPending(input)
            persistDrafts(s)
        }
        let mon = s.mondayDate
        if s.weekMonday != shownWeek {
            shownWeek = s.weekMonday
            showAll = false
            let want = pendingSelect ?? Date()
            let idx = mon.map { DateUtil.daysBetween($0, want) } ?? -1
            selectedDay = s.dayLabels.indices.contains(idx) ? idx : 0
            if let mon, pendingSelect == nil { month = DateUtil.addDays(mon, selectedDay) }
        } else if let ps = pendingSelect, let mon {
            let idx = DateUtil.daysBetween(mon, ps)
            if s.dayLabels.indices.contains(idx) { selectedDay = idx }
        }
        pendingSelect = nil
        selectedDay = min(max(selectedDay, 0), max(s.dayLabels.count - 1, 0))
        rememberTotals(s)
        state = s
        screen = .week
        lastLoad = Date()
    }

    /// Re-draws the week after a change on the phone.
    func redraw() { if let s = state { render(s) } }

    var unsavedCount: Int { unsavedItems().count }

    /// One change kept on the phone, for the Undo all list. Counted the same way as Save counts them.
    struct Unsaved: Identifiable {
        enum Kind { case hours, newLine, desc, times }
        let row: Int
        let day: Int?
        let kind: Kind
        var id: String { "\(row)|\(day ?? -1)|\(kind)" }
    }

    func unsavedItems(_ st: PageState? = nil) -> [Unsaved] {
        let s = st ?? state
        var out: [Unsaved] = edits.keys.sorted { ($0.day, $0.row) < ($1.day, $1.row) }.map { Unsaved(row: $0.row, day: $0.day, kind: .hours) }
        for p in pending { let r = rowOf(p); if !edits.keys.contains(where: { $0.row == r }) { out.append(Unsaved(row: r, day: nil, kind: .newLine)) } }
        let descs = dirtyDescs(s)
        for (l, d) in descs where edits[CellKey(row: l.row, day: d)] == nil { out.append(Unsaved(row: l.row, day: d, kind: .desc)) }
        for (l, d) in timesDirty(s) where edits[CellKey(row: l.row, day: d)] == nil && !descs.contains(where: { $0.0.row == l.row && $0.1 == d }) {
            out.append(Unsaved(row: l.row, day: d, kind: .times))
        }
        return out
    }

    // MARK: - Read-only weeks

    /// The week shown can't be changed: it's the copy kept on the phone, or a week that is past changing.
    func viewOnly(_ st: PageState? = nil) -> Bool {
        guard let s = st ?? state else { return false }
        return s.fromPhone > 0 || WeekLock.locked(monday: s.weekMonday)
    }

    /// True when the week shown can be changed; otherwise says why and returns false.
    @discardableResult
    func canEdit(_ st: PageState? = nil) -> Bool {
        guard let s = st ?? state else { return true }
        if s.fromPhone > 0 {
            toast(loadingCopy ? "PSOhub is still loading this week. You can change it in a moment."
                              : "This is the copy kept on this phone. Tap ⟳ to open the week from PSOhub to change it.")
            return false
        }
        if let mon = s.mondayDate, WeekLock.locked(mon) { toast(WeekLock.reason(mon)); return false }
        return true
    }

    func blankLine(_ s: PageState, _ p: PendingLine) -> Line {
        let template = s.lines.first { $0.row >= 0 }?.days ?? s.dayLabels.map { _ in DayCell(value: "", locked: false) }
        return Line(row: Int.min, task: p.task, role: "", total: "", days: template.map { DayCell(value: "", locked: $0.locked) })
    }

    func cellHours(_ l: Line, _ d: Int) -> Double {
        edits[CellKey(row: l.row, day: d)] ?? (d < l.days.count ? l.days[d].hours : 0)
    }

    func dayHours(_ s: PageState, _ d: Int) -> Double { s.lines.reduce(0) { $0 + cellHours($1, d) } }

    func setHours(_ l: Line, _ d: Int, _ h: Double) {
        guard d < l.days.count, !l.days[d].locked, !viewOnly() else { return }
        let k = CellKey(row: l.row, day: d)
        if abs(l.days[d].hours - h) < 0.001 { edits.removeValue(forKey: k) } else { edits[k] = h }
    }

    func step(_ l: Line, _ d: Int, up: Bool) {
        let h = cellHours(l, d)
        setHours(l, d, up ? min((h * 2 + 0.001).rounded(.down) / 2 + 0.5, 24) : max((h * 2 - 0.001).rounded(.up) / 2 - 0.5, 0))
        redraw()
    }

    /// Sets the hours on the chosen days and keeps their start and end times on the phone.
    func applyHours(_ s: PageState, _ l: Line, _ days: Set<Int>, _ hours: Double, _ t: Times?) {
        guard canEdit(s) else { return }
        for day in days {
            setHours(l, day, hours)
            if let mon = s.weekMonday { timeLog.put(mon, s.projectOf(l), l.task, day, hours > 0 ? t : nil) }
            if let mon = s.weekMonday, hours <= 0 {
                for e in meetingsOn(s, l, day) { meetLog.remove(mon, e.key); meetings.forget(mon, e.key) }
            }
        }
        render(state ?? s)
    }

    /// An entry already on this week that can be copied onto another day: a line's hours, times and description on [days].
    struct Reuse: Identifiable {
        let line: Line
        var days: [Int]
        let hours: Double
        let times: Times?
        let desc: String
        let id: String
    }

    /// The week's entries that can be copied onto day [d]: lines with hours on another day, and none yet on [d],
    /// whose box on [d] isn't locked. Days of one line with the same hours, times and description show once.
    func reusable(_ s: PageState, _ d: Int) -> [Reuse] {
        var out: [Reuse] = []
        for l in s.lines {
            guard d < l.days.count, !l.days[d].locked, cellHours(l, d) <= 0 else { continue }
            for src in l.days.indices where src != d {
                let h = cellHours(l, src)
                guard h > 0 else { continue }
                let t = timesOf(s, l, src)
                let desc = reuseDesc(descOf(s, l, src))
                let key = "\(l.row)|\(l.task)|\(h)|\(t?.start ?? -1)|\(t?.end ?? -1)|\(t?.breakMin ?? -1)|\(desc)"
                if let i = out.firstIndex(where: { $0.id == key }) { out[i].days.append(src) }
                else { out.append(Reuse(line: l, days: [src], hours: h, times: t, desc: desc, id: key)) }
            }
        }
        return out
    }

    /// A description to copy: the same words, without the note that a meeting came from Outlook.
    func reuseDesc(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(AppModel.outlookNote) != .orderedSame }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Puts entry [r] on day [d] on this phone: same line, hours, times and description. PSOhub gets it at Save.
    func copyEntry(_ s: PageState, _ r: Reuse, _ d: Int) {
        guard canEdit(s) else { return }
        guard let l = s.lines.first(where: { $0.row == r.line.row && $0.task == r.line.task }) else { return }
        let name = d < s.dayLabels.count ? s.dayLabels[d] : "that day"
        let total = dayHours(s, d) + r.hours
        if total > 24 {
            alert = AppAlert(title: "That's more than 24 hours", message: "\(name) would have \(shortHours(total)) h with this entry, so it wasn't copied.", actions: [.init(label: "OK", run: {})])
            return
        }
        if !r.desc.isEmpty { putDesc(s, s.projectOf(l), l, [d], r.desc) }
        applyHours(s, l, [d], r.hours, r.times)
        toast("\(l.task) copied to \(name). Tap Save to send it to PSOhub.")
    }

    /// The saved times of an entry, while they still match its hours.
    func timesOf(_ s: PageState, _ l: Line, _ d: Int) -> Times? {
        guard let mon = s.weekMonday, let t = timeLog.get(mon, s.projectOf(l), l.task, d) else { return nil }
        return abs(t.hours - cellHours(l, d)) < 0.001 ? t : nil
    }

    func existingTimes(_ s: PageState, _ l: Line, _ days: Set<Int>) -> Times? {
        for d in days.sorted() { if let t = timesOf(s, l, d) { return t } }
        return nil
    }

    /// An entry's description: one changed on the phone first, else PSOhub's, else the last one kept here.
    func descOf(_ s: PageState, _ l: Line, _ d: Int, project: String? = nil) -> String {
        let fromCell = d < l.days.count ? l.days[d].desc : ""
        guard let mon = s.weekMonday else { return fromCell }
        let p = project ?? s.projectOf(l)
        if descLog.isDirty(mon, p, l.task, d) { return descLog.get(mon, p, l.task, d) ?? "" }
        let fromPso = l.row >= 0 ? fromCell : ""
        return fromPso.isEmpty ? (descLog.get(mon, p, l.task, d) ?? "") : fromPso
    }

    func putDesc(_ s: PageState, _ project: String, _ l: Line, _ days: [Int], _ text: String) {
        guard let mon = s.weekMonday, !viewOnly(s) else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for d in days where descOf(s, l, d, project: project).trimmingCharacters(in: .whitespacesAndNewlines) != t {
            descLog.put(mon, project, l.task, d, t)
        }
    }

    /// Descriptions changed on the phone for lines on the week, on days that have hours.
    func dirtyDescs(_ st: PageState? = nil, days: Set<Int>? = nil) -> [(Line, Int)] {
        guard let s = st ?? state, let mon = s.weekMonday else { return [] }
        return descLog.dirty(mon).compactMap { p, t, d in
            if let days, !days.contains(d) { return nil }
            return s.lines.first { $0.task == t && s.projectOf($0) == p && cellHours($0, d) > 0 }.map { ($0, d) }
        }
    }

    func rememberTotals(_ s: PageState) {
        guard let mon = s.mondayDate else { return }
        for d in s.dayLabels.indices {
            let saved = s.lines.reduce(0.0) { $0 + (d < $1.days.count ? $1.days[d].hours : 0) }
            UserDefaults.standard.set(saved, forKey: "total|" + DateUtil.dayString(DateUtil.addDays(mon, d)))
            let waiting = edits.keys.contains { $0.day == d } || !dirtyDescs(s, days: [d]).isEmpty
            Reminders.record(DateUtil.addDays(mon, d), saved: saved, unsaved: waiting)
        }
    }

    func knownHours(_ date: Date) -> Double? {
        if let s = state, let mon = s.mondayDate {
            let d = DateUtil.daysBetween(mon, date)
            if s.dayLabels.indices.contains(d) { return dayHours(s, d) }
        }
        let k = "total|" + DateUtil.dayString(date)
        return UserDefaults.standard.object(forKey: k) == nil ? nil : UserDefaults.standard.double(forKey: k)
    }

    func overfullDays(_ s: PageState) -> [Int] { s.dayLabels.indices.filter { dayHours(s, $0) > 24 } }

    // MARK: - Lines added on the phone

    private func has(_ text: String, _ part: String) -> Bool { part.isEmpty || text.range(of: part, options: .caseInsensitive) != nil }
    private func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// A line that's already on the week and can take p's hours, so PSOhub doesn't get it twice.
    func matchOnWeek(_ p: PendingLine, _ raw: PageState, _ onDays: [Int]) -> Line? {
        func free(_ l: Line) -> Bool {
            onDays.allSatisfy { d in d < l.days.count && !l.days[d].locked && l.days[d].hours == 0 && edits[CellKey(row: l.row, day: d)] == nil }
        }
        var cands: [Line] = []
        for g in raw.groups {
            for l in g.lines where l.row >= 0 {
                let ok: Bool
                if p.isDirect { ok = same(g.title, p.kind) || same(l.task, p.kind) }
                else {
                    ok = !p.code.isEmpty && Rx("^\\s*" + NSRegularExpression.escapedPattern(for: p.code) + "\\b").test(l.task) &&
                        (has(g.title, p.project) || has(l.task, p.project))
                }
                if ok { cands.append(l) }
            }
        }
        return p.isDirect ? cands.first(where: free) : cands.first
    }

    /// Puts a line on this week on the phone only, with its hours if any. PSOhub gets it when Save is tapped.
    func addPendingLine(_ p: PendingLine, _ hours: Double, _ days: Set<Int>, _ t: Times?, quiet: Bool = false, desc: String = "") {
        guard let cur = state else { return }
        guard canEdit(cur) else { return }
        let on = days.isEmpty ? [selectedDay] : days
        let existing = pending.first { $0.sameAs(p) }
        if existing == nil, let real = matchOnWeek(p, pageOnly(cur), []) {
            if !desc.trimmingCharacters(in: .whitespaces).isEmpty { putDesc(cur, cur.projectOf(real), real, Array(on), desc) }
            if hours > 0 { applyHours(cur, real, on, hours, t) }
            if !quiet { toast("\(p.title) is already on this week" + (hours > 0 ? ", so the hours went there." : ".")) }
            return
        }
        let line = existing ?? p
        if existing == nil { pending.append(p) }
        render(cur)
        guard let ns = state, let row = ns.lines.first(where: { $0.row == rowOf(line) }) else { return }
        if !desc.trimmingCharacters(in: .whitespaces).isEmpty { putDesc(ns, line.title, row, Array(on), desc) }
        if hours > 0 { applyHours(ns, row, on, hours, t) }
        if !quiet {
            toast(existing != nil ? "Hours added to \(p.title). Tap Save to send them to PSOhub."
                              : "\(p.title) added on this phone. Tap Save to send it to PSOhub.")
        }
    }

    // MARK: - Deleting a line in PSOhub

    /// Asks, then deletes the line's entries on the `chosen` days that have hours in PSOhub, through each
    /// entry's own Delete in PSOhub's calendar. The line's other days stay. A line with no hours at all
    /// this week is deleted whole, with PSOhub's own delete button. An approved line is never deleted.
    func askDeleteLine(_ l: Line, _ chosen: Set<Int>) {
        guard let cur = state else { return }
        guard canEdit(cur) else { return }
        func dayName(_ d: Int) -> String { d < cur.dayLabels.count ? cur.dayLabels[d] : "day \(d + 1)" }
        if l.approved {
            say("This line can't be deleted", "PSOhub shows \(l.task) as approved, so the app leaves it as it is.")
            return
        }
        let target = chosen.filter { $0 < l.days.count && !l.days[$0].locked && l.days[$0].hours > 0 }.sorted()
        let saved = l.days.reduce(0) { $0 + $1.hours }
        if target.isEmpty {
            if saved > 0 {
                let have = l.days.indices.filter { l.days[$0].hours > 0 && !l.days[$0].locked }.map(dayName).joined(separator: ", ")
                say("Pick a day that has hours", have.isEmpty ? "PSOhub has locked every day of \(l.task) that has hours, so nothing can be deleted."
                    : "Tap the days to delete, then Delete the chosen days from PSOhub. \(l.task) has hours in PSOhub on \(have).")
                return
            }
            if !l.canDelete {
                say("This line can't be deleted", "PSOhub doesn't offer to delete \(l.task), so the app leaves it as it is.")
                return
            }
            let unsaved = edits.keys.filter { $0.row == l.row }.count
            var text = "\(l.task)\n\(cur.projectOf(l))\n\nIt has no hours in PSOhub this week, so the whole line is deleted."
            if unsaved > 0 { text += " The \(plural(unsaved, "change", "changes")) waiting on this phone for it go too." }
            text += "\n\nThis can't be undone from the app. Nothing is submitted for approval."
            confirm("Delete this line from PSOhub?", text, "Delete", destructive: true) { [weak self] in
                Task { await self?.deleteLine(l) }
            }
            return
        }
        let names = target.map(dayName).joined(separator: ", ")
        let hrs = target.reduce(0.0) { $0 + l.days[$1].hours }
        let others = l.days.indices.filter { !target.contains($0) && l.days[$0].hours > 0 }
        var text = "\(l.task)\n\(cur.projectOf(l))\n\nDeletes its \(shortHours(hrs)) h on \(names) in PSOhub."
        if others.isEmpty { text += " The line stays on the week with no hours." }
        else { text += " " + others.map { "\(dayName($0)) (\(shortHours(l.days[$0].hours)) h)" }.joined(separator: ", ") + (others.count == 1 ? " stays as it is." : " stay as they are.") }
        let unsaved = edits.keys.filter { $0.row == l.row && target.contains($0.day) }.count
        if unsaved > 0 { text += " The \(plural(unsaved, "change", "changes")) waiting on this phone for those days go too." }
        text += "\n\nThis can't be undone from the app. Nothing is submitted for approval."
        let title = target.count == 1 ? "Delete \(dayName(target[0])) from this line?" : "Delete \(target.count) days from this line?"
        confirm(title, text, "Delete", destructive: true) { [weak self] in
            Task { await self?.deleteDays(l, target) }
        }
    }

    /// A line's number, like 999.005, when its task starts with one.
    func codeOf(_ l: Line) -> String {
        let first = l.task.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
        return first.first?.isNumber == true ? first : ""
    }

    /// Deletes line `l`'s entries on `days` in PSOhub's calendar, then forgets them on the phone.
    func deleteDays(_ l: Line, _ days: [Int]) async {
        guard let cur = state, let mon = cur.weekMonday else { return }
        func dayName(_ d: Int) -> String { d < cur.dayLabels.count ? cur.dayLabels[d] : "day \(d + 1)" }
        let project = cur.projectOf(l)
        let items: [[String: Any]] = days.map { ["row": l.row, "day": $0, "code": codeOf(l), "project": project, "hours": l.days[$0].hours] }
        let expect = cur.lines.filter { $0.row >= 0 }.reduce(0) { n, ln in n + ln.days.filter { $0.hours > 0 }.count }
        let names = days.map(dayName).joined(separator: ", ")
        let twins = cur.lines.filter { $0.row >= 0 && cur.projectOf($0) == project && $0.task == l.task }.count
        guard let res = await runJob("removeDays", ["monday": mon, "items": items, "expect": expect],
                                     timeout: 45 + 20 * Double(days.count), title: "Deleting \(String(l.task.prefix(30))) on \(names) in PSOhub…") else { return }
        switch res {
        case .failure(let e):
            await refresh()
            say("Nothing was deleted", "PSOhub didn't delete \(l.task) on \(names): \(e.message)")
        case .success(let r):
            var ok: [Int] = []
            var bad: [String] = []
            for o in (r["done"] as? [[String: Any]]) ?? [] {
                let d = (o["day"] as? Int) ?? (o["day"] as? NSNumber)?.intValue ?? -1
                if (o["ok"] as? Bool) ?? false { ok.append(d) } else { bad.append("\(dayName(d)) (\((o["why"] as? String) ?? ""))") }
            }
            forgetDays(cur, l, ok, twins)
            await refresh()
            if bad.isEmpty { toast("Deleted \(l.task) on \(names) from PSOhub.") }
            else {
                say(ok.isEmpty ? "Nothing was deleted" : "Some days weren't deleted",
                    "PSOhub didn't delete \(l.task) on: \(bad.joined(separator: "; "))" + (ok.isEmpty ? "" : "\n\nDeleted: \(ok.map(dayName).joined(separator: ", "))."))
            }
        }
    }

    /// After PSOhub deleted line `l`'s entries on `days`, drops what the phone kept for them.
    func forgetDays(_ cur: PageState, _ l: Line, _ days: [Int], _ twins: Int) {
        guard let mon = cur.weekMonday else { return }
        let project = cur.projectOf(l)
        for d in days {
            if twins <= 1 { timeLog.put(mon, project, l.task, d, nil); descLog.forget(mon, project, l.task, d) }
            for e in meetingsOn(cur, l, d) { meetLog.remove(mon, e.key); meetings.forget(mon, e.key) }
            edits[CellKey(row: l.row, day: d)] = nil
        }
        drafts.save(mon, pending, draftEntries(cur))
        reloadDrafts = true
    }

    func deleteLine(_ l: Line) async {
        guard let cur = state, let gone = lineNames(cur)[l.row] else { return }
        let before = cur.lines.filter { $0.row >= 0 }.count
        let base = String(gone[..<(gone.lastIndex(of: "#") ?? gone.endIndex)])
        let n = Int(gone.split(separator: "#").last ?? "") ?? 1
        let entries = draftEntries(cur)
        let project = cur.projectOf(l)
        let twins = cur.lines.filter { $0.row >= 0 && cur.projectOf($0) == project && $0.task == l.task }.count
        guard let res = await runJob("remove", ["row": l.row, "task": l.task], timeout: 60, title: "Deleting the line in PSOhub…") else { return }
        switch res {
        case .failure(let e):
            await refresh()
            say("Nothing was deleted", "PSOhub didn't delete \(l.task): \(e.message)")
            return
        case .success(let r):
            if !((r["removed"] as? Bool) ?? false) {
                await refresh()
                say("This line can't be deleted", "PSOhub shows \(l.task) as approved, so the app left it as it is.")
                return
            }
        }
        let mon = cur.weekMonday
        if let mon, twins <= 1 {
            for d in l.days.indices { timeLog.put(mon, project, l.task, d, nil); descLog.forget(mon, project, l.task, d) }
        }
        // Changes waiting on the phone follow their own lines; a second copy of the same line moves up one.
        let kept: [DraftEntry] = entries.compactMap { e in
            if e.line == gone { return nil }
            if e.line.hasPrefix(base + "#"), let k = Int(e.line.split(separator: "#").last ?? ""), k > n {
                return DraftEntry(line: "\(base)#\(k - 1)", day: e.day, hours: e.hours)
            }
            return e
        }
        drafts.save(mon, pending, kept)
        edits.removeAll()
        reloadDrafts = true
        screen = .busy("Reading the week again…")
        let (ns, ok) = await bridge.waitFor(15, until: { $0.gridReady && ($0.noLines || $0.lines.count < before) })
        if ok, let ns { render(ns) } else { await refresh() }
        toast("Deleted \(l.task) from PSOhub.")
    }

    func removePending(_ p: PendingLine) {
        guard let cur = state else { return }
        dropPending(cur, p)
        render(pageOnly(cur))
        toast("Removed \(p.title) from this phone.")
    }

    /// Drops a line added on the phone, with its hours, times, descriptions and the meetings put on it.
    func dropPending(_ cur: PageState, _ p: PendingLine) {
        let mon = cur.weekMonday
        if let l = cur.lines.first(where: { $0.row == rowOf(p) }), let mon {
            for d in l.days.indices {
                timeLog.put(mon, cur.projectOf(l), l.task, d, nil)
                descLog.forget(mon, cur.projectOf(l), l.task, d)
                for e in meetingsOn(cur, l, d) { meetLog.remove(mon, e.key); meetings.forget(mon, e.key) }
            }
        }
        let keep = draftEntries(cur).filter { $0.line != "new:" + p.id }
        pending.removeAll { $0.id == p.id }
        drafts.save(mon, pending, keep)
        reloadDrafts = true
    }

    /// The row PSOhub added between two reads of the week.
    func newLineIn(_ old: PageState, _ now: PageState, _ hint: String) -> Line? {
        var seen: [String: Int] = [:]
        for l in old.lines { seen[old.projectOf(l) + "|" + l.task, default: 0] += 1 }
        let fresh = now.lines.filter { l in
            let k = now.projectOf(l) + "|" + l.task
            let c = seen[k] ?? 0
            if c > 0 { seen[k] = c - 1; return false }
            return true
        }
        let code = String(hint.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")
        func fits(_ l: Line) -> Bool { !code.isEmpty && (has(l.task, code) || has(now.projectOf(l), code) || has(l.role, code)) }
        return fresh.first(where: fits) ?? (fresh.count == 1 ? fresh[0] : nil)
            ?? now.lines.last { fits($0) && $0.days.allSatisfy { $0.hours == 0 } }
    }

    /// Moves a phone line's hours onto `real`, the line PSOhub now has, and forgets the phone line.
    func mergeInto(_ p: PendingLine, _ cur: PageState, _ ns: PageState, _ real: Line) {
        let entries = draftEntries(cur)
        let pid = "new:" + p.id
        if let mon = cur.weekMonday {
            for e in entries where e.line == pid {
                if let t = timeLog.get(mon, p.title, p.task, e.day) { timeLog.put(mon, ns.projectOf(real), real.task, e.day, t) }
            }
            for d in cur.dayLabels.indices { descLog.move(mon, from: p.title, p.task, to: ns.projectOf(real), real.task, d) }
        }
        pending.removeAll { $0.id == p.id }
        let realName = lineNames(pageOnly(ns))[real.row]
        let moved = entries.compactMap { e -> DraftEntry? in
            if e.line != pid { return e }
            return realName.map { DraftEntry(line: $0, day: e.day, hours: e.hours) }
        }
        drafts.save(cur.weekMonday, pending, moved)
        reloadDrafts = true
        render(ns)
    }

    // MARK: - Running a step on PSOhub's page

    /// Runs one job on PSOhub's page with a progress box. Nil when another job is still running.
    func runJob(_ name: String, _ args: [String: Any], timeout: TimeInterval, title: String,
                canStop: Bool = false, retries: Int = 0) async -> Result<[String: Any], PsoBridge.JobError>? {
        if jobRunning { toast("PSOhub is still busy with the last step. Try again in a moment."); return nil }
        jobTitle = title
        jobStep = ""
        jobCanStop = canStop
        let r = await bridge.runJob(name, args, timeout: timeout, retries: retries) { [weak self] step in
            if !step.trimmingCharacters(in: .whitespaces).isEmpty { self?.jobStep = step }
        }
        jobTitle = nil
        jobCanStop = false
        return r
    }

    func stopJob() {
        bridge.stopJob()
        jobStep = "Stopping after this project…"
    }

    func formValue(_ r: [String: Any], _ name: String) -> String {
        let fields = ((r["form"] as? [String: Any])?["fields"] as? [[String: Any]]) ?? []
        return fields.first { $0.str("name") == name }?.str("value") ?? ""
    }

    /// Asks PSOhub for one list on its Add new line form and keeps it on the phone.
    /// Returns the choices, and the customer PSOhub filled in for an internal line.
    func loadOptions(kind: String, field: String, customer: String, project: String) async -> (opts: [String], customer: String?)? {
        let tab = kind == "Internal" ? "Internal" : "Project"
        var args: [String: Any] = ["kind": tab, "tab": tab, "field": field]
        if !customer.isEmpty { args["customer"] = customer }
        if !project.isEmpty && field == "Line ID" { args["project"] = project }
        guard let res = await runJob("options", args, timeout: 90, title: "Loading \(field == "Line ID" ? "line ID" : field.lowercased()) list from PSOhub…", retries: 2) else { return nil }
        switch res {
        case .failure(let e):
            say("PSOhub didn't finish", e.message + "\n\nTap ⟳ to reload the week and check it.")
            return nil
        case .success(let r):
            var seen = Set<String>()
            let opts = r.strings("options").filter { !Rx("^[-\\s]*$").test($0) && seen.insert($0).inserted }
            var cust: String?
            if customer.isEmpty && tab == "Internal" {
                let c = formValue(r, "Customer")
                if !c.trimmingCharacters(in: .whitespaces).isEmpty { cust = c; catalog.mergeCustomers("Internal", [c]) }
            }
            let c = cust ?? customer
            switch field {
            case "Customer": if !opts.isEmpty { catalog.mergeCustomers(tab, opts) }
            case "Project": if !c.isEmpty && !opts.isEmpty { catalog.mergeProjects(tab, c, opts) }
            default: if !opts.isEmpty { catalog.mergeLines(tab, c, project, opts, role: formValue(r, "Project role")) }
            }
            objectWillChange.send()
            return (opts, cust)
        }
    }

    // MARK: - Saving to PSOhub

    func saveMenu() {
        guard let s = state else { return }
        let n = unsavedCount
        if n == 0 { toast("Everything is saved in PSOhub."); return }
        if s.fromPhone > 0 { canEdit(s); return }
        if let mon = s.mondayDate, WeekLock.locked(mon) {
            say("This week is read only", "\(WeekLock.reason(mon)) The changes kept on this phone for it can't go to PSOhub. Tap Undo all to see them and remove them.")
            return
        }
        let day = selectedDay
        let dayDescs = dirtyDescs(s, days: [day])
        let dayEdits = edits.keys.filter { $0.day == day }.count
        let dayDescN = dayDescs.filter { edits[CellKey(row: $0.0.row, day: $0.1)] == nil }.count
        let dayTimes = timesDirty(s, days: [day]).filter { l, d in
            edits[CellKey(row: l.row, day: d)] == nil && !dayDescs.contains { $0.0.row == l.row && $0.1 == d }
        }.count
        let onDay = dayEdits + dayDescN + dayTimes
        var actions: [AppAlert.Action] = []
        if onDay > 0 {
            let name = day < s.dayLabels.count ? s.dayLabels[day] : "this day"
            actions.append(.init(label: "Save \(name) only (\(onDay))") { [weak self] in self?.bulkSave([day]) })
        }
        actions.append(.init(label: "Save the whole week (\(n))") { [weak self] in self?.bulkSave(Set(s.dayLabels.indices)) })
        actions.append(.init(label: "Cancel", role: .cancel, run: {}))
        alert = AppAlert(title: "Save to PSOhub", message: "Nothing is submitted for approval.", actions: actions)
    }

    /// Adds the phone's new lines to PSOhub, then types in the hours for `days`, all in one go.
    func bulkSave(_ days: Set<Int>) {
        guard let s = state else { return }
        guard canEdit(s) else { return }
        let whole = days.count >= s.dayLabels.count
        let lines = pending.filter { p in
            let r = rowOf(p)
            return edits.keys.contains { $0.row == r && days.contains($0.day) } || (whole && !edits.keys.contains { $0.row == r })
        }
        let count = edits.keys.filter { days.contains($0.day) }.count
        let descN = dirtyDescs(s, days: days).count
        let timeN = timesToSend(s, days)
        if lines.isEmpty && count == 0 && descN == 0 && timeN == 0 { toast("Nothing to save on that day."); return }
        let over = overfullDays(s).filter { days.contains($0) }
        if !over.isEmpty {
            say("Too many hours", over.map { s.dayLabels[$0] }.joined(separator: ", ") + " would be over 24 hours. Please fix it first.")
            return
        }
        let scope = whole ? "the week of \(s.weekLabel)" : (days.first.flatMap { $0 < s.dayLabels.count ? s.dayLabels[$0] : nil } ?? "that day")
        var msg = ""
        if !lines.isEmpty {
            msg += "Adds \(lines.count) new \(plural(lines.count, "line", "lines")) to PSOhub:\n"
            for l in lines { msg += "• " + [l.title, l.isDirect ? "" : l.lineId].filter { !$0.isEmpty }.joined(separator: ", ") + "\n" }
        }
        if count > 0 { msg += (lines.isEmpty ? "" : "\n") + "Saves \(count) \(plural(count, "entry", "entries")) for \(scope).\n" }
        if descN > 0 { msg += "Sends \(descN) \(plural(descN, "description", "descriptions")), then reads \(descN == 1 ? "it" : "them") back to check PSOhub kept \(descN == 1 ? "it" : "them").\n" }
        if timeN > 0 { msg += "Sets the start and end time of \(timeN) \(plural(timeN, "entry", "entries")) in PSOhub's calendar.\n" }
        msg += "\nNothing is submitted for approval."
        let ids = lines.map { $0.id }
        confirm("Save to PSOhub?", msg, "Save") { [weak self] in Task { await self?.runSave(ids, days) } }
    }

    private func runSave(_ ids: [String], _ days: Set<Int>) async {
        for (i, id) in ids.enumerated() {
            guard let p = pending.first(where: { $0.id == id }), let cur = state else { continue }
            let raw = pageOnly(cur)
            let r = rowOf(p)
            if let hit = matchOnWeek(p, raw, edits.keys.filter { $0.row == r }.map { $0.day }) {
                mergeInto(p, cur, raw, hit)
                continue
            }
            let name = [p.title, p.isDirect ? "" : p.lineId].filter { !$0.isEmpty }.joined(separator: ", ")
            let title = ids.count > 1 ? "Adding line \(i + 1) of \(ids.count) to PSOhub…" : "Adding the line to PSOhub…"
            let res: Result<[String: Any], PsoBridge.JobError>?
            if p.isDirect {
                res = await runJob("direct", ["kind": p.kind], timeout: 60, title: title)
            } else {
                var args: [String: Any] = ["tab": p.tab.isEmpty ? "Project" : p.tab, "project": p.project, "line": p.lineId, "create": true]
                if !p.customer.isEmpty { args["customer"] = p.customer }
                res = await runJob("add", args, timeout: 120, title: title)
            }
            guard let res else { return }
            if case .failure(let e) = res { await stopSave("PSOhub didn't add \(name): \(e.message)"); return }
            screen = .busy("Loading the week…")
            let (ns, ok) = await bridge.waitFor(20, until: { $0.gridReady && $0.lines.count > raw.lines.count })
            guard ok, let ns else { await stopSave("PSOhub didn't show the new line \(name)."); return }
            guard let l = newLineIn(raw, ns, p.isDirect ? p.kind : p.lineId) else {
                // It's in PSOhub now, so don't add it again; its hours need entering on the week.
                let keep = draftEntries(cur).filter { $0.line != "new:" + p.id }
                pending.removeAll { $0.id == p.id }
                drafts.save(cur.weekMonday, pending, keep)
                await stopSave("PSOhub added \(name), but the app couldn't tell which row is new. Enter its hours on the week.")
                return
            }
            mergeInto(p, cur, ns, l)
        }
        await saveDays(days)
    }

    private func stopSave(_ why: String) async {
        reloadDrafts = true
        await refresh()
        say("Saving stopped", why + "\n\nYour hours are still on this phone. Tap Save to try again.")
    }

    /// Types the hours for `days` into PSOhub's grid, one at a time, then checks them.
    private func saveDays(_ days: Set<Int>) async {
        guard let s = state else { return }
        let queue = edits.filter { days.contains($0.key.day) && $0.key.row >= 0 }
            .sorted { ($0.key.row, $0.key.day) < ($1.key.row, $1.key.day) }.map { ($0.key, $0.value) }
        var failed: [String] = []
        if queue.isEmpty { await saveDescs(days, &failed, linesOnly: true); return }
        screen = .busy("Saving \(queue.count) \(plural(queue.count, "entry", "entries"))…")
        for (key, hours) in queue {
            let r = await bridge.setCell(key.row, key.day, fmtHours(hours))
            if r != "ok" { failed.append("\(describe(s, key)) (\(r ?? "no answer"))") }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let (ns, ok) = await bridge.waitFor(10, until: { $0.gridReady })
        guard ok, let ns else { await refresh(); return }
        for (key, hours) in queue {
            let got = ns.lines.first { $0.row == key.row }.flatMap { key.day < $0.days.count ? $0.days[key.day].hours : nil }
            if let got, abs(got - hours) <= 0.001 {
                edits.removeValue(forKey: key)
            } else {
                let label = describe(ns, key)
                if !failed.contains(where: { $0.hasPrefix(label) }) { failed.append("\(label) (shows \(got.map(fmtHours) ?? "nothing"))") }
            }
        }
        render(ns)
        await saveDescs(days, &failed, linesOnly: false)
    }

    /// Sends the descriptions changed on the phone, one at a time, through PSOhub's Edit description box,
    /// then again through the calendar's Edit registration box (which also holds the description, and would put
    /// the old one back when the time is saved) while setting the start and end times, and then reads them back.
    /// Only a description PSOhub shows is marked as saved.
    private func saveDescs(_ days: Set<Int>, _ failed: inout [String], linesOnly: Bool) async {
        var sent = 0
        var work: [(Line, Int)] = []
        var texts: [CellKey: String] = [:]
        var gridWhy: [CellKey: String] = [:]
        var calWhy: [CellKey: String] = [:]
        if let s = state, let mon = s.weekMonday {
            work = dirtyDescs(s, days: days).filter { $0.0.row >= 0 }
            for (i, (l, d)) in work.enumerated() {
                let key = CellKey(row: l.row, day: d)
                let text = descLog.get(mon, s.projectOf(l), l.task, d) ?? ""
                texts[key] = text
                let title = work.count > 1 ? "Saving description \(i + 1) of \(work.count)…" : "Saving the description…"
                let res = await runJob("describe", ["row": l.row, "day": d, "text": text], timeout: 45, title: title)
                switch res {
                case .success?: break
                case .failure(let e)?: gridWhy[key] = e.message
                case nil: gridWhy[key] = "busy"
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        sent += await syncTimes(days, &failed, ran: !work.isEmpty || !linesOnly, descs: texts, descWhy: &calWhy)
        if !work.isEmpty {
            await checkDescs(work, texts, gridWhy, calWhy, &failed)
            sent += work.count
        }
        if sent > 0 || linesOnly { reloadDrafts = true; await refresh() }
        if failed.isEmpty {
            let left = unsavedCount
            let what = linesOnly && sent == 0 ? "The new lines are in PSOhub." : "Saved in PSOhub."
            toast(what + (left > 0 ? " \(left) more \(plural(left, "change is", "changes are")) still on this phone."
                                   : " Submit for approval there when the week is done."))
        } else {
            say("Some changes didn't save", failed.joined(separator: "\n") +
                "\n\nThey're still on this phone. Tap Save to try again, or Open PSOhub to check them on PSOhub's own page.")
        }
    }

    /// Reads back from PSOhub the descriptions just sent, after loading the week again from PSOhub (next week and
    /// back), so what it shows is what PSOhub kept. A description PSOhub shows as sent is marked saved; any other
    /// stays on the phone as unsaved, and `failed` says what PSOhub shows instead.
    private func checkDescs(_ work: [(Line, Int)], _ texts: [CellKey: String], _ gridWhy: [CellKey: String],
                            _ calWhy: [CellKey: String], _ failed: inout [String]) async {
        guard let s0 = state, let mon = s0.weekMonday else { return }
        let label0 = s0.weekLabel
        screen = .busy("Loading the week again from PSOhub…")
        var s = s0
        if await bridge.week(1) == "ok" {
            _ = await bridge.waitFor(20, until: { $0.gridReady && $0.weekLabel != label0 })
            _ = await bridge.week(-1)
            let (ns, ok) = await bridge.waitFor(25, until: { $0.gridReady && $0.weekLabel == label0 })
            guard ok, let ns else {
                failed.append("PSOhub didn't come back to the week of \(label0), so the descriptions weren't checked")
                return
            }
            s = ns
        } else {
            let (ns, ok) = await bridge.waitFor(10, until: { $0.gridReady })
            if ok, let ns { s = ns }
        }
        var items: [[String: Any]] = []
        var lines: [Line] = []
        let dayset = Set(work.map { $0.1 })
        for (l0, d) in work {
            let l = s.lines.first { $0.row >= 0 && $0.task == l0.task && s.projectOf($0) == s0.projectOf(l0) } ?? l0
            lines.append(l)
            items.append(["row": l.row, "day": d, "code": codeOf(l), "project": s.projectOf(l), "hours": cellHours(l, d)])
        }
        let expect = s.lines.filter { $0.row >= 0 }.reduce(0) { n, l in n + dayset.filter { cellHours(l, $0) > 0 }.count }
        let args: [String: Any] = ["monday": mon, "items": items, "days": dayset.sorted(), "expect": expect]
        let title = work.count > 1 ? "Checking the \(work.count) descriptions in PSOhub…" : "Checking the description in PSOhub…"
        let res = await runJob("readDescs", args, timeout: 30 + 25 * Double(items.count), title: title)
        var read: [[String: Any]] = []
        var err: String? = nil
        switch res {
        case .success(let r)?: read = (r["read"] as? [[String: Any]]) ?? []
        case .failure(let e)?: err = e.message
        case nil: err = "busy"
        }
        for (i, (l0, d)) in work.enumerated() {
            let key0 = CellKey(row: l0.row, day: d)
            let want = texts[key0] ?? ""
            let o: [String: Any]? = i < read.count ? read[i] : nil
            let seen: [String?] = ["grid", "cal"].map { f in o?[f] as? String }
            let label = describe(s, CellKey(row: lines[i].row, day: d))
            switch DescCheck.kept(want, seen) {
            case true?:
                descLog.sent(mon, s0.projectOf(l0), l0.task, d)
            case false?:
                let old = DescCheck.other(want, seen)
                let shown = old.isEmpty ? "no description" : "\u{201C}" + String(old.prefix(60)) + (old.count > 60 ? "…" : "") + "\u{201D}"
                let why = gridWhy[key0] ?? calWhy[key0]
                failed.append("Description, \(label): PSOhub still shows \(shown)" + (why.map { " (\($0))" } ?? ""))
            case nil:
                let why = err ?? [o?["gridWhy"] as? String, o?["calWhy"] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? "no answer"
                failed.append("Description, \(label): couldn't check it in PSOhub (\(why))")
            }
        }
    }

    // MARK: - Start and end times in PSOhub's calendar

    /// The start and end PSOhub should show for an entry: its start time on the phone, running for the
    /// entry's hours. PSOhub has no break, so an entry with a break ends earlier there. An entry made of
    /// several meetings starts at the first one. Nil when the phone has no time for it.
    func wantedTimes(_ s: PageState, _ l: Line, _ d: Int) -> Times? {
        let h = cellHours(l, d)
        guard h > 0, let start = timesOf(s, l, d)?.start ?? meetingsOn(s, l, d).map({ $0.start }).min() else { return nil }
        return Times(start: start, end: start + Int((h * 60).rounded()))
    }

    /// Entries on PSOhub's week whose start and end on the phone differ from what PSOhub's calendar last showed.
    func timesDirty(_ st: PageState? = nil, days: Set<Int>? = nil) -> [(Line, Int)] {
        guard let s = st ?? state, let mon = s.weekMonday else { return [] }
        var out: [(Line, Int)] = []
        for l in s.lines where l.row >= 0 {
            for d in l.days.indices where (days == nil || days!.contains(d)) && !l.days[d].locked {
                guard let w = wantedTimes(s, l, d) else { continue }
                let p = timeLog.pso(mon, s.projectOf(l), l.task, d)
                if p == nil || p!.start != w.start || p!.end != w.end { out.append((l, d)) }
            }
        }
        return out
    }

    /// How many entries a Save of `days` sets the times of: those changed here, plus new hours that have a time.
    func timesToSend(_ s: PageState, _ days: Set<Int>) -> Int {
        guard let mon = s.weekMonday else { return 0 }
        var keys = Set(timesDirty(s, days: days).map { CellKey(row: $0.0.row, day: $0.1) })
        for (k, h) in edits where k.row >= 0 && days.contains(k.day) && h > 0 {
            guard let l = s.lines.first(where: { $0.row == k.row }) else { continue }
            if timesOf(s, l, k.day) != nil || timeLog.get(mon, s.projectOf(l), l.task, k.day) != nil { keys.insert(k) }
        }
        return keys.count + pending.filter { p in let r = rowOf(p); return edits.keys.contains { $0.row == r && days.contains($0.day) } }.count
    }

    /// After the hours are in, sets each entry's start and end in PSOhub's Calendar view where the phone has
    /// other times, then reads every entry's times back, so the week shows on the phone what PSOhub shows.
    /// `ran` says hours or descriptions went to PSOhub, which is worth a read even when no time changed.
    /// Returns 1 when PSOhub's page was used, so the week gets reloaded.
    private func syncTimes(_ days: Set<Int>, _ failed: inout [String], ran: Bool) async -> Int {
        var none: [CellKey: String] = [:]
        return await syncTimes(days, &failed, ran: ran, descs: [:], descWhy: &none)
    }

    /// The same, also writing `descs` into each entry's calendar box; `descWhy` gets why one didn't go in.
    private func syncTimes(_ days: Set<Int>, _ failed: inout [String], ran: Bool,
                           descs: [CellKey: String], descWhy: inout [CellKey: String]) async -> Int {
        guard let s = state, let mon = s.weekMonday else { return 0 }
        let work = timesDirty(s, days: days)
        if work.isEmpty && descs.isEmpty && !ran { return 0 }
        var items: [[String: Any]] = []
        var timed = Set<CellKey>()
        for (l, d) in work {
            guard let w = wantedTimes(s, l, d) else { continue }
            let key = CellKey(row: l.row, day: d)
            var o: [String: Any] = ["row": l.row, "day": d, "code": codeOf(l), "project": s.projectOf(l), "hours": cellHours(l, d), "start": w.start]
            if let t = descs[key] { o["desc"] = t }
            items.append(o)
            timed.insert(key)
        }
        // Descriptions on entries whose time stays: the calendar's box gets the new description too.
        for (k, text) in descs where !timed.contains(k) {
            guard let l = s.lines.first(where: { $0.row == k.row }), cellHours(l, k.day) > 0 else { continue }
            items.append(["row": l.row, "day": k.day, "code": codeOf(l), "project": s.projectOf(l), "hours": cellHours(l, k.day), "desc": text])
        }
        let timeN = timed.count
        let expect = s.lines.filter { $0.row >= 0 }.reduce(0) { n, l in n + days.filter { cellHours(l, $0) > 0 }.count }
        let args: [String: Any] = ["monday": mon, "items": items, "days": days.sorted(), "expect": expect]
        let title = timeN > 0 ? "Setting \(timeN) start and end \(plural(timeN, "time", "times")) in PSOhub…"
            : !descs.isEmpty ? "Putting the \(plural(descs.count, "description", "descriptions")) in PSOhub's calendar…"
            : "Reading PSOhub's times…"
        let res = await runJob("times", args, timeout: 45 + 15 * Double(items.count), title: title)
        switch res {
        case .success(let r)?:
            applyPsoTimes(s, r, &failed, timed: timed)
            for o in (r["set"] as? [[String: Any]]) ?? [] {
                let k = CellKey(row: o.int("row"), day: o.int("day"))
                if descs[k] != nil, !o.bool("ok") { descWhy[k] = o.str("why") }
            }
        case .failure(let e)?:
            if timeN > 0 { failed.append("Start and end times (\(e.message))") }
            for k in descs.keys { descWhy[k] = e.message }
        case nil:
            if timeN > 0 { failed.append("Start and end times (busy)") }
            for k in descs.keys { descWhy[k] = "busy" }
        }
        return 1
    }

    /// Keeps what PSOhub's calendar shows: the times it took, and every other entry's times where it's clear which line it is.
    func applyPsoTimes(_ s: PageState, _ r: [String: Any], _ failed: inout [String], timed: Set<CellKey>? = nil) {
        guard let mon = s.weekMonday else { return }
        func num(_ o: [String: Any], _ k: String) -> Double { (o[k] as? NSNumber)?.doubleValue ?? Double(o.str(k)) ?? 0 }
        var pool = (r["entries"] as? [[String: Any]]) ?? []
        var handled = Set<CellKey>()
        for o in (r["set"] as? [[String: Any]]) ?? [] {
            let row = o.int("row"), d = o.int("day")
            guard let l = s.lines.first(where: { $0.row == row }) else { continue }
            handled.insert(CellKey(row: row, day: d))
            let p = s.projectOf(l)
            if o.bool("ok") {
                let t = Times(start: o.int("start"), end: o.int("end"))
                timeLog.putPso(mon, p, l.task, d, t)
                if timeLog.get(mon, p, l.task, d) == nil { timeLog.put(mon, p, l.task, d, t) }
                if let i = pool.firstIndex(where: { $0.int("day") == d && $0.int("start") == t.start && $0.int("end") == t.end }) { pool.remove(at: i) }
            } else if timed == nil || timed!.contains(CellKey(row: row, day: d)) {
                failed.append("Start and end time, \(describe(s, CellKey(row: row, day: d))) (\(o.str("why")))")
            }
        }
        // Every other entry: only where one line and one calendar entry fit (same day, project and hours).
        func squash(_ x: String) -> String {
            x.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        // Absence and holiday entries have no project: the calendar shows only "Absence" or "Holiday".
        func leaveKind(_ x: String) -> String {
            let t = squash(x)
            if t.range(of: "\\bholiday", options: .regularExpression) != nil { return "holiday" }
            if t.range(of: "\\b(absence|absent|leave|sick|vacation)\\b", options: .regularExpression) != nil { return "absence" }
            return ""
        }
        func fits(_ title: String, _ e: [String: Any]) -> Bool {
            let a = squash(title), b = squash(e.str("project")), c = squash(e.str("customer") + " " + e.str("project"))
            if a.isEmpty { return true }
            if b.isEmpty { let k = leaveKind(title); return !k.isEmpty && k == leaveKind(e.str("customer")) }
            return a == b || a.contains(b) || b.contains(a) || c.contains(a)
        }
        let lines = s.lines.filter { $0.row >= 0 }
        for d in Set(pool.map { $0.int("day") }).sorted() {
            for l in lines where !handled.contains(CellKey(row: l.row, day: d)) {
                let h = cellHours(l, d)
                guard h > 0 else { continue }
                let p = s.projectOf(l)
                let mine = pool.filter { $0.int("day") == d && fits(p, $0) && abs(num($0, "hours") - h) < 0.01 }
                let rivals = lines.filter { o in
                    o.row != l.row && abs(cellHours(o, d) - h) < 0.01 && mine.contains { fits(s.projectOf(o), $0) }
                }.count
                guard mine.count == 1, rivals == 0 else { continue }
                let e = mine[0]
                let t = Times(start: e.int("start"), end: e.int("end"))
                let w = wantedTimes(s, l, d)
                let old = timeLog.pso(mon, p, l.task, d)
                let changedHere = w != nil && (old == nil || old!.start != w!.start || old!.end != w!.end)
                timeLog.putPso(mon, p, l.task, d, t)
                // A time changed on the phone and not yet sent stays; otherwise the phone shows PSOhub's.
                if !changedHere && (w == nil || w!.start != t.start || w!.end != t.end) { timeLog.put(mon, p, l.task, d, t) }
                if let i = pool.firstIndex(where: { $0.int("day") == e.int("day") && $0.int("start") == t.start && $0.int("end") == t.end && $0.str("project") == e.str("project") }) {
                    pool.remove(at: i)
                }
            }
        }
    }

    func describe(_ s: PageState, _ key: CellKey) -> String {
        let l = s.lines.first { $0.row == key.row }
        let day = key.day < s.dayLabels.count ? s.dayLabels[key.day] : "day \(key.day + 1)"
        return "\(l.map { String($0.task.prefix(40)) } ?? "Line \(key.row + 1)"), \(day)"
    }

    /// Undo all: opens the list of every change on the phone for this week.
    func undoAll() {
        if unsavedCount == 0 { toast("Nothing is waiting on this phone for this week."); return }
        sheet = .undo
    }

    /// Puts one entry back the way PSOhub has it: its description and start and end time. Meetings put on it go too
    /// when they are what made its time differ. Call it after the entry's hours change is dropped.
    func revertCell(_ s: PageState, _ l: Line, _ d: Int) {
        guard let mon = s.weekMonday else { return }
        let p = s.projectOf(l)
        if descLog.isDirty(mon, p, l.task, d) { descLog.revert(mon, p, l.task, d) }
        func stillDirty() -> Bool { timesDirty(s, days: [d]).contains { $0.0.row == l.row } }
        if l.row < 0 { timeLog.put(mon, p, l.task, d, nil) }
        else if stillDirty() { timeLog.put(mon, p, l.task, d, timeLog.pso(mon, p, l.task, d)) }
        // Up to 1.9.16 this step was missing: a meeting's time on a line already in PSOhub kept the entry
        // "changed" for good when PSOhub's calendar had no time for it, so Undo all never got to zero.
        if l.row < 0 || stillDirty() { for e in meetingsOn(s, l, d) { meetLog.remove(mon, e.key); meetings.forget(mon, e.key) } }
        if stillDirty(), let w = wantedTimes(s, l, d) { timeLog.putPso(mon, p, l.task, d, w) }
    }

    /// Drops one change from the phone. PSOhub isn't touched.
    func discard(_ u: Unsaved) {
        guard let s = state else { return }
        guard let d = u.day, u.kind != .newLine else {
            if let p = pendingAt(u.row) { dropPending(s, p) }
            render(pageOnly(s))
            return
        }
        edits.removeValue(forKey: CellKey(row: u.row, day: d))
        if let l = s.lines.first(where: { $0.row == u.row }) { revertCell(s, l, d) }
        if let p = pendingAt(u.row), !edits.keys.contains(where: { $0.row == u.row }) {
            dropPending(s, p); render(pageOnly(s)); return
        }
        persistDrafts(s)
        render(s)
    }

    /// Drops every change kept on the phone for the week: hours, new lines, descriptions, times and the meetings put on them.
    func undoWeek() {
        guard let s = state else { return }
        let mon = s.weekMonday
        edits.removeAll()
        if let mon {
            for p in pending {
                guard let l = s.lines.first(where: { $0.row == rowOf(p) }) else { continue }
                for d in l.days.indices {
                    timeLog.put(mon, s.projectOf(l), l.task, d, nil)
                    descLog.forget(mon, s.projectOf(l), l.task, d)
                    for e in meetingsOn(s, l, d) { meetLog.remove(mon, e.key); meetings.forget(mon, e.key) }
                }
            }
            for (p, t, d) in descLog.dirty(mon) { descLog.revert(mon, p, t, d) }
            for l in s.lines where l.row >= 0 { for d in l.days.indices { revertCell(s, l, d) } }
        }
        pending.removeAll()
        drafts.save(mon, [], [])
        reloadDrafts = true
        render(pageOnly(s))
    }

    /// What an unsaved change is, in words: the line, the day and project, and what changed.
    func unsavedText(_ s: PageState, _ u: Unsaved) -> (title: String, sub: String, what: String) {
        let l = s.lines.first { $0.row == u.row }
        let p = pendingAt(u.row)
        let title = (l?.task).flatMap { $0.isEmpty ? nil : $0 } ?? p?.title ?? "Line"
        let head = l.map { s.projectOf($0) } ?? p?.title ?? ""
        let day: String? = u.day.map { d in s.mondayDate.map { DateUtil.format(DateUtil.addDays($0, d), "EEE d MMM") } ?? (d < s.dayLabels.count ? s.dayLabels[d] : "") }
        let what: String
        switch u.kind {
        case .hours:
            let h = edits[CellKey(row: u.row, day: u.day ?? 0)] ?? 0
            let was = (l.flatMap { (u.day ?? 0) < $0.days.count ? $0.days[u.day ?? 0].hours : nil }) ?? 0
            if h <= 0 { what = "Hours removed (\(shortHours(was)) h in PSOhub)" }
            else if u.row < 0 || was <= 0 { what = "\(shortHours(h)) h added" }
            else { what = "\(shortHours(was)) h changed to \(shortHours(h)) h" }
        case .newLine: what = "New line, no hours yet"
        case .desc: what = "Description changed"
        case .times:
            if let l, let w = wantedTimes(s, l, u.day ?? 0) { what = "Start and end set to \(DateUtil.clock(w.start)) to \(DateUtil.clock(w.end))" }
            else { what = "Start and end time changed" }
        }
        return (title, [day ?? "", head].filter { !$0.isEmpty }.joined(separator: " · "), what)
    }

    // MARK: - Reset app

    func resetApp() {
        let waiting = !drafts.weeks().isEmpty || unsavedCount > 0
        confirm("Reset app?",
                "This removes everything the app keeps on this phone: your saved email and password, the lists from PSOhub, the copies of weeks, start and end times, descriptions, meetings and reminder settings."
                + (waiting ? " Changes not saved to PSOhub yet are lost too." : "")
                + "\n\nThe app stays on the phone. You sign in again after this. Nothing in PSOhub changes.",
                "Reset app", destructive: true) { [weak self] in self?.wipeEverything() }
    }

    func wipeEverything() {
        bridge.cancelWaits()
        if jobRunning { bridge.stopJob() }
        sheet = nil
        Reminders.cancelAll()
        Wipe.everything()
        catalog.clear()
        triedAutoLogin = true
        pulledThisLaunch = false
        edits.removeAll()
        pending.removeAll()
        draftsLoaded = false
        draftsWeek = nil
        shownWeek = nil
        loadingCopy = false
        state = nil
        screen = .login(nil)
        Task {
            self.bridge.stopLoading()
            await self.bridge.clearSession()
            self.bridge.load()
            Reminders.schedule()
            self.toast("The app was reset. Sign in to start again.")
        }
    }

    // MARK: - Lists from PSOhub

    /// Reads customers, projects and line IDs from PSOhub and keeps them on the phone. Only what is missing is read,
    /// unless `full` asks to read it all again. `auto` is the quiet pull after sign-in.
    func syncAll(auto: Bool = false, full: Bool = false) async {
        guard state != nil else { if !auto { toast("Open your timesheet first.") }; return }
        let fresh = full || catalog.projectCount == 0
        let recheck = auto && !fresh && catalog.complete
        if recheck && Date().timeIntervalSince(catalog.updatedAt) < 3600 { return }
        let linesBefore = catalog.lineCount, projectsBefore = catalog.projectCount
        let title = full ? "Reading everything from PSOhub again…"
            : fresh ? "Getting your customers, projects and line IDs from PSOhub…"
            : recheck ? "Checking PSOhub for new projects…" : "Getting what's missing from PSOhub…"
        func args(_ tab: String) -> [String: Any] {
            if fresh { return ["tab": tab] }
            var a = catalog.pullArgs(tab, recheck: recheck)
            if recheck { a["fastOnly"] = true } else if !auto { a["refresh"] = true }
            return a
        }
        func finish(_ note: String?) async {
            await refresh("Loading the week…")
            // A pull you ask for also reads the shown week's descriptions from PSOhub.
            if !auto && !(note?.hasPrefix("Stopped") ?? false), let ns = state { await readWeekDescs(ns) }
            let newProjects = catalog.projectCount - projectsBefore, newLines = catalog.lineCount - linesBefore
            if note != nil && auto { toast("Some of PSOhub's lists didn't answer at sign-in. Pull everything (menu ⋯) reads just those.") }
            else if let note { say("Lists from PSOhub", note) }
            else if fresh { toast("Saved \(catalog.projectCount) projects and \(catalog.lineCount) line IDs on this phone.") }
            else if newProjects <= 0 && newLines <= 0 {
                if !auto { toast("Everything is already on this phone: \(catalog.projectCount) projects, \(catalog.lineCount) line IDs.") }
            } else {
                toast("Added \(max(newProjects, 0)) projects and \(max(newLines, 0)) line IDs. \(catalog.projectCount) projects are on this phone.")
            }
        }
        guard let res = await runJob("catalog", args("Project"), timeout: 15 * 60, title: title, canStop: true, retries: 2) else { return }
        let r: [String: Any]
        switch res {
        case .failure(let e):
            await refresh()
            // The quiet pull at sign-in never stops you with a message: the lists already on the phone are used.
            if auto { toast("PSOhub's lists didn't load just now. The app uses the lists on this phone; pull again from ⋯ when you like."); return }
            say(fresh ? "Lists didn't load" : "Some lists didn't load",
                e.message + "\n\nWhat was already on the phone is kept. Try again from ⋯ > Pull everything from PSOhub.")
            return
        case .success(let v): r = v
        }
        _ = catalog.applyPull("Project", r, full: fresh || (r.bool("refreshed") && r.bool("fast")))
        if r.bool("stopped") { await finish("Stopped. Everything read so far is kept, and the next pull carries on from there."); return }
        var missed: [String] = [], kept: [String] = [], busy = 0
        func collect(_ res: [String: Any], _ prefix: String) {
            let why = res["why"] as? [String: Any]
            for k in res.strings("skipped") {
                var reason = (why?[k] as? String) ?? ""
                if reason.hasPrefix("form: ") { reason = String(reason.dropFirst(6)) }
                reason = reason.trimmingCharacters(in: .whitespaces)
                missed.append(prefix + k + (reason.isEmpty ? "" : ": " + String(reason.prefix(90))))
            }
            kept += res.strings("kept").map { prefix + $0 }
            busy += res.int("busy")
        }
        collect(r, "")
        guard let res2 = await runJob("catalog", args("Internal"), timeout: 5 * 60, title: "Getting internal projects…", canStop: true, retries: 2) else { return }
        switch res2 {
        case .failure(let e):
            await finish("Customer projects were saved, but internal projects didn't load: \(e.message)")
        case .success(let r2):
            _ = catalog.applyPull("Internal", r2, full: fresh || (r2.bool("refreshed") && r2.bool("fast")))
            collect(r2, "Internal / ")
            let n = missed.count
            let busyNote = busy > 0 ? "PSOhub said it was busy \(busy) \(plural(busy, "time", "times")), so the app slowed down and waited. " : ""
            let keptNote = kept.isEmpty ? "" :
                "\(kept.count) \(plural(kept.count, "customer", "customers")) didn't answer this time, so the lists already on the phone were kept: " +
                kept.prefix(6).joined(separator: ", ") + (kept.count > 6 ? " and \(kept.count - 6) more" : "") + "."
            if n > 0 {
                await finish("PSOhub didn't answer for \(n) \(plural(n, "item", "items")):\n" +
                    missed.prefix(8).map { "• " + $0 }.joined(separator: "\n") + (n > 8 ? "\n…and \(n - 8) more" : "") +
                    "\n\n" + busyNote + (keptNote.isEmpty ? "" : keptNote + "\n\n") + "Pull again later and the app reads only those.")
            } else if !kept.isEmpty {
                await finish(nil)
                toast(busyNote + keptNote)
            } else {
                await finish(nil)
            }
        }
    }

    func refreshEverything() {
        confirm("Read everything again?",
                "This reads every customer, project and line ID from PSOhub again, to pick up new ones and drop old ones. It can take a few minutes. The lists on the phone stay until it finishes.",
                "Read again") { [weak self] in Task { await self?.syncAll(full: true) } }
    }

    // MARK: - Calendar month

    func openDate(_ date: Date) {
        guard let s = state, let mon = s.mondayDate else { return }
        let target = DateUtil.mondayOf(date)
        if DateUtil.daysBetween(mon, target) == 0 {
            let d = DateUtil.daysBetween(mon, date)
            guard s.dayLabels.indices.contains(d) else {
                toast("PSOhub shows \(s.dayLabels.first ?? "") to \(s.dayLabels.last ?? "") only. Use Open PSOhub for weekends.")
                return
            }
            selectedDay = d; mode = .week; redraw()
            return
        }
        pendingSelect = date
        mode = .week
        Task { _ = await goToWeek(target) }
    }

    /// Opens each week of the shown month in turn so the calendar can show its hours.
    /// Reads the description PSOhub holds for every entry with hours on the shown week, from PSOhub's own
    /// Edit description boxes (PSOhub's week grid doesn't show the text), and keeps it on the phone. A description
    /// changed on the phone and not yet saved stays as it is. Returns how many were read, -1 when PSOhub didn't
    /// answer, or -2 when you tapped Stop.
    @discardableResult
    func readWeekDescs(_ s: PageState) async -> Int {
        guard let mon = s.weekMonday else { return 0 }
        var want: [(row: Int, day: Int, project: String, task: String)] = []
        for g in s.groups { for l in g.lines where l.row >= 0 {
            for (d, c) in l.days.enumerated() where c.hours > 0 { want.append((l.row, d, s.projectOf(l), l.task)) }
        } }
        if want.isEmpty { return 0 }
        let items: [[String: Any]] = want.map { ["row": $0.row, "day": $0.day, "task": String($0.task.split(separator: " ").first ?? "")] }
        guard let res = await runJob("weekDescs", ["items": items], timeout: 4 * 60,
                                     title: "Reading descriptions from PSOhub (\(s.weekLabel))…", canStop: true, retries: 2) else { return -1 }
        switch res {
        case .failure(let e):
            toast("Descriptions for \(s.weekLabel) didn't load: \(e.message)")
            return -1
        case .success(let r):
            let got = (r["descs"] as? [[String: Any]]) ?? []
            var n = 0
            for (i, o) in got.enumerated() where i < want.count {
                guard let text = o["text"] as? String else { continue }
                let w = want[i]
                descLog.fromPso(mon, w.project, w.task, w.day, text)
                n += 1
            }
            if let cur = state { render(cur) }
            return r.bool("stopped") ? -2 : n
        }
    }

    func loadMonth() {
        guard let s = state, let back = s.mondayDate else { return }
        let cal = DateUtil.cal
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month
        let last = cal.date(byAdding: DateComponents(month: 1, day: -1), to: first) ?? first
        var weeks: [Date] = []
        var w = DateUtil.mondayOf(first)
        while w <= last { weeks.append(w); w = DateUtil.addDays(w, 7) }
        let keep = month
        Task {
            var read = 0
            for wk in weeks {
                guard let ns = await goToWeek(wk) else { return }
                let n = await readWeekDescs(ns)
                if n >= 0 { read += n }
                if n == -2 { break }
            }
            _ = await goToWeek(back)
            month = keep
            mode = .month
            toast("Loaded \(weeks.count) weeks from PSOhub, with \(read) \(plural(read, "description", "descriptions")).")
        }
    }

    // MARK: - Voice and typed entries

    private var micHeld = false

    func micDown() {
        micHeld = true
        Task {
            if let why = await dictation.prepare() { toast(why); return }
            // Let go while the iPhone was asking for access: don't start listening.
            guard micHeld else { return }
            dictation.start(done: { [weak self] heard in self?.handleSpoken(heard) },
                            failed: { [weak self] why in self?.toast(why) })
        }
    }

    func micUp() { micHeld = false; dictation.finish() }

    func handleSpoken(_ heard: [String]) {
        guard let first = heard.first else { return }
        let best = heard.first(where: { VoiceParser.parse($0).hours != nil }) ?? first
        guard Settings.useClaude, let key = Settings.claudeKey, !key.isEmpty else { handleEntry(best); return }
        let cands = AiParser.candidates(state, catalog.items)
        jobTitle = "Working it out with Claude…"
        jobStep = "“\(best)”"
        Task {
            do {
                let r = try await AiParser.ask(apiKey: key, spoken: best, today: Date(), candidates: cands)
                jobTitle = nil
                handleAi(r, best, cands)
            } catch {
                jobTitle = nil
                let why = (error as? AiParser.Failure)?.message ?? "Claude couldn't be reached."
                toast(why + " The app read it on the phone instead.")
                handleEntry(best)
            }
        }
    }

    func handleEntry(_ text: String) { proceedEntry(VoiceParser.parse(text), text, nil) }

    func handleAi(_ r: AiParser.Result, _ text: String, _ cands: [AiParser.Candidate]) {
        let pick = r.candidate.flatMap { id in cands.first { $0.id == id } }
            ?? (["absence", "holiday", "public_holiday"].contains(r.kind) ? cands.first(where: { $0.kind == r.kind }) : nil)
        let phone = VoiceParser.parse(text)
        // A date or time said plainly is read on the phone, so Claude can't move it.
        let entry = VoiceParser.Entry(date: phone.date ?? r.date, project: pick?.project ?? phone.project, task: pick?.line ?? phone.task,
                                      freeText: pick == nil ? phone.freeText : "", start: phone.start ?? r.start, end: phone.end ?? r.end,
                                      hours: phone.hours ?? r.hours, heard: text)
        proceedEntry(entry, text, pick)
    }

    func proceedEntry(_ entry: VoiceParser.Entry, _ text: String, _ pick: AiParser.Candidate?) {
        var hours = entry.hours
        if hours == nil, let a = entry.start, let b = entry.end, b > a { hours = ((b - a) * 100).rounded() / 100 }
        let draft = VoiceDraft(heard: entry.heard.isEmpty ? text : entry.heard, date: entry.date.map { DateUtil.startOfDay($0) },
                               task: nil, group: nil, start: entry.start, end: entry.end, hours: hours)
        if let date = draft.date, WeekLock.locked(date) { say("That week is read only", WeekLock.reason(date)); return }
        mode = .week
        guard let date = draft.date else {
            if let s = state { matchVoice(draft, entry, pick, s) }
            return
        }
        let target = DateUtil.mondayOf(date)
        pendingSelect = date
        if let cur = state?.mondayDate, DateUtil.daysBetween(cur, target) == 0, let s = state {
            render(s)
            matchVoice(draft, entry, pick, state ?? s)
            return
        }
        Task { if let s = await goToWeek(target) { matchVoice(draft, entry, pick, s) } }
    }

    /// The line a draft names, on the week now shown.
    func voiceLine(_ d: VoiceDraft, _ s: PageState) -> Line? {
        guard let task = d.task else { return nil }
        return s.lines.first { $0.task == task && s.projectOf($0) == d.group }
    }

    func voiceDay(_ d: VoiceDraft, _ s: PageState) -> Int? {
        guard let date = d.date, let monday = s.mondayDate else { return nil }
        let day = DateUtil.daysBetween(monday, date)
        return s.dayLabels.indices.contains(day) ? day : nil
    }

    /// Finds the line only when it's clear; otherwise it stays blank for the person to choose.
    func matchVoice(_ d: VoiceDraft, _ entry: VoiceParser.Entry, _ pick: AiParser.Candidate?, _ s: PageState) {
        guard canEdit(s) else { return }
        if d.date != nil && voiceDay(d, s) == nil {
            say("That day isn't shown", "PSOhub shows \(s.dayLabels.first ?? "") to \(s.dayLabels.last ?? "") here. For weekend hours, switch to Full Week in Open PSOhub.")
            return
        }
        if let pick {
            if let l = AiParser.lineFor(pick, s) { sheet = .voice(withLine(d, l, s)); return }
            if !pick.onWeek && (Self.aiDirectKinds.contains(pick.kind) || (!pick.project.isEmpty && !pick.line.isEmpty)) {
                sheet = .voice(withAdd(d, pick)); return
            }
        }
        let ranked = rankChoices(entry, s)
        if let best = ranked.first, best.1 >= 0.5, ranked.count == 1 || ranked[1].1 <= best.1 - 0.15 {
            sheet = .voice(withChoice(d, best.0, s))
        } else {
            sheet = .voice(d)
        }
    }

    static let aiDirectKinds: Set<String> = ["absence", "holiday", "public_holiday"]

    /// A line on the week, or one from the PSOhub list that would be added.
    enum VoiceChoice { case week(Line), list(AiParser.Candidate) }

    func addTask(_ c: AiParser.Candidate) -> String { Self.aiDirectKinds.contains(c.kind) ? c.label : c.line }
    func addGroup(_ c: AiParser.Candidate) -> String {
        Self.aiDirectKinds.contains(c.kind) ? c.label : [c.customer, c.project].filter { !$0.isEmpty }.joined(separator: " - ")
    }
    func withLine(_ d: VoiceDraft, _ l: Line, _ s: PageState) -> VoiceDraft {
        var o = d; o.task = l.task; o.group = s.projectOf(l); o.add = nil; return o
    }
    func withAdd(_ d: VoiceDraft, _ c: AiParser.Candidate) -> VoiceDraft {
        var o = d; o.task = addTask(c); o.group = addGroup(c); o.add = c; return o
    }
    func withChoice(_ d: VoiceDraft, _ c: VoiceChoice, _ s: PageState) -> VoiceDraft {
        switch c { case .week(let l): return withLine(d, l, s); case .list(let a): return withAdd(d, a) }
    }

    /// Lines from the PSOhub list that aren't on the shown week.
    func listChoices(_ s: PageState) -> [AiParser.Candidate] {
        AiParser.candidates(nil, catalog.items).filter { AiParser.lineFor($0, s) == nil }
    }

    /// Every line the sentence could mean, best first: the week's lines and the whole PSOhub list,
    /// so a new week with no lines yet still finds the right one.
    func rankChoices(_ entry: VoiceParser.Entry, _ s: PageState) -> [(VoiceChoice, Double)] {
        let extra = listChoices(s)
        let groups = s.groups + extra.enumerated().map { i, c in
            LineGroup(title: addGroup(c), lines: [Line(row: -100_000 - i, task: addTask(c), role: "", total: "", days: [])])
        }
        return VoiceParser.match(entry, groups).map { l, score in
            (l.row <= -100_000 ? VoiceChoice.list(extra[-100_000 - l.row]) : VoiceChoice.week(l), score)
        }
    }

    /// The choices for the line picker: the sentence's best matches first, then the week, then the PSOhub list.
    func lineChoices(_ d: VoiceDraft) -> [(VoiceChoice, String, String)] {
        guard let s = state else { return [] }
        var seen = Set<String>()
        let all = rankChoices(VoiceParser.parse(d.heard), s).map { $0.0 } + s.lines.map { VoiceChoice.week($0) } + listChoices(s).map { VoiceChoice.list($0) }
        return all.compactMap { c in
            switch c {
            case .week(let l):
                guard seen.insert("W\(l.row)").inserted else { return nil }
                return (c, l.task, s.projectOf(l) + " · on this week")
            case .list(let a):
                guard seen.insert("C\(a.kind)|\(a.customer)|\(a.project)|\(a.line)").inserted else { return nil }
                return (c, addTask(a), addGroup(a) + " · added to the week when you record")
            }
        }
    }

    /// The chosen line comes from the PSOhub list and is added when the entry is recorded.
    func isNewLine(_ d: VoiceDraft) -> Bool {
        guard d.add != nil, let s = state else { return false }
        return voiceLine(d, s) == nil
    }

    func choose(_ d: VoiceDraft, _ c: VoiceChoice) -> VoiceDraft {
        guard let s = state else { return d }
        return withChoice(d, c, s)
    }

    /// What tapping Record in PSOhub would do, or why it can't yet.
    func voiceNote(_ d: VoiceDraft) -> (ready: Bool, text: String) {
        var missing: [String] = []
        if d.date == nil { missing.append("the date") }
        if d.task == nil && d.add == nil { missing.append("the line") }
        if (d.hours ?? 0) <= 0 { missing.append("the hours") }
        if !missing.isEmpty { return (false, "Choose \(missing.joined(separator: " and ")) to record it. Nothing was guessed.") }
        guard let s = state, let monday = s.mondayDate, let date = d.date, let hours = d.hours else { return (false, "") }
        guard DateUtil.daysBetween(monday, DateUtil.mondayOf(date)) == 0 else {
            return (true, "Record in PSOhub opens the week of \(DateUtil.format(date, "d MMM")) and puts \(shortHours(hours)) h on \(DateUtil.format(date, "EEE d")). Nothing is submitted for approval.")
        }
        if let a = d.add, voiceLine(d, s) == nil {
            let dayName = voiceDay(d, s).map { s.dayLabels[$0] } ?? DateUtil.format(date, "EEE d")
            var t = "Record in PSOhub adds \(addTask(a)) to this week in PSOhub and puts \(shortHours(hours)) h on \(dayName)."
            if let day = voiceDay(d, s) {
                let others = edits.keys.filter { $0.day == day }.count +
                    dirtyDescs(s, days: [day]).filter { edits[CellKey(row: $0.0.row, day: $0.1)] == nil }.count
                if others > 0 { t += " It also saves the \(others) other \(plural(others, "change", "changes")) waiting on that day." }
            }
            if d.start != nil { t += " The start and end time go to PSOhub's calendar too." }
            return (true, t + " Nothing is submitted for approval.")
        }
        guard let line = voiceLine(d, s), let day = voiceDay(d, s) else { return (false, "Choose the line again for this week.") }
        if day < line.days.count && line.days[day].locked { return (false, "PSOhub has locked \(s.dayLabels[day]) on this line (approved or invoiced).") }
        var t = "Record in PSOhub puts \(shortHours(hours)) h on \(s.dayLabels[day]) in PSOhub now."
        let existing = edits[CellKey(row: line.row, day: day)] ?? (day < line.days.count ? line.days[day].hours : 0)
        if existing > 0 && abs(existing - hours) > 0.001 { t += " It replaces the \(shortHours(existing)) h already there." }
        let others = edits.keys.filter { $0.day == day && $0.row != line.row }.count +
            dirtyDescs(s, days: [day]).filter { $0.0.row != line.row && edits[CellKey(row: $0.0.row, day: $0.1)] == nil }.count
        if others > 0 { t += " It also saves the \(others) other \(plural(others, "change", "changes")) waiting on that day." }
        if d.start != nil { t += " The start and end time go to PSOhub's calendar too." }
        return (true, t + " Nothing is submitted for approval.")
    }

    /// Puts the entry on the week and, with `toPso`, saves that day to PSOhub straight away.
    func recordVoice(_ d: VoiceDraft, toPso: Bool) {
        Task {
            guard let date = d.date, let hours = d.hours else { return }
            var shown = state
            if let cur = shown?.mondayDate, DateUtil.daysBetween(cur, DateUtil.mondayOf(date)) != 0 {
                pendingSelect = date
                shown = await goToWeek(DateUtil.mondayOf(date))
            }
            guard let s = shown else { return }
            guard let day = voiceDay(d, s) else { return }
            if let line = voiceLine(d, s) {
                if day < line.days.count && line.days[day].locked {
                    say("That day is locked", "PSOhub has locked \(s.dayLabels[day]) on \(line.task) (approved or invoiced).")
                    return
                }
                edits[CellKey(row: line.row, day: day)] = hours
                if let m = s.weekMonday { timeLog.put(m, s.projectOf(line), line.task, day, Times.fromHours(d.start, d.end)) }
                let text = d.desc.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { putDesc(s, s.projectOf(line), line, [day], text) }
                selectedDay = day
                render(state ?? s)
            } else if let a = d.add {
                let isInternal = a.kind == "internal"
                let p = Self.aiDirectKinds.contains(a.kind) ? PendingLine.create(a.label) :
                    PendingLine.create(isInternal ? "Internal" : "Project", tab: isInternal ? "Internal" : "Project",
                                       customer: a.customer, project: a.project, lineId: a.line)
                selectedDay = day
                addPendingLine(p, hours, [day], Times.fromHours(d.start, d.end), quiet: true,
                               desc: d.desc.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                say("That line isn't on this week", "\(d.task ?? "The line") isn't on the week of \(s.weekLabel). Choose the line again.")
                return
            }
            guard toPso else { toast("Added on this phone. Tap Save to send it to PSOhub."); return }
            guard let cur = state else { return }
            if overfullDays(cur).contains(day) {
                say("Too many hours", "\(cur.dayLabels[day]) would be over 24 hours. It's on this phone; please fix it, then tap Save.")
                return
            }
            let ids = pending.filter { p in let r = rowOf(p); return edits.keys.contains { $0.row == r && $0.day == day } }.map { $0.id }
            await runSave(ids, [day])
        }
    }


    // MARK: - Meetings

    struct MeetTarget: Hashable { let key: String; let title: String; let sub: String; let head: String; let line: String }

    func meetTargets(_ s: PageState) -> [MeetTarget] {
        var out: [MeetTarget] = []
        var seen = Set<String>()
        for g in s.groups where !directKinds.contains(g.title) {
            for l in g.lines {
                let k = "week:" + g.title + "|" + l.task
                if seen.insert(k).inserted { out.append(MeetTarget(key: k, title: l.task, sub: "On this week · " + g.title, head: g.title, line: l.task)) }
            }
        }
        let onWeek = Set(out.map { $0.head.lowercased() + "|" + $0.line.lowercased() })
        for item in catalog.items where !item.project.isEmpty {
            for ln in item.lines {
                let kind = item.tab == "Internal" ? "Internal" : "Project"
                let p = PendingLine(id: "", kind: kind, tab: item.tab, customer: item.customer, project: item.project, lineId: ln)
                if onWeek.contains(p.title.lowercased() + "|" + ln.lowercased()) || pending.contains(where: { $0.sameAs(p) }) { continue }
                let k = "new:" + jsonString(p.json)
                if seen.insert(k).inserted {
                    out.append(MeetTarget(key: k, title: ln, sub: (kind == "Internal" ? "Internal · " : "") + p.title + " · new line", head: p.title, line: ln))
                }
            }
        }
        return out
    }

    func suggest(_ m: Meeting, _ targets: [MeetTarget]) -> MeetTarget? {
        if let k = meetings.lineFor(m.title), let t = targets.first(where: { $0.key == k }) { return t }
        let week = targets.filter { $0.key.hasPrefix("week:") }, list = targets.filter { $0.key.hasPrefix("new:") }
        // Only when it's clear: the line chosen last time for this title, or the one project and line the title names.
        if let i = MeetingMatch.confident(m.title, week.map { ($0.head, $0.line) }) { return week[i] }
        if let i = MeetingMatch.confident(m.title, list.map { ($0.head, $0.line) }) { return list[i] }
        return nil
    }

    /// The line a meeting target names, on the week or added on this phone; nil if it isn't there.
    func lineForTarget(_ s: PageState, _ k: String) -> Line? {
        if k.hasPrefix("week:") {
            let rest = String(k.dropFirst(5))
            guard let bar = rest.firstIndex(of: "|") else { return nil }
            let head = String(rest[..<bar]), task = String(rest[rest.index(after: bar)...])
            return s.lines.first { s.projectOf($0) == head && $0.task == task }
        }
        guard let o = jsonObject(String(k.dropFirst(4))) else { return nil }
        let p = PendingLine.from(o)
        if let e = pending.first(where: { $0.sameAs(p) }) { return s.lines.first { $0.row == rowOf(e) } }
        return matchOnWeek(p, pageOnly(s), [])
    }

    private func ensureTargetLine(_ s: PageState, _ k: String) {
        guard k.hasPrefix("new:"), let o = jsonObject(String(k.dropFirst(4))) else { return }
        let p = PendingLine.from(o)
        if !pending.contains(where: { $0.sameAs(p) }) && matchOnWeek(p, pageOnly(s), []) == nil { pending.append(p) }
    }

    /// The meetings on line `l` on day `d`, each with its own time.
    func meetingsOn(_ s: PageState, _ l: Line, _ d: Int) -> [MeetEntry] {
        guard let week = s.weekMonday else { return [] }
        return meetLog.all(week).filter { e in e.day == d && e.target.flatMap { lineForTarget(s, $0) }?.row == l.row }
    }

    /// The meetings on day `d` that wait for a line.
    func unassigned(_ s: PageState, _ d: Int) -> [MeetEntry] {
        guard let week = s.weekMonday else { return [] }
        return meetLog.all(week).filter { e in e.day == d && (e.target == nil || lineForTarget(s, e.target!) == nil) }
    }

    func removeMeeting(_ e: MeetEntry) {
        guard let s = state, let week = s.weekMonday else { return }
        meetLog.remove(week, e.key)
        meetings.forget(week, e.key)
        render(s)
    }

    /// Gives a waiting meeting its line: its hours go on that line and day, ready to save.
    func assignMeeting(_ e: MeetEntry, _ k: String) {
        guard let cur = state else { return }
        guard canEdit(cur) else { return }
        ensureTargetLine(cur, k)
        render(cur)
        guard let s = state else { return }
        guard let l = lineForTarget(s, k), e.day < l.days.count, !l.days[e.day].locked else {
            toast("That line can't take hours on this day."); return
        }
        var x = e; x.target = k
        placeMeetings(s, l, e.day, [x])
        meetings.remember(e.title, k)
        render(s)
        toast("Added \(shortHours(e.hours)) h on this phone. Tap Save to send it to PSOhub.")
    }

    /// Adds meetings' hours to line `l` on day `d` and keeps each meeting with its own start and end.
    /// PSOhub has one hours box per line and day, so it gets their total.
    private func placeMeetings(_ s: PageState, _ l: Line, _ d: Int, _ list: [MeetEntry]) {
        guard let week = s.weekMonday else { return }
        let add = list.reduce(0.0) { $0 + $1.hours }
        if add <= 0 { return }
        let before = cellHours(l, d)
        setHours(l, d, before + add)
        for e in list { meetLog.put(week, e) }
        timeLog.put(week, s.projectOf(l), l.task, d, list.count == 1 && before == 0 ? Times(start: list[0].start, end: list[0].end) : nil)
        // The description names the meetings and says they came from the Outlook calendar.
        let now = descOf(s, l, d).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = now
        if now.isEmpty {
            var seenT = Set<String>()
            text = String(meetingsOn(s, l, d).map { $0.title.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seenT.insert($0).inserted }.joined(separator: "; ").prefix(500 - AppModel.outlookNote.count - 1))
        }
        let withNote: String
        if text.range(of: AppModel.outlookNote, options: .caseInsensitive) != nil { withNote = text }
        else if text.isEmpty { withNote = AppModel.outlookNote }
        else { withNote = text + "\n" + AppModel.outlookNote }
        if withNote != now { putDesc(s, s.projectOf(l), l, [d], withNote) }
    }

    /// Puts each chosen meeting on the week at its own day, start and end. One with a line adds its hours
    /// to that line; one without waits on the week for the person to choose.
    func addMeetings(_ pick: [Meeting], _ targetOf: [String: String]) {
        guard let cur = state, let mon = cur.mondayDate, let week = cur.weekMonday else { return }
        guard canEdit(cur) else { return }
        for m in pick { if let k = targetOf[m.key] { ensureTargetLine(cur, k) } }
        render(cur)
        guard let s = state else { return }
        var skipped = 0, waiting = 0
        var total = 0.0
        var added: [String] = []
        var cells: [CellKey: (Line, [MeetEntry])] = [:]
        var order: [CellKey] = []
        for m in pick {
            let d = DateUtil.daysBetween(mon, m.begin)
            guard s.dayLabels.indices.contains(d) else { skipped += 1; continue }
            // Added before ("Add again"): take its earlier hours off first, so they aren't counted twice.
            if let old = meetLog.all(week).first(where: { $0.key == m.key }) {
                if let ok = old.target, let ol = lineForTarget(s, ok), old.day < ol.days.count, !ol.days[old.day].locked {
                    setHours(ol, old.day, max(cellHours(ol, old.day) - old.hours, 0))
                }
                meetLog.remove(week, old.key)
            }
            let (a, b) = MeetEntry.clockOf(m.begin, m.end)
            let k = targetOf[m.key]
            let e = MeetEntry(key: m.key, title: m.title, day: d, start: a, end: b, target: k)
            if e.hours <= 0 { skipped += 1; continue }
            let l = k.flatMap { lineForTarget(s, $0) }
            if let k, let l {
                guard d < l.days.count, !l.days[d].locked else { skipped += 1; continue }
                let key = CellKey(row: l.row, day: d)
                if cells[key] == nil { order.append(key); cells[key] = (l, []) }
                cells[key]?.1.append(e)
                meetings.remember(m.title, k)
                total += e.hours
            } else {
                var x = e; x.target = nil
                meetLog.put(week, x)
                waiting += 1
            }
            added.append(m.key)
        }
        for key in order { if let (l, list) = cells[key] { placeMeetings(s, l, key.day, list) } }
        meetings.markAdded(week, added)
        render(s)
        let n = added.count
        var parts: [String] = []
        if n - waiting > 0 { parts.append("Added \(n - waiting) \(plural(n - waiting, "meeting", "meetings")) (\(shortHours(total)) h) on this phone. Tap Save to send them to PSOhub.") }
        if waiting > 0 { parts.append("\(waiting) \(plural(waiting, "meeting waits", "meetings wait")) for you to choose a line on its day.") }
        if skipped > 0 { parts.append("\(skipped) skipped: locked day or outside this week.") }
        toast(n == 0 ? "No meetings were added. Their days may be locked or outside this week." : parts.joined(separator: " "))
    }

    // MARK: - Coming back to the app

    func becameActive() {
        Reminders.schedule()
        guard state != nil, showingWeek, !loadingCopy, !jobRunning, !dictation.listening, !webMode, sheet == nil,
              Date().timeIntervalSince(lastLoad) > 5 * 60 else { return }
        Task { await refresh("Getting the latest from PSOhub…") }
    }

    // MARK: - Opening the hours sheet

    /// The hours sheet for a line on the week, on `days`.
    func editHours(_ l: Line, days: Set<Int>? = nil) {
        guard let s = state else { return }
        guard canEdit(s) else { return }
        let on = days ?? [selectedDay]
        let first = on.min() ?? selectedDay
        sheet = .hours(HoursRequest(
            line: l, startDays: on, subtitle: s.projectOf(l),
            startHours: first < l.days.count ? cellHours(l, first) : 0,
            startTimes: existingTimes(s, l, on),
            descProject: s.projectOf(l),
            removable: pendingAt(l.row),
            deletable: l.row >= 0 ? l : nil
        ) { [weak self] h, d, t, desc in
            guard let self, let cur = self.state else { return }
            let line = cur.lines.first { $0.row == l.row } ?? l
            if let desc { self.putDesc(cur, cur.projectOf(line), line, Array(d), desc) }
            self.applyHours(cur, line, d, h, t)
        })
    }

    /// The hours sheet for a line that isn't on the week yet. Done puts it on the week on this phone.
    func takeNew(_ p: PendingLine) {
        guard let s = state else { return }
        guard canEdit(s) else { return }
        if let real = matchOnWeek(p, pageOnly(s), []) { editHours(real); return }
        if let e = pending.first(where: { $0.sameAs(p) }), let l = s.lines.first(where: { $0.row == rowOf(e) }) { editHours(l); return }
        sheet = .hours(HoursRequest(
            line: blankLine(s, p), startDays: [selectedDay], subtitle: "\(p.title) · new on this week",
            descProject: p.title
        ) { [weak self] h, d, t, desc in
            self?.addPendingLine(p, h, d, t, desc: desc ?? "")
        })
    }
}
