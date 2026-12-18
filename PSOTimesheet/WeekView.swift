import SwiftUI

struct WeekView: View {
    @EnvironmentObject var model: AppModel
    @State private var pressing = false

    var body: some View {
#if DUO
        // iPhone Duo: on a wide window (inner screen, or the outer screen turned sideways)
        // the week and calendar sit on the left and the chosen day on the right.
        GeometryReader { geo in
            let wide = geo.size.width >= DuoLayout.wideFrom
            VStack(spacing: 0) {
                topBar
                if !wide { modePicker }
                if let s = model.state {
                    if wide { DuoWeekBody(s: s, width: geo.size.width) }
                    else if model.mode == .week { WeekBody(s: s) } else { MonthView() }
                }
                bottomBar
            }
        }
        .overlay { ListeningOverlay(dictation: model.dictation) }
#else
        VStack(spacing: 0) {
            topBar
            Picker("View", selection: $model.mode) {
                Text("Week").tag(ViewMode.week)
                Text("Calendar").tag(ViewMode.month)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            if let s = model.state {
                if model.mode == .week { WeekBody(s: s) } else { MonthView() }
            }
            bottomBar
        }
        .overlay { ListeningOverlay(dictation: model.dictation) }
#endif
    }

#if DUO
    var modePicker: some View {
        Picker("View", selection: $model.mode) {
            Text("Week").tag(ViewMode.week)
            Text("Calendar").tag(ViewMode.month)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
#endif

    var topBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Timesheet").font(.title2.bold()).foregroundStyle(.white)
                Text([model.state?.weekTitle ?? "", model.state?.weekLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            Spacer()
            Button {
                if model.edits.isEmpty { Task { await model.refresh() } }
                else {
                    model.confirm("Reload the week?", "Your unsaved changes stay on this phone and are put back after the reload.", "Reload") {
                        Task { await model.refresh() }
                    }
                }
            } label: { Image(systemName: "arrow.clockwise").font(.title3) }
            .foregroundStyle(.white).padding(8)
            Menu {
                Button { model.sheet = .addLine("Project") } label: { Label("Add a line", systemImage: "plus.rectangle.on.rectangle") }
                Button { Task { await model.syncAll() } } label: { Label("Pull everything from PSOhub", systemImage: "arrow.down.circle") }
                Button { model.sheet = .meetings } label: { Label("Meetings from Outlook", systemImage: "calendar") }
                Button { model.sheet = .typeEntry("") } label: { Label("Type an entry", systemImage: "keyboard") }
                Button {
                    model.pressThenWeb("copy", "Check what PSOhub copied (confirm if it asks), then tap Back to app.")
                } label: { Label("Copy last week", systemImage: "doc.on.doc") }
                Button {
                    model.pressThenWeb("planning", "Check the planned hours PSOhub added, then tap Back to app.")
                } label: { Label("Add planned hours", systemImage: "calendar.badge.clock") }
                Button { model.openPsoForSubmit() } label: { Label("Open PSOhub (submit for approval)", systemImage: "safari") }
                Divider()
                Button { model.sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
                Button(role: .destructive) { model.signOut() } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                Button(role: .destructive) { model.resetApp() } label: { Label("Reset app", systemImage: "arrow.counterclockwise.circle") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2).foregroundStyle(.white).padding(8)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.teal.ignoresSafeArea(edges: .top))
    }

    @ViewBuilder var bottomBar: some View {
        if let s = model.state, model.viewOnly(s) { readOnlyBar(s) } else { editBar }
    }

    /// The bar on a week that can't be changed: one big button, plus Changes when some wait on the phone.
    func readOnlyBar(_ s: PageState) -> some View {
        let n = model.unsavedCount
        return HStack(spacing: 10) {
            if s.fromPhone > 0 && model.loadingCopy {
                Text("Loading from PSOhub…").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.muted.opacity(0.6)))
            } else if s.fromPhone > 0 {
                Button { Task { await model.refresh() } } label: {
                    Label("Open from PSOhub", systemImage: "arrow.clockwise").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent).tint(Theme.teal)
            } else {
                Button { _ = model.canEdit(s) } label: {
                    Label("Read only", systemImage: "lock.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.bordered).tint(Theme.muted)
            }
            if n > 0 && s.fromPhone == 0 {
                Button { model.undoAll() } label: {
                    Text("Changes \(n)").font(.headline).padding(.vertical, 8).padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.white.shadow(color: .black.opacity(0.06), radius: 6, y: -2).ignoresSafeArea(edges: .bottom))
    }

    var editBar: some View {
        let n = model.unsavedCount
        return HStack(spacing: 10) {
            Image(systemName: pressing ? "mic.fill" : "mic")
                .font(.title2).foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Circle().fill(pressing ? Theme.accent : Theme.teal))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressing { pressing = true; model.micDown() } }
                    .onEnded { _ in pressing = false; model.micUp() })
                .accessibilityLabel("Hold to speak an entry")
            Button { model.sheet = .addTime } label: {
                Label("Add time", systemImage: "plus").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.bordered).tint(Theme.teal)
            Button { model.saveMenu() } label: {
                Text(n > 0 ? "Save \(n)" : "Saved ✓").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent).tint(n > 0 ? Theme.accent : Theme.green)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.white.shadow(color: .black.opacity(0.06), radius: 6, y: -2).ignoresSafeArea(edges: .bottom))
    }

}

/// Shown while the mic is held.
struct ListeningOverlay: View {
    @ObservedObject var dictation: Dictation
    var body: some View {
        if dictation.listening { listening }
    }

    var listening: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text("Listening… let go to add").font(.headline).foregroundStyle(.white)
                Text(dictation.partial.isEmpty ? "Say the day, project, task and times, like “Monday project Acme task mobile 10 AM to 4 PM”." : dictation.partial)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
            }
            .padding(30)
        }
        .allowsHitTesting(false)
    }
}

struct WeekBody: View {
    @EnvironmentObject var model: AppModel
    let s: PageState

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                WeekNav(s: s)
                    .padding(.horizontal, 16)
                if model.viewOnly(s) { ReadOnlyNote(s: s) }
                dayStrip
                DayDetail(s: s)
                Spacer(minLength: 20)
            }
            .padding(.top, 4)
        }
        .refreshable { await model.refresh() }
    }

    var dayStrip: some View {
        HStack(spacing: 6) {
            ForEach(s.dayLabels.indices, id: \.self) { d in
                let h = model.dayHours(s, d)
                let edited = model.edits.keys.contains { $0.day == d }
                let chosen = d == model.selectedDay
                let date = s.mondayDate.map { DateUtil.addDays($0, d) }
                Button { model.selectedDay = d } label: {
                    VStack(spacing: 3) {
                        Text(date.map { DateUtil.format($0, "EEE") } ?? s.dayLabels[d]).font(.caption2.weight(.semibold))
                        Text(date.map { DateUtil.format($0, "d") } ?? "").font(.headline)
                        Text(shortHours(h) + (edited ? "•" : "")).font(.caption2)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill((chosen ? Color.white : Theme.line).opacity(chosen ? 0.35 : 1))
                                Capsule().fill(chosen ? Color.white : (h >= 8 ? Theme.green : Theme.accent))
                                    .frame(width: g.size.width * min(h / 8, 1))
                            }
                        }
                        .frame(height: 4)
                    }
                    .foregroundStyle(chosen ? .white : Theme.ink)
                    .padding(.vertical, 8).padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 12).fill(chosen ? Theme.teal : Color.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
    }

}

