import SwiftUI

/// What a spoken entry came to. A part left nil wasn't clear, so the person chooses it.
struct VoiceDraft: Identifiable {
    let id = UUID()
    var heard: String
    var date: Date?
    var task: String?
    var group: String?
    var start: Double?
    var end: Double?
    var hours: Double?
    var desc = ""
    /// A line from the PSOhub list that isn't on the week yet: it's added when the entry is recorded.
    var add: AiParser.Candidate?
}

/// "Check your entry": what was heard, matched to a date, line, times and hours.
/// Tap any part to change it; Record in PSOhub saves that day in PSOhub at once.
struct VoiceResultSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var d: VoiceDraft
    @State private var picking = false
    @State private var timesOn = false
    @State private var startClock = Date()
    @State private var endClock = Date()

    init(start: VoiceDraft) {
        _d = State(initialValue: start)
        _timesOn = State(initialValue: start.start != nil)
        let base = DateUtil.startOfDay(Date())
        _startClock = State(initialValue: base.addingTimeInterval((start.start ?? 9) * 3600))
        _endClock = State(initialValue: base.addingTimeInterval((start.end ?? ((start.start ?? 9) + (start.hours ?? 1))) * 3600))
    }

    var body: some View {
        let note = model.voiceNote(d)
        NavigationStack {
            Form {
                Section {
                    Text("Heard: “\(d.heard)”").font(.subheadline).foregroundStyle(Theme.muted)
                }
                Section {
                    dateRow
                    Button { picking = true } label: {
                        row("Line", d.task.map { "\($0)\n\(d.group ?? "")" + (model.isNewLine(d) ? "\nNew on this week" : "") }, ask: "Choose a line")
                    }
                    Toggle("Start and end times", isOn: $timesOn)
                        .tint(Theme.teal)
                        .onChange(of: timesOn) { _, on in
                            if on { setTimes() } else { d.start = nil; d.end = nil }
                        }
                    if timesOn {
                        DatePicker("Start", selection: $startClock, displayedComponents: .hourAndMinute)
                            .onChange(of: startClock) { _, _ in setTimes() }
                        DatePicker("End", selection: $endClock, displayedComponents: .hourAndMinute)
                            .onChange(of: endClock) { _, _ in setTimes() }
                    }
                    hoursRow
                }
                Section("Description (optional)") {
                    TextField("What you worked on", text: $d.desc, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Text(note.text).font(.footnote).foregroundStyle(note.ready ? Theme.muted : Theme.accent)
                    Button {
                        let out = d
                        dismiss()
                        DispatchQueue.main.async { model.recordVoice(out, toPso: true) }
                    } label: {
                        Text("Record in PSOhub").bold().frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.green)
                    .disabled(!note.ready)
                    HStack {
                        Button("Speak again") { dismiss(); DispatchQueue.main.async { model.sheet = .typeEntry(d.heard) } }
                        Spacer()
                        Button("Keep on phone") {
                            let out = d
                            dismiss()
                            DispatchQueue.main.async { model.recordVoice(out, toPso: false) }
                        }
                        .disabled(!note.ready)
                    }
                    .buttonStyle(.bordered).tint(Theme.teal)
                }
            }
            .navigationTitle("Check your entry")
            .navigationBarTitleDisplayMode(.inline)
            .guardedBack(changed: !d.desc.isEmpty, save: {
                guard note.ready else { return }
                let out = d
                dismiss()
                DispatchQueue.main.async { model.recordVoice(out, toPso: true) }
            }) { dismiss() }
            .sheet(isPresented: $picking) {
                // The sentence's best matches first, then the week's lines, then the whole PSOhub list.
                let choices = model.lineChoices(d)
                SearchPickView(title: "Which line?",
                               items: choices.map { ($0.1, String($0.2.prefix(80))) },
                               loadLabel: choices.isEmpty ? "Pull from PSOhub" : nil,
                               load: choices.isEmpty ? { await model.syncAll() } : nil) { i in
                    d = model.choose(d, choices[i].0)
                }
            }
        }
    }

    func row(_ name: String, _ value: String?, ask: String, needed: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Theme.muted).frame(width: 64, alignment: .leading)
            if let value {
                Text(value).bold().foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            } else {
                Text(ask).bold().foregroundStyle(needed ? Theme.accent : Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder var dateRow: some View {
        if let date = d.date {
            DatePicker("Date", selection: Binding(get: { date }, set: { d.date = DateUtil.startOfDay($0) }), displayedComponents: .date)
        } else {
            row("Date", nil, ask: "Choose a date")
            HStack {
                Button("Today") { d.date = DateUtil.startOfDay(Date()) }
                Button("Yesterday") { d.date = DateUtil.addDays(DateUtil.startOfDay(Date()), -1) }
                Button("Pick a day") { d.date = DateUtil.startOfDay(Date()) }
            }
            .buttonStyle(.bordered).tint(Theme.teal)
        }
    }

    var hoursRow: some View {
        HStack {
            Text("Hours").foregroundStyle(Theme.muted)
            Spacer()
            Button { setHours(max((d.hours ?? 0) - 0.5, 0)) } label: { Image(systemName: "minus").frame(width: 36, height: 30) }
            Text(d.hours.map { "\(shortHours($0)) h" } ?? "Choose")
                .font(.headline.monospacedDigit())
                .foregroundStyle(d.hours == nil ? Theme.accent : Theme.ink)
                .frame(minWidth: 70)
            Button { setHours(min((d.hours ?? 0) + 0.5, 24)) } label: { Image(systemName: "plus").frame(width: 36, height: 30) }
        }
        .buttonStyle(.bordered).tint(Theme.teal)
    }

    func clock(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }

    func setTimes() {
        let a = clock(startClock), b = clock(endClock)
        d.start = a
        d.end = b
        if b > a { d.hours = ((b - a) * 100).rounded() / 100 }
    }

    func setHours(_ h: Double) {
        d.hours = h > 0 ? h : nil
        if timesOn, let a = d.start, h > 0 {
            d.end = a + h
            endClock = DateUtil.startOfDay(Date()).addingTimeInterval((a + h) * 3600)
        }
    }
}
