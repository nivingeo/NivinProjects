import SwiftUI

// Only in the iPhone Duo build (target PSOTimesheetDuo, compiled with DUO).
//
// iPhone Duo has a 5.4-inch outer screen and a 7.6-inch inner screen that folds.
// A window at least `wideFrom` points wide (the inner screen, or the outer screen
// turned sideways) shows two columns: the week and calendar on the left, the chosen
// day on the right. A narrower window (outer screen upright, or half of the inner
// screen in Split View) keeps the usual one-column iPhone layout.

enum DuoLayout {
    static let wideFrom: CGFloat = 600
    /// Width of the left column for a window `total` points wide.
    static func sideWidth(_ total: CGFloat) -> CGFloat { min(max(total * 0.42, 290), 380) }
}

struct DuoWeekBody: View {
    @EnvironmentObject var model: AppModel
    let s: PageState
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    WeekNav(s: s)
                    DayList(s: s)
                    Divider().padding(.vertical, 2)
                    MonthContent()
                }
                .padding(14)
            }
            .frame(width: DuoLayout.sideWidth(width))
            .background(Theme.line.opacity(0.45))
            Rectangle().fill(Theme.line).frame(width: 1)
            ScrollView {
                VStack(spacing: 12) {
                    if model.viewOnly(s) { ReadOnlyNote(s: s) }
                    DayDetail(s: s)
                    Spacer(minLength: 20)
                }
                .padding(.top, 12)
            }
            .refreshable { await model.refresh() }
        }
    }
}

/// The week's days one under the other, each with its hours and a bar towards 8 hours.
struct DayList: View {
    @EnvironmentObject var model: AppModel
    let s: PageState

    var body: some View {
        VStack(spacing: 6) {
            ForEach(s.dayLabels.indices, id: \.self) { d in
                let h = model.dayHours(s, d)
                let edited = model.edits.keys.contains { $0.day == d }
                let chosen = d == model.selectedDay
                let date = s.mondayDate.map { DateUtil.addDays($0, d) }
                Button { model.selectedDay = d } label: {
                    VStack(spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(date.map { DateUtil.format($0, "EEE") } ?? s.dayLabels[d])
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 40, alignment: .leading)
                            Text(date.map { DateUtil.format($0, "d MMM") } ?? "").font(.subheadline)
                            Spacer(minLength: 4)
                            Text((h > 0 ? shortHours(h) + " h" : "–") + (edited ? " •" : ""))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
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
                    .padding(.vertical, 10).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(chosen ? Theme.teal : Color.white))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DayList.spoken(date, s.dayLabels[d], h))
            }
        }
    }

    static func spoken(_ date: Date?, _ label: String, _ h: Double) -> String {
        (date.map { DateUtil.format($0, "EEEE d MMMM") } ?? label) + ", \(shortHours(h)) hours"
    }
}

#if DEBUG
/// Sample week for simulator screenshots only (launch argument -duoDemo). Not in the shipped Release build.
extension AppModel {
    func loadDuoDemo() {
        let mon = DateUtil.mondayOf(Date())
        func line(_ row: Int, _ task: String, _ hours: [String]) -> Line {
            Line(row: row, task: task, role: "Consultant", total: "",
                 days: hours.map { DayCell(value: $0, locked: false) })
        }
        var st = PageState()
        st.app = true; st.timesheet = true; st.list = true
        st.weekTitle = "Timesheet"
        st.weekLabel = "Week of " + DateUtil.format(mon, "d MMM")
        st.weekMonday = DateUtil.dayString(mon)
        st.dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        st.groups = [
            LineGroup(title: "Acme Utilities", lines: [
                line(0, "Extended Hypercare Support", ["6", "8", "4", "7.5", "", "", ""]),
                line(1, "Mobile app rollout", ["2", "", "4", "", "3", "", ""]),
            ]),
            LineGroup(title: "Internal", lines: [
                line(2, "Team meetings", ["", "", "", "0.5", "1", "", ""]),
            ]),
        ]
        state = st
        selectedDay = 2
        screen = .week
    }
}
#endif