/// The week arrows with the week's total hours between them.
struct WeekNav: View {
    @EnvironmentObject var model: AppModel
    let s: PageState

    var body: some View {
        let weekTotal = s.dayLabels.indices.reduce(0.0) { $0 + model.dayHours(s, $1) }
        HStack {
            Button { model.changeWeek(-1) } label: { Image(systemName: "chevron.left").font(.title3.bold()) }
            Spacer()
            Text("Week total \(shortHours(weekTotal)) h").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer()
            Button { model.changeWeek(1) } label: { Image(systemName: "chevron.right").font(.title3.bold()) }
        }
        .tint(Theme.teal)
    }
}

/// The chosen day: its title and hours, its entries, meetings without a line, Reuse, and the unsaved banner.
struct DayDetail: View {
    @EnvironmentObject var model: AppModel
    let s: PageState

    var body: some View {
        let day = model.selectedDay
        let lines = s.lines
        let shown = lines.filter { l in l.row < 0 || model.cellHours(l, day) > 0 || model.edits[CellKey(row: l.row, day: day)] != nil }
        let others = lines.filter { l in !shown.contains { $0.row == l.row } }
        VStack(spacing: 12) {
            if !s.dayLabels.isEmpty {
                HStack {
                    Text(dayTitle(day)).font(.headline).foregroundStyle(Theme.ink)
                    Spacer()
                    Text("\(shortHours(model.dayHours(s, day))) h").font(.headline).foregroundStyle(Theme.teal)
                }
                .padding(.horizontal, 16)
            }
            let ro = model.viewOnly(s)
            if lines.isEmpty {
                if ro {
                    Text("No hours on this week").font(.subheadline).foregroundStyle(Theme.muted).padding(20)
                } else { emptyCard }
            } else {
                VStack(spacing: 8) {
                    if shown.isEmpty && (ro || model.unassigned(s, day).isEmpty) {
                        Text(ro ? "No hours on this day." : "No hours on this day yet. Tap Add time, hold the mic, or pick a task below.")
                            .font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    ForEach(shown) { l in EntryRow(s: s, line: l, day: day) }
                    if !ro {
                        UnassignedMeetings(s: s, day: day)
                        ReuseCard(s: s, day: day)
                    }
                    if !others.isEmpty {
                        if model.showAll || shown.isEmpty {
                            ForEach(others) { l in EntryRow(s: s, line: l, day: day) }
                        } else {
                            Button("Show all \(others.count) other \(plural(others.count, "task", "tasks"))") { model.showAll = true }
                                .font(.subheadline.weight(.semibold)).tint(Theme.teal).padding(.vertical, 4)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            if !ro {
                Button { model.sheet = .meetings } label: {
                    Label("Add meetings from Outlook", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered).tint(Theme.teal).padding(.horizontal, 16)
            }
            if model.unsavedCount > 0 && s.fromPhone == 0 { unsavedBanner }
        }
    }

    func dayTitle(_ d: Int) -> String {
        guard let mon = s.mondayDate else { return d < s.dayLabels.count ? s.dayLabels[d] : "" }
        return DateUtil.format(DateUtil.addDays(mon, d), "EEEE d MMMM")
    }

    var emptyCard: some View {
        VStack(spacing: 12) {
            Text("No lines on this week yet").font(.headline)
            Text("Copy last week's lines in PSOhub, or add a line here.").font(.subheadline).foregroundStyle(Theme.muted)
            HStack {
                Button("Copy last week") {
                    model.pressThenWeb("copy", "Check what PSOhub copied (confirm if it asks), then tap Back to app.")
                }
                .buttonStyle(.bordered)
                Button("Add a line") { model.sheet = .addLine("Project") }.buttonStyle(.borderedProminent)
            }
            .tint(Theme.teal)
        }
        .padding(20).frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .padding(.horizontal, 16)
    }

    var unsavedBanner: some View {
        let n = model.unsavedCount
        return HStack {
            Text("\(n) \(plural(n, "change is", "changes are")) on this phone only. Tap Save to send \(plural(n, "it", "them")) to PSOhub.")
                .font(.subheadline).foregroundStyle(Theme.ink)
            Spacer()
            Button("Undo all") { model.undoAll() }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.editFill))
        .padding(.horizontal, 16)
    }
}

/// "Reuse an entry from this week": each entry with a Copy button that puts it on the chosen day.
struct ReuseCard: View {
    @EnvironmentObject var model: AppModel
    let s: PageState
    let day: Int

    var body: some View {
        let all = model.reusable(s, day)
        if !all.isEmpty {
            let shown = model.showAllReuse || all.count <= 3 ? all : Array(all.prefix(3))
            VStack(alignment: .leading, spacing: 10) {
                Text("Reuse an entry from this week").font(.headline).foregroundStyle(Theme.ink)
                Text("Tap Copy to put the same line, hours, start and end time and description on \(dayName).")
                    .font(.footnote).foregroundStyle(Theme.muted)
                ForEach(shown) { r in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.projectOf(r.line)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                            Text(r.line.task).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                            Text(when(r)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.green)
                            if !r.desc.isEmpty {
                                Text("✎ \(r.desc)").font(.footnote).foregroundStyle(Theme.ink).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        Button("Copy") { model.copyEntry(s, r, day) }
                            .buttonStyle(.borderedProminent).tint(Theme.teal)
                    }
                }
                if all.count > 3 {
                    Button(model.showAllReuse ? "Show fewer" : "Show all \(all.count) entries") { model.showAllReuse.toggle() }
                        .font(.subheadline.weight(.semibold)).tint(Theme.teal).frame(maxWidth: .infinity)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
        }
    }

    var dayName: String {
        guard let mon = s.mondayDate else { return day < s.dayLabels.count ? s.dayLabels[day] : "this day" }
        return DateUtil.format(DateUtil.addDays(mon, day), "EEEE d MMMM")
    }

    func when(_ r: AppModel.Reuse) -> String {
        let from = r.days.map { $0 < s.dayLabels.count ? s.dayLabels[$0] : "day \($0 + 1)" }.joined(separator: ", ")
        var text = "\(from) · \(shortHours(r.hours)) h"
        if let t = r.times {
            text += " · \(DateUtil.clock(t.start)) to \(DateUtil.clock(t.end))"
            if t.breakMin > 0 { text += ", \(t.breakMin) min break" }
        }
        return text
    }
}

struct EntryRow: View {
    @EnvironmentObject var model: AppModel
    let s: PageState
    let line: Line
    let day: Int

    var body: some View {
        let raw = day < line.days.count ? line.days[day] : DayCell(value: "", locked: true)
        let ro = model.viewOnly(s)
        let cell = ro ? DayCell(value: raw.value, locked: true, desc: raw.desc) : raw
        let h = model.cellHours(line, day)
        let edited = model.edits[CellKey(row: line.row, day: day)] != nil || line.row < 0
        let times = model.timesOf(s, line, day)
        let met = shownMeetings(h)
        let desc = model.descOf(s, line, day)
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.projectOf(line)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Text(line.task).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if !line.role.isEmpty { Text(line.role).font(.caption2).foregroundStyle(line.row < 0 ? Theme.accent : Theme.muted).lineLimit(1) }
                ForEach(met) { e in
                    Text("🕘 \(DateUtil.clock(e.start)) – \(DateUtil.clock(e.end))  \(e.title)")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.green).lineLimit(2)
                }
                if met.isEmpty, let times, h > 0 {
                    Text("🕘 \(DateUtil.clock(times.start)) – \(DateUtil.clock(times.end))" + (times.breakMin > 0 ? " (\(times.breakMin) min break)" : ""))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                if met.isEmpty && !desc.isEmpty { Text("✎ " + desc).font(.caption).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if ro { model.canEdit(s) }
                else if !cell.locked { model.editHours(line) }
                else { model.toast("PSOhub has locked this entry, so it can't be changed here.") }
            }
            if cell.locked {
                Text("🔒 \(shortHours(h)) h").font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                HStack(spacing: 4) {
                    Button { model.step(line, day, up: false) } label: { Image(systemName: "minus").frame(width: 30, height: 30) }
                        .disabled(h <= 0)
                    Button { model.editHours(line) } label: {
                        Text(shortHours(h)).font(.headline.monospacedDigit()).frame(minWidth: 40)
                    }
                    Button { model.step(line, day, up: true) } label: { Image(systemName: "plus").frame(width: 30, height: 30) }
                }
                .buttonStyle(.bordered).tint(Theme.teal)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(edited ? Theme.editFill : Color.white))
    }

    /// The meetings on this entry, each at its own time, while their hours still fit in the entry's hours.
    func shownMeetings(_ h: Double) -> [MeetEntry] {
        let m = model.meetingsOn(s, line, day)
        let sum = m.reduce(0.0) { $0 + $1.hours }
        return sum <= h + 0.001 ? m : []
    }
}

struct MonthView: View {
    var body: some View {
        ScrollView {
            MonthContent()
                .padding(16)
        }
    }
}

/// The month calendar, its legend and the Load this month button.
struct MonthContent: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let cal = DateUtil.cal
        let first = cal.date(from: cal.dateComponents([.year, .month], from: model.month)) ?? model.month
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = DateUtil.daysBetween(DateUtil.mondayOf(first), first)
        let days: [Date?] = Array(repeating: nil, count: lead) + (0..<count).map { DateUtil.addDays(first, $0) }
        let logged = days.compactMap { $0 }.reduce(0.0) { $0 + (model.knownHours($1) ?? 0) }
        let today = DateUtil.startOfDay(Date())
        let chosen: Date? = model.state?.mondayDate.map { DateUtil.addDays($0, model.selectedDay) }
        VStack(spacing: 12) {
            HStack {
                Button { model.month = cal.date(byAdding: .month, value: -1, to: first) ?? first } label: { Image(systemName: "chevron.left").font(.title3.bold()) }
                Spacer()
                VStack(spacing: 2) {
                    Text(DateUtil.format(first, "MMMM yyyy")).font(.headline)
                    Text("\(shortHours(logged)) h logged").font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button { model.month = cal.date(byAdding: .month, value: 1, to: first) ?? first } label: { Image(systemName: "chevron.right").font(.title3.bold()) }
            }
            .tint(Theme.teal)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) {
                    Text($0).font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                ForEach(days.indices, id: \.self) { i in
                    if let d = days[i] {
                        let h = model.knownHours(d)
                        let isChosen = chosen.map { DateUtil.daysBetween($0, d) == 0 } ?? false
                        let edited = isEdited(d)
                        Button { model.openDate(d) } label: {
                            VStack(spacing: 2) {
                                Text(DateUtil.format(d, "d")).font(.subheadline.weight(.semibold))
                                Text(h.map { shortHours($0) + (edited ? "•" : "") } ?? " ").font(.caption2)
                            }
                            .foregroundStyle(isChosen ? .white : Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(RoundedRectangle(cornerRadius: 10).fill(isChosen ? Theme.teal : fill(h)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: DateUtil.daysBetween(today, d) == 0 ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(minHeight: 46)
                    }
                }
            }
            HStack(spacing: 14) {
                legend(Theme.full, "8 h or more")
                legend(Theme.part, "Part day")
                legend(.white, "• not saved")
            }
            .font(.caption).foregroundStyle(Theme.muted)
            Button { model.loadMonth() } label: {
                Label("Load this month from PSOhub", systemImage: "arrow.down.circle").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.bordered).tint(Theme.teal)
            Text("Tap a day to open it. Days the app hasn't opened yet show no hours.").font(.caption).foregroundStyle(Theme.muted)
        }
    }

    func isEdited(_ d: Date) -> Bool {
        guard let mon = model.state?.mondayDate else { return false }
        let i = DateUtil.daysBetween(mon, d)
        return model.edits.keys.contains { $0.day == i }
    }

    func fill(_ h: Double?) -> Color {
        guard let h, h > 0 else { return .white }
        return h >= 8 ? Theme.full : Theme.part
    }

    func legend(_ c: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 12, height: 12)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line))
            Text(text)
        }
    }
}

/// The chosen day's meetings that have no line yet, each with Choose a line and Remove.
struct UnassignedMeetings: View {
    @EnvironmentObject var model: AppModel
    let s: PageState
    let day: Int
    @State private var choosing: MeetEntry?

    var body: some View {
        let list = model.unassigned(s, day)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(list.count) \(plural(list.count, "meeting", "meetings")) without a line").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Choose a line for each. Until then they stay on this phone and aren't sent to PSOhub.").font(.caption).foregroundStyle(Theme.muted)
                ForEach(list) { e in
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                            Text("🕘 \(DateUtil.clock(e.start)) – \(DateUtil.clock(e.end)) · \(shortHours(e.hours)) h").font(.caption).foregroundStyle(Theme.green)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Remove") { model.removeMeeting(e) }.font(.caption.weight(.semibold)).tint(Theme.muted)
                        Button("Choose a line") { choosing = e }.font(.caption.weight(.semibold)).tint(Theme.teal)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.editFill))
            .sheet(item: $choosing) { e in
                let targets = model.meetTargets(s)
                SearchPickView(title: "Line for “\(e.title)”", items: targets.map { ($0.title, $0.sub) }) { i in
                    model.assignMeeting(e, targets[i].key)
                }
            }
        }
    }
}

/// The card under the week arrows on a week that can't be changed.
struct ReadOnlyNote: View {
    @EnvironmentObject var model: AppModel
    let s: PageState

    var body: some View {
        let copy = s.fromPhone > 0
        let when = DateUtil.format(Date(timeIntervalSince1970: s.fromPhone), "EEE d MMM, h:mm a")
        let text: String = copy
            ? "Read from PSOhub \(when). " + (model.loadingCopy ? "Getting the latest from PSOhub now…" : "PSOhub couldn't be reached. Tap ⟳ to try again.")
            : (s.mondayDate.map { WeekLock.reason($0) } ?? "") + " You can look at it, but not add or change hours."
        return VStack(alignment: .leading, spacing: 4) {
            Label(copy ? "Copy kept on this phone" : "Read only", systemImage: copy ? "iphone" : "lock.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            Text(text).font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.line.opacity(0.5)))
        .padding(.horizontal, 16)
    }
}

/// Undo all: every change kept on the phone for this week, each with 🗑. Delete all drops them all, OK closes.
struct UndoSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let s = model.state
        let items = s.map { model.unsavedItems($0) } ?? []
        NavigationStack {
            VStack(spacing: 0) {
                Text([s?.weekTitle ?? "", s?.weekLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                     + ". Tap 🗑 to remove a change from this phone. PSOhub isn't touched.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 6)
                List {
                    if let s {
                        ForEach(items) { u in
                            let t = model.unsavedText(s, u)
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    if !t.sub.isEmpty { Text(t.sub).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                                    Text(t.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                                    Text(t.what).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Button { model.discard(u) } label: {
                                    Image(systemName: "trash").font(.title3).frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless).tint(Theme.accent)
                                .accessibilityLabel("Remove this change")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                HStack(spacing: 10) {
                    Button { model.undoWeek() } label: {
                        Text("Delete all (\(items.count))").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    Button { dismiss() } label: {
                        Text("OK").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.teal)
                }
                .padding(16)
            }
            .navigationTitle("Changes not in PSOhub yet")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: items.count) { _, n in
            if n == 0 { dismiss(); model.toast("No changes are left on this phone for this week.") }
        }
    }
}
