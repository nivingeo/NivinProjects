import SwiftUI

/// Pick what to log time on: a line on the week, any project PSOhub lists, or leave.
struct AddTimeSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if let s = model.state {
                    let groups = s.groups.filter { g in !directKinds.contains(g.title) && matches(g.title + " " + g.lines.map(\.task).joined(separator: " ")) }
                    if !groups.isEmpty {
                        Section("On this week") {
                            ForEach(groups, id: \.title) { g in
                                if g.lines.count == 1, let l = g.lines.first {
                                    Button { model.editHours(l) } label: { row(g.title, l.task) }
                                } else {
                                    NavigationLink { WeekTasks(group: g) } label: { row(g.title, "\(g.lines.count) tasks") }
                                }
                            }
                        }
                    }
                    let found = model.catalog.searchAll(query)
                    let items = sortItems(found.projects)
                    let searching = !Catalog.searchWords(query).isEmpty
                    if searching, let s = model.state, s.groups.allSatisfy({ g in directKinds.contains(g.title) || !matches(g.title + " " + g.lines.map(\.task).joined(separator: " ")) }) {
                        Section { Text("Nothing on this week matches \u{201C}\(query)\u{201D}.").font(.footnote).foregroundStyle(Theme.muted) }
                    }
                    if !found.lines.isEmpty {
                        Section("Matching line IDs (\(found.lines.count))") {
                            ForEach(Array(found.lines.prefix(50).enumerated()), id: \.offset) { _, h in
                                let on = model.state?.lines.contains { $0.task == h.line } ?? false
                                Button { model.takeNew(pending(h.item, h.line)) } label: {
                                    row(h.line, (h.item.tab == "Internal" ? "Internal · " : "") + h.item.customer + " - " + h.item.project
                                        + (on ? " · On this week" : " · Adds to this week"))
                                }
                            }
                            if found.lines.count > 50 {
                                Text("Showing 50 of \(found.lines.count). Add another word to narrow it down.").font(.footnote).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    Section(searching ? "Matching projects (\(items.count))" : "All your projects (\(model.catalog.projectCount))") {
                        if model.catalog.projectCount == 0 {
                            Button { Task { await model.syncAll() } } label: {
                                Label("Pull your projects from PSOhub", systemImage: "arrow.down.circle")
                            }
                        }
                        ForEach(items, id: \.key) { item in
                            let sub = (item.tab == "Internal" ? "Internal · " : "") + item.customer
                            if item.lines.count == 1, let ln = item.lines.first {
                                Button { model.takeNew(pending(item, ln)) } label: { row(item.project, sub + " · " + ln) }
                            } else {
                                NavigationLink { LineIds(item: item) } label: {
                                    row(item.project, sub + (item.lines.isEmpty ? " · line IDs not loaded" : " · \(item.lines.count) line IDs"))
                                }
                            }
                        }
                    }
                    let leave = directKinds.filter { matches($0) }
                    if !leave.isEmpty {
                        Section("Leave") {
                            ForEach(leave, id: \.self) { k in
                                Button { model.takeNew(PendingLine.create(k)) } label: { row(k, "Leave line") }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search customer, project, task or line ID")
            .navigationTitle("Add time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { BackButton { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        Button("Copy last week") {
                            model.pressThenWeb("copy", "Check what PSOhub copied (confirm if it asks), then tap Back to app.")
                        }
                        Spacer()
                        Button("Add a line") { model.sheet = .addLine("Project") }
                    }
                }
            }
        }
    }

    func sortItems(_ list: [CatalogItem]) -> [CatalogItem] {
        list.sorted { a, b in
            if a.tab != b.tab { return a.tab == "Project" }
            if a.customer != b.customer { return a.customer.localizedCaseInsensitiveCompare(b.customer) == .orderedAscending }
            return a.project.localizedCaseInsensitiveCompare(b.project) == .orderedAscending
        }
    }

    /// Every word of the search is in the text, ignoring case and separators such as _ - . ( ).
    func matches(_ text: String) -> Bool {
        let hay = Catalog.searchable(text)
        return Catalog.searchWords(query).allSatisfy { hay.contains($0) }
    }

    func row(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Theme.ink).lineLimit(2)
            Text(sub).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
        }
    }
}

