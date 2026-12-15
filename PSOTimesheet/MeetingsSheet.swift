import SwiftUI
import UIKit

/// Meetings from the one work Outlook account added to the iPhone, ready to add as hours. Personal calendars are never read.
struct MeetingsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var access = false
    @State private var asked = false
    @State private var accounts: [WorkAccount] = []
    @State private var meetings: [Meeting] = []
    @State private var targets: [AppModel.MeetTarget] = []
    @State private var targetOf: [String: String] = [:]
    @State private var ticked: Set<String> = []
    @State private var added: Set<String> = []
    @State private var choosingFor: Meeting?

    var body: some View {
        NavigationStack {
            List {
                if !access {
                    Section {
                        if model.meetings.denied {
                            Text("Calendar access is off for PSO Timesheet. Turn on Full Access in Settings > Privacy & Security > Calendars > PSO Timesheet.")
                            Button("Open Settings") {
                                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                            }
                        } else {
                            Text("The app reads the meetings of your work Outlook account on this iPhone. Only that one company account is read, never personal calendars.")
                            Button("Allow calendar access") { Task { await ask() } }
                        }
                    }
                } else if accounts.isEmpty {
                    WorkCalendarHelp()
                    Section { Button("Check again") { reload() } }
                } else if model.meetings.account == nil {
                    Section {
                        ForEach(accounts) { a in
                            Button(a.name) { model.meetings.account = a.id; reload() }
                        }
                    } header: { Text("Which work account?") }
                } else {
                    Section {
                        HStack {
                            Label(model.meetings.accountName, systemImage: "envelope").lineLimit(1).font(.subheadline)
                            Spacer()
                            if accounts.count > 1 {
                                Menu {
                                    ForEach(accounts) { a in Button(a.name) { model.meetings.account = a.id; reload() } }
                                } label: { Text("Change") }
                            }
                        }
                        .tint(Theme.teal)
                        Text("Meetings come only from this work Outlook account.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    if meetings.isEmpty {
                        Section { Text("Your work Outlook calendar has no meetings for this week.").foregroundStyle(Theme.muted) }
                    } else {
                        Section {
                            Text("Each meeting goes on its own day at its own start and end time. A meeting with no line waits on the week until you choose one; only meetings with a line go to PSOhub when you tap Save.")
                                .font(.caption).foregroundStyle(Theme.muted)
                            HStack {
                                Button("Tick all") { ticked = Set(meetings.filter { !added.contains($0.key) }.map(\.key)) }
                                Spacer()
                                Button("Clear") { ticked = [] }
                            }
                            .buttonStyle(.borderless).tint(Theme.teal)
                        }
                        ForEach(Array(byDay.enumerated()), id: \.offset) { _, group in
                            Section(DateUtil.format(group.0, "EEEE d MMMM")) {
                                ForEach(group.1) { m in meetingRow(m) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Meetings this week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button(addLabel) { add() }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .disabled(picked.isEmpty)
                }
            }
            .sheet(item: $choosingFor) { m in
                SearchPickView(title: "Line for “\(m.title)”", items: targets.map { ($0.title, $0.sub) }) { i in
                    targetOf[m.key] = targets[i].key
                    ticked.insert(m.key)
                }
            }
        }
        .task { await ask() }
    }

    var byDay: [(Date, [Meeting])] {
        var out: [(Date, [Meeting])] = []
        for m in meetings {
            let d = DateUtil.startOfDay(m.begin)
            if let i = out.firstIndex(where: { $0.0 == d }) { out[i].1.append(m) } else { out.append((d, [m])) }
        }
        return out
    }

    var picked: [Meeting] { meetings.filter { ticked.contains($0.key) } }

    var addLabel: String {
        let mins = picked.reduce(0) { $0 + $1.minutes }
        return picked.isEmpty ? "Tick meetings to add" : "Add \(picked.count) (\(shortHours((Double(mins) / 15).rounded() * 0.25)) h)"
    }

    func meetingRow(_ m: Meeting) -> some View {
        let on = ticked.contains(m.key)
        let target = targetOf[m.key].flatMap { k in targets.first { $0.key == k } }
        let wasAdded = added.contains(m.key)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                if on { ticked.remove(m.key) } else { ticked.insert(m.key) }
            } label: {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Theme.green : Theme.muted)
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 3) {
                Text(m.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("\(DateUtil.format(m.begin, "h:mm a")) – \(DateUtil.format(m.end, "h:mm a")) · \(shortHours(Double(m.minutes) / 60)) h")
                    .font(.caption).foregroundStyle(Theme.muted)
                Button { choosingFor = m } label: {
                    Text(target.map { "→ \($0.title) · \($0.sub)" } ?? "No line yet · choose one ›")
                        .font(.caption).foregroundStyle(target == nil ? Theme.accent : Theme.teal).lineLimit(2)
                }
                .buttonStyle(.borderless)
                if wasAdded {
                    HStack {
                        Text("Added already").font(.caption2).foregroundStyle(Theme.green)
                        Button("Add again") { ticked.insert(m.key) }.font(.caption2).buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    func ask() async {
        if !model.meetings.hasAccess && !asked && !model.meetings.denied {
            asked = true
            _ = await model.meetings.requestAccess()
        }
        access = model.meetings.hasAccess
        reload()
    }

    func reload() {
        guard access else { return }
        accounts = model.meetings.workAccounts(prefer: Settings.email)
        if let a = model.meetings.account, !accounts.contains(where: { $0.id == a }) { model.meetings.account = nil }
        if model.meetings.account == nil, accounts.count == 1 { model.meetings.account = accounts[0].id }
        guard model.meetings.account != nil, let s = model.state, let mon = s.mondayDate, let week = s.weekMonday else { return }
        meetings = model.meetings.week(mon, days: s.dayLabels.count)
        targets = model.meetTargets(s)
        added = model.meetings.added(week)
        var map: [String: String] = [:]
        var tick: Set<String> = []
        for m in meetings {
            if let t = model.suggest(m, targets) { map[m.key] = t.key }
            if !added.contains(m.key) { tick.insert(m.key) }
        }
        targetOf = map
        ticked = tick
    }

    func add() {
        let p = picked, map = targetOf
        dismiss()
        DispatchQueue.main.async { model.addMeetings(p, map) }
    }
}

/// The steps that put the work Outlook calendar on the iPhone, with no IT setup in this app.
struct WorkCalendarHelp: View {
    var body: some View {
        Section {
            Text("1. Open the iPhone's Settings > Apps > Calendar > Calendar Accounts > Add Account (on iOS 17: Settings > Calendar > Accounts > Add Account).")
            Text("2. Choose Microsoft Exchange, type your work email, then tap Sign In and sign in on Microsoft's page.")
            Text("3. Leave Calendars turned on and tap Save. Then come back here.")
            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
        } header: { Text("Add your work Outlook calendar") } footer: {
            Text("Only that work account is read. If the iPhone can't add it, your company doesn't allow work calendars on phones this way.")
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pull = Settings.pullOnSignIn
    @State private var claude = Settings.useClaude
    @State private var hasKey = Settings.claudeKey != nil
    @State private var keyText = ""
    @State private var keyProblem: String?
    @State private var workName = ""
    @State private var workAccounts: [WorkAccount] = []
    @State private var remOn = Reminders.enabled
    @State private var remTimes = Reminders.times
    @State private var remWeekdays = Reminders.weekdaysOnly
    @State private var remVoice = Reminders.voice
    @State private var remAllowed = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let cat = model.catalog
                    LabeledContent("Customers", value: "\(cat.customerCount)")
                    LabeledContent("Projects", value: "\(cat.projectCount)")
                    LabeledContent("Line IDs", value: "\(cat.lineCount)")
                    LabeledContent("Last pulled", value: cat.updatedAt.timeIntervalSince1970 > 0
                                   ? DateUtil.format(cat.updatedAt, "d MMM, h:mm a") : "Never")
                    if cat.missingCount > 0 {
                        Text("\(cat.missingCount) \(plural(cat.missingCount, "customer isn't", "customers aren't")) fully read yet. Pull everything reads only those.")
                            .font(.footnote).foregroundStyle(Theme.accent)
                    }
                    Toggle("Check PSOhub for new projects when I sign in", isOn: $pull)
                        .onChange(of: pull) { _, v in Settings.pullOnSignIn = v }
                    Button("Pull everything from PSOhub") { dismiss(); Task { await model.syncAll() } }
                    Button("Refresh everything") { dismiss(); DispatchQueue.main.async { model.refreshEverything() } }
                } header: { Text("Lists on this iPhone") } footer: {
                    Text("Customers, projects and line IDs stay on this iPhone, so the pickers open at once without asking PSOhub.")
                }
                Section {
                    Toggle("Use Claude to understand what I say", isOn: $claude)
                        .onChange(of: claude) { _, v in Settings.useClaude = v }
                    if hasKey {
                        LabeledContent("Claude API key", value: "Saved on this iPhone")
                        Button("Remove the key", role: .destructive) { Settings.claudeKey = nil; hasKey = false }
                    } else {
                        SecureField("Paste your key (starts sk-ant-)", text: $keyText)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save the key") {
                            let k = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard k.hasPrefix("sk-ant-") else { keyProblem = "A Claude API key starts with sk-ant-."; return }
                            Settings.claudeKey = k; keyText = ""; keyProblem = nil; hasKey = true
                        }
                        .disabled(keyText.isEmpty)
                        if let keyProblem { Text(keyProblem).foregroundStyle(.red).font(.footnote) }
                    }
                } header: { Text("Voice with Claude") } footer: {
                    Text("When it's on, what you say and the names of your projects and lines go to Anthropic's Claude API (model \(AiParser.model)) to work out the entry. Get a key at console.anthropic.com. Without a key, the iPhone reads the entry itself.")
                }
                Section {
                    LabeledContent("Reading", value: workName.isEmpty ? "Not chosen yet" : workName)
                    if workAccounts.count > 1 {
                        Picker("Work account", selection: Binding(get: { model.meetings.account ?? "" },
                                                                  set: { model.meetings.account = $0; workName = model.meetings.accountName })) {
                            ForEach(workAccounts) { a in Text(a.name).tag(a.id) }
                        }
                    }
                } header: { Text("Work Outlook calendar") } footer: {
                    Text("Meetings come only from this one work account added to the iPhone's Calendar. Personal calendars are never read.")
                }
                Section {
                    Toggle("Remind me when today's timesheet isn't filed", isOn: $remOn)
                        .onChange(of: remOn) { _, v in Reminders.enabled = v; Reminders.schedule() }
                    ForEach(remTimes, id: \.self) { t in
                        DatePicker("Reminder", selection: Binding(
                            get: { Calendar.current.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: Date()) ?? Date() },
                            set: { d in
                                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                                var list = remTimes.filter { $0 != t }
                                list.append((c.hour ?? 17) * 60 + (c.minute ?? 0))
                                remTimes = Array(Set(list)).sorted()
                                Reminders.times = remTimes; Reminders.schedule()
                            }), displayedComponents: .hourAndMinute)
                    }
                    .onDelete { idx in
                        guard remTimes.count > idx.count else { return }
                        remTimes.remove(atOffsets: idx); Reminders.times = remTimes; Reminders.schedule()
                    }
                    if remTimes.count < 6 {
                        Button("Add a time") {
                            remTimes = Array(Set(remTimes + [min((remTimes.last ?? 19 * 60) + 60, 23 * 60)])).sorted()
                            Reminders.times = remTimes; Reminders.schedule()
                        }
                    }
                    Toggle("Weekdays only (Monday to Friday)", isOn: $remWeekdays)
                        .onChange(of: remWeekdays) { _, v in Reminders.weekdaysOnly = v; Reminders.schedule() }
                    Toggle("Say it out loud", isOn: $remVoice)
                        .onChange(of: remVoice) { _, v in Reminders.voice = v; Reminders.schedule() }
                    if !remAllowed {
                        Text("Notifications are off for PSO Timesheet, so reminders can't show.").foregroundStyle(Theme.accent)
                        Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    }
                    Button("Try the reminder now") { Reminders.tryNow() }
                } header: { Text("Daily reminders") } footer: {
                    Text("Reminders come even when the app is closed, but only on days the app hasn't seen filled: hours saved in PSOhub and nothing waiting on this iPhone. If you fill in the timesheet on the PSOhub website, open this app once so it sees it and stops that day's reminders. The voice plays as the notification sound, so it is quiet when the iPhone is on silent or a Focus is on. Open the app at least every two weeks so the reminders stay set ahead. Swipe a time left to remove it.")
                }
                Section {
                    LabeledContent("Signed in as", value: Settings.email.isEmpty ? "—" : Settings.email)
                    Button("Sign out", role: .destructive) { dismiss(); DispatchQueue.main.async { model.signOut() } }
                } footer: {
                    Text("PSO Timesheet \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") for iPhone. Nothing is ever submitted for approval from the app.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            workAccounts = model.meetings.workAccounts(prefer: Settings.email)
            workName = model.meetings.accountName
            remAllowed = await Reminders.allowed()
        }
    }
}
