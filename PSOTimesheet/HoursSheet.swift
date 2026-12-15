import SwiftUI

/// Hours for one line on one or more days, as start and end times or as hours.
struct HoursSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let req: HoursRequest

    @State private var days: Set<Int> = []
    @State private var useTimes = true
    @State private var start = Date()
    @State private var end = Date()
    @State private var breakMin = 0
    @State private var hours = 0.0
    @State private var desc = ""
    @State private var problem: String?
    @State private var ready = false
    @State private var opened = ""

    /// Everything on the sheet, to tell whether anything changed since it opened.
    var snapshot: String { "\(days.sorted())|\(useTimes)|\(times)|\(hours)|\(desc)" }
    var changed: Bool { !opened.isEmpty && snapshot != opened }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(req.line.task).font(.headline).foregroundStyle(Theme.ink)
                        if let sub = req.subtitle { Text(sub).font(.subheadline).foregroundStyle(Theme.muted) }
                    }
                }
                if req.withDesc {
                    Section("Description (optional)") {
                        TextField("What you worked on", text: $desc, axis: .vertical).lineLimit(2...5)
                    }
                }
                Section("Days") {
                    dayChips
                    Button("Select all open days") {
                        days = Set(labels.indices.filter { !locked($0) })
                    }
                }
                Section {
                    Picker("Enter", selection: $useTimes) {
                        Text("Start and end").tag(true)
                        Text("Hours").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if useTimes {
                        DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                        DatePicker("End", selection: $end, displayedComponents: .hourAndMinute)
                        Picker("Break", selection: $breakMin) {
                            Text("None").tag(0)
                            Text("30 min").tag(30)
                            Text("45 min").tag(45)
                            Text("1 h").tag(60)
                        }
                        HStack {
                            Text("Total")
                            Spacer()
                            Text("\(shortHours(times.hours)) h").font(.headline).foregroundStyle(Theme.teal)
                        }
                    } else {
                        HStack {
                            Button { hours = max((hours * 2 - 0.001).rounded(.up) / 2 - 0.5, 0) } label: { Image(systemName: "minus").frame(width: 44, height: 36) }
                            Spacer()
                            Text("\(shortHours(hours)) h").font(.title2.bold().monospacedDigit())
                            Spacer()
                            Button { hours = min((hours * 2 + 0.001).rounded(.down) / 2 + 0.5, 24) } label: { Image(systemName: "plus").frame(width: 44, height: 36) }
                        }
                        .buttonStyle(.bordered).tint(Theme.teal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach([1.0, 2, 3, 4, 5, 6, 7.5, 8], id: \.self) { v in
                                    Button(shortHours(v)) { hours = v }
                                        .buttonStyle(.bordered).tint(hours == v ? Theme.accent : Theme.teal)
                                }
                            }
                        }
                    }
                } footer: {
                    Text(useTimes ? timesNote : (req.footer ?? "Nothing goes to PSOhub until you tap Save."))
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(.red) }
                }
                if let l = req.deletable {
                    let deletableDays = !l.approved && l.days.contains { $0.hours > 0 && !$0.locked }
                    let emptyLine = l.days.allSatisfy { $0.hours <= 0 }
                    Section {
                        if l.approved {
                            Text("PSOhub shows this line as approved, so it can't be deleted.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        } else if deletableDays || (emptyLine && l.canDelete) {
                            Button(deletableDays ? "Delete the chosen days from PSOhub" : "Delete this line", role: .destructive) {
                                let chosen = days
                                dismiss()
                                DispatchQueue.main.async { model.askDeleteLine(l, chosen) }
                            }
                        }
                    }
                }
                if let p = req.removable {
                    Section {
                        Button("Remove this new line", role: .destructive) {
                            dismiss()
                            DispatchQueue.main.async { model.removePending(p) }
                        }
                    }
                }
            }
            .navigationTitle("Hours")
            .navigationBarTitleDisplayMode(.inline)
            .guardedBack(changed: changed, save: done) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done).bold() }
                ToolbarItem(placement: .bottomBar) {
                    Button("Clear hours", role: .destructive) { finish(0, nil) }
                }
            }
        }
        .onAppear(perform: setUp)
    }

    var labels: [String] { model.state?.dayLabels ?? [] }
    func locked(_ d: Int) -> Bool { d < req.line.days.count && req.line.days[d].locked }

    var dayChips: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(labels.indices, id: \.self) { d in
                let on = days.contains(d)
                Button {
                    if on { days.remove(d) } else { days.insert(d) }
                } label: {
                    Text((locked(d) ? "🔒 " : "") + labels[d])
                        .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(on ? .white : Theme.ink)
                        .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.teal : Theme.paper))
                }
                .buttonStyle(.plain)
                .disabled(locked(d))
            }
        }
    }

    /// What Save does with the times. PSOhub has no break, so an entry with one ends earlier there.
    var timesNote: String {
        let t = times
        guard t.breakMin > 0, t.hours > 0 else { return "Save sends these times to PSOhub's calendar, along with the hours." }
        let end = t.start + Int((t.hours * 60).rounded())
        return "Save sends the start time and hours to PSOhub's calendar. PSOhub has no break, so there it ends at \(DateUtil.clock(end))."
    }

    var times: Times {
        let c = DateUtil.cal
        let a = c.dateComponents([.hour, .minute], from: start), b = c.dateComponents([.hour, .minute], from: end)
        return Times(start: (a.hour ?? 0) * 60 + (a.minute ?? 0), end: (b.hour ?? 0) * 60 + (b.minute ?? 0), breakMin: breakMin)
    }

    func date(_ minutes: Int) -> Date {
        DateUtil.cal.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    func setUp() {
        guard !ready else { return }
        ready = true
        days = req.startDays.filter { !locked($0) }
        let h = req.startHours ?? 0
        hours = h
        let t = req.startTimes ?? model.timeLog.defaultTimes(h)
        start = date(t.start)
        end = date(t.end)
        breakMin = t.breakMin
        useTimes = model.timeLog.useTimes && (req.startTimes != nil || h == 0)
        if req.withDesc, let s = model.state, let d = days.min() {
            desc = req.line.row == Int.min ? "" : model.descOf(s, req.line, d, project: req.descProject)
        }
        DispatchQueue.main.async { opened = snapshot }
    }

    func done() {
        if days.isEmpty { problem = "Pick at least one day."; return }
        if useTimes {
            let t = times
            if t.end <= t.start { problem = "The end time must be after the start time."; return }
            if t.hours <= 0 { problem = "The break is longer than the time worked."; return }
            model.timeLog.last = t
            finish(t.hours, t)
        } else {
            finish(hours, nil)
        }
    }

    func finish(_ h: Double, _ t: Times?) {
        if days.isEmpty { problem = "Pick at least one day."; return }
        model.timeLog.useTimes = useTimes
        let d = days, text: String? = req.withDesc ? desc : nil
        dismiss()
        DispatchQueue.main.async { req.done(h, d, t, text) }
    }
}