func pending(_ item: CatalogItem, _ line: String) -> PendingLine {
    let isInternal = item.tab == "Internal"
    return PendingLine.create(isInternal ? "Internal" : "Project", tab: isInternal ? "Internal" : "Project",
                              customer: item.customer, project: item.project, lineId: line)
}

struct WeekTasks: View {
    @EnvironmentObject var model: AppModel
    let group: LineGroup
    var body: some View {
        List(group.lines) { l in
            Button { model.editHours(l) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.task).foregroundStyle(Theme.ink)
                    if !l.role.isEmpty { Text(l.role).font(.caption).foregroundStyle(Theme.muted) }
                }
            }
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LineIds: View {
    @EnvironmentObject var model: AppModel
    let item: CatalogItem
    @State private var lines: [String] = []

    var body: some View {
        List {
            Button {
                Task {
                    if let r = await model.loadOptions(kind: item.tab == "Internal" ? "Internal" : "Project", field: "Line ID",
                                                       customer: item.customer, project: item.project) {
                        lines = r.opts
                    }
                }
            } label: { Label("Load line IDs from PSOhub", systemImage: "arrow.down.circle") }
            if lines.isEmpty { Text("No line IDs on this phone yet.").foregroundStyle(Theme.muted) }
            ForEach(lines, id: \.self) { ln in
                Button { model.takeNew(pending(item, ln)) } label: { Text(ln).foregroundStyle(Theme.ink) }
            }
        }
        .navigationTitle(item.project)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { lines = model.catalog.item(item.tab, item.customer, item.project)?.lines ?? item.lines }
    }
}

/// Add a line to the week: project, internal, absence or holiday. It stays on the phone until Save.
struct AddLineSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let startKind: String

    @State private var kind = "Project"
    @State private var customer = ""
    @State private var project = ""
    @State private var lineId = ""
    @State private var desc = ""
    @State private var hours = 0.0
    @State private var days: Set<Int> = []
    @State private var times: Times?
    @State private var picking: Field?
    @State private var hoursReq: HoursRequest?
    @State private var ready = false
    @State private var opened = ""
    @State private var problem: String?

    var snapshot: String { "\(kind)|\(customer)|\(project)|\(lineId)|\(desc)|\(hours)|\(days.sorted())|\(String(describing: times))" }
    var changed: Bool { !opened.isEmpty && snapshot != opened }
    var canAdd: Bool { direct || (!project.isEmpty && !lineId.isEmpty) }

    enum Field: String, Identifiable { case customer = "Customer", project = "Project", line = "Line ID"; var id: String { rawValue } }