/// A searchable list to pick one item from.
struct SearchPickView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let items: [(String, String)]
    var loadLabel: String? = nil
    var load: (() async -> Void)? = nil
    let pick: (Int) -> Void
    @State private var query = ""
    @State private var loading = false

    var body: some View {
        NavigationStack {
            List {
                if let load, let loadLabel {
                    Button {
                        loading = true
                        Task { await load(); loading = false }
                    } label: {
                        HStack {
                            Label(loadLabel, systemImage: "arrow.down.circle")
                            if loading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(loading)
                }
                let shown = filtered
                if shown.isEmpty {
                    Text(items.isEmpty ? "Nothing on this phone yet." + (load == nil ? "" : " Tap the button above to load the list from PSOhub.")
                                       : "Nothing matches.").foregroundStyle(Theme.muted)
                }
                ForEach(shown, id: \.self) { i in
                    Button {
                        dismiss()
                        DispatchQueue.main.async { pick(i) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(items[i].0).foregroundStyle(Theme.ink)
                            if !items[i].1.isEmpty { Text(items[i].1).font(.caption).foregroundStyle(Theme.muted) }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { BackButton { dismiss() } } }
        }
    }

    var filtered: [Int] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return items.indices.filter { i in
            let hay = (items[i].0 + " " + items[i].1).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

/// Type an entry the way you would say it.
struct TypeEntrySheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var text: String

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Monday project Acme task mobile 10 AM to 4 PM", text: $text, axis: .vertical).lineLimit(2...5)
                } footer: {
                    Text(Settings.useClaude && Settings.claudeKey != nil
                         ? "Claude works out the day, line and hours, and you confirm before anything changes."
                         : "Say the day, the project, the task and the times or hours.")
                }
            }
            .navigationTitle("Type an entry")
            .navigationBarTitleDisplayMode(.inline)
            .guardedBack(changed: !text.trimmingCharacters(in: .whitespaces).isEmpty, save: add) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    func add() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        dismiss()
        DispatchQueue.main.async { model.handleSpoken([t]) }
    }
}

/// The ‹ Back button at the top left of a sheet.
struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                Text("Back")
            }
        }
        .accessibilityLabel("Back")
    }
}

/// A sheet you type in: ‹ Back asks whether to save when something changed,
/// and a swipe down can't close it and lose the changes.
struct GuardedBack: ViewModifier {
    let changed: Bool
    let save: () -> Void
    let close: () -> Void
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(changed)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BackButton { if changed { asking = true } else { close() } }
                }
            }
            .confirmationDialog("Save changes?", isPresented: $asking, titleVisibility: .visible) {
                Button("Save") { save() }
                Button("Discard", role: .destructive) { close() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("You changed this entry. Do you want to keep the changes?")
            }
    }
}

extension View {
    func guardedBack(changed: Bool, save: @escaping () -> Void, close: @escaping () -> Void) -> some View {
        modifier(GuardedBack(changed: changed, save: save, close: close))
    }
}