    var tab: String { kind == "Internal" ? "Internal" : "Project" }
    var direct: Bool { directKinds.contains(kind) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(["Project", "Internal"] + directKinds, id: \.self) { k in
                                Button(k) { setKind(k) }
                                    .buttonStyle(.bordered).tint(kind == k ? Theme.accent : Theme.teal)
                            }
                        }
                    }
                }
                if direct {
                    Section {
                        Text(kind == "Absence"
                             ? "PSOhub's Add new line form has no field for the absence type, so the app adds an Absence line. Choose the type on PSOhub's page if it asks."
                             : "The app adds a \(kind) line to this week.")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                } else {
                    Section {
                        pickRow(.customer, customer)
                        pickRow(.project, project).disabled(customer.isEmpty && kind == "Project")
                        pickRow(.line, lineId).disabled(project.isEmpty)
                    } footer: {
                        Text("Lists come from this phone. Tap Load to ask PSOhub for new ones.")
                    }
                }
                Section("Description (optional)") {
                    TextField("What you worked on", text: $desc, axis: .vertical).lineLimit(2...4)
                }
                Section("Time") {
                    Button {
                        guard let s = model.state else { return }
                        let p = current
                        hoursReq = HoursRequest(line: model.blankLine(s, p), startDays: days.isEmpty ? [model.selectedDay] : days,
                                                subtitle: p.title, startHours: hours, startTimes: times, withDesc: false) { h, d, t, _ in
                            hours = h; days = d; times = t
                        }
                    } label: {
                        HStack {
                            Text(hours > 0 ? "\(shortHours(hours)) h on \(dayNames)" : "No hours yet")
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                    }
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(.red) }
                }
                Section {
                    Button(action: add) {
                        Text(hours > 0 ? "Add with \(shortHours(hours)) h" : "Add to this week").font(.headline).frame(maxWidth: .infinity)
                    }
                    .disabled(!canAdd)
                    Button("Use PSOhub's own form instead") {
                        model.pressThenWeb("add", "Fill in PSOhub's Add new line form, then tap Back to app.")
                    }
                } footer: {
                    Text("The line stays on this phone until you tap Save.")
                }
            }
            .navigationTitle("Add a line")
            .navigationBarTitleDisplayMode(.inline)
            .guardedBack(changed: changed, save: add) { dismiss() }
            .sheet(item: $picking) { f in picker(f) }
            .sheet(item: $hoursReq) { r in HoursSheet(req: r).chrome(alerts: false).environmentObject(model) }
        }
        .onAppear {
            guard !ready else { return }
            ready = true
            setKind(startKind)
            DispatchQueue.main.async { opened = snapshot }
        }
    }

    func add() {
        guard canAdd else { problem = "Choose the project and line ID first."; return }
        let p = current
        let h = hours, d = days, t = times, text = desc
        dismiss()
        DispatchQueue.main.async { model.addPendingLine(p, h, d, t, desc: text) }
    }

    var current: PendingLine {
        direct ? PendingLine.create(kind) : PendingLine.create(kind, tab: tab, customer: customer, project: project, lineId: lineId)
    }

    var dayNames: String {
        let labels = model.state?.dayLabels ?? []
        return days.sorted().compactMap { $0 < labels.count ? String(labels[$0].prefix(3)) : nil }.joined(separator: ", ")
    }

    func setKind(_ k: String) {
        guard k != kind || customer.isEmpty else { return }
        kind = k
        project = ""; lineId = ""
        customer = k == "Internal" ? (model.catalog.customers("Internal").first ?? "") : ""
        if k == "Project", model.catalog.customers("Project").count == 1 { customer = model.catalog.customers("Project")[0] }
    }

    func pickRow(_ f: Field, _ value: String) -> some View {
        Button { picking = f } label: {
            HStack {
                Text(f.rawValue).foregroundStyle(Theme.muted)
                Spacer()
                Text(value.isEmpty ? "Choose…" : value).foregroundStyle(value.isEmpty ? Theme.accent : Theme.ink)
                    .lineLimit(2).multilineTextAlignment(.trailing)
            }
        }
    }

    /// The choices for a field, and what picking one does.
    func options(_ f: Field) -> [(String, String, () -> Void)] {
        let cat = model.catalog
        switch f {
        case .customer:
            return cat.customers(tab).map { c in (c, "", { customer = c; project = ""; lineId = "" }) }
        case .project:
            var out: [(String, String, () -> Void)] = cat.projects(tab, customer).map { p in (p, "", { project = p; lineId = "" }) }
            if kind == "Project" {
                for ic in cat.customers("Internal") {
                    for p in cat.projects("Internal", ic) {
                        out.append((p, "Internal · " + ic, { kind = "Internal"; customer = ic; project = p; lineId = "" }))
                    }
                }
            }
            return out
        case .line:
            return (cat.item(tab, customer, project)?.lines ?? []).map { l in (l, "", { lineId = l }) }
        }
    }

    func picker(_ f: Field) -> some View {
        let opts = options(f)
        return SearchPickView(title: f.rawValue, items: opts.map { ($0.0, $0.1) }, loadLabel: "Load \(f == .line ? "line IDs" : f.rawValue.lowercased() + "s") from PSOhub",
                              load: {
            picking = nil
            if let r = await model.loadOptions(kind: kind, field: f.rawValue, customer: customer, project: project) {
                if let c = r.customer { customer = c }
                if r.opts.isEmpty { model.toast("PSOhub listed nothing for \(f.rawValue).") }
                else { try? await Task.sleep(nanoseconds: 600_000_000); picking = f }
            }
        }) { i in opts[i].2() }
        .environmentObject(model)
    }
}
