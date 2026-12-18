import SwiftUI
import WebKit
import UserNotifications

@main
struct PSOTimesheetApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onAppear {
#if DUO && DEBUG
                    // Simulator screenshots of the Duo layout: a sample week, no PSOhub, no prompts.
                    if ProcessInfo.processInfo.arguments.contains("-duoDemo") {
                        if model.state == nil { model.loadDuoDemo() }
                        return
                    }
#endif
                    if model.state == nil { model.start() }
                    UNUserNotificationCenter.current().delegate = ReminderDelegate.shared
                    Task { await Reminders.start() }
                }
                .onChange(of: phase) { _, now in
#if DUO && DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-duoDemo") { return }
#endif
                    if now == .active { model.becameActive() }
                    if now == .background { Reminders.schedule() }
                }
        }
        // iOS wakes the app now and then while it is closed: set the reminders ahead again.
        .backgroundTask(.appRefresh(Reminders.refreshID)) {
            await Reminders.scheduleNow()
        }
    }
}

enum Theme {
    static let teal = Color(hex: 0x1F3A45)
    static let accent = Color(hex: 0xE8896A)
    static let green = Color(hex: 0x3E8E83)
    static let ink = Color(hex: 0x22313A)
    static let muted = Color(hex: 0x6B7A83)
    static let line = Color(hex: 0xE3E8EB)
    static let paper = Color(hex: 0xF5F7F8)
    static let editFill = Color(hex: 0xFFF1EA)
    static let full = Color(hex: 0xDCEFEC)
    static let part = Color(hex: 0xFCE8DF)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// PSOhub's page. It stays on screen behind the app so its scripts keep running.
struct WebHost: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> UIView {
        let box = UIView()
        box.clipsToBounds = true
        return box
    }
    func updateUIView(_ box: UIView, context: Context) {
        if web.superview !== box {
            web.removeFromSuperview()
            web.translatesAutoresizingMaskIntoConstraints = true
            web.frame = box.bounds
            web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            box.addSubview(web)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                WebHost(web: model.bridge.web)
                    .frame(width: model.webMode ? geo.size.width : 1280,
                           height: model.webMode ? max(geo.size.height - 56, 100) : 860)
                    .offset(y: model.webMode ? 56 : 0)
                Group {
                    if model.webMode { webBar } else { content.background(Theme.paper) }
                }
                .frame(width: geo.size.width, height: model.webMode ? 56 : geo.size.height, alignment: .top)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .background(Theme.paper.ignoresSafeArea())
        .chrome(alerts: model.sheet == nil)
        .sheet(item: $model.sheet) { sheet in
            SheetHost(sheet: sheet).chrome(alerts: true).environmentObject(model)
        }
    }

    @ViewBuilder var content: some View {
        switch model.screen {
        case .busy(let text): BusyView(text: text)
        case .login(let error): LoginView(error: error)
        case .problem(let text, let retry, let showPage): ProblemView(text: text, retry: retry, showPage: showPage)
        case .week: WeekView()
        }
    }

    var webBar: some View {
        HStack(spacing: 10) {
            Button { model.leaveWeb() } label: {
                Label("Back to app", systemImage: "chevron.left").font(.headline)
            }
            .buttonStyle(.borderedProminent).tint(Theme.teal)
            Text(model.webHint).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(Color.white)
    }
}

struct SheetHost: View {
    @EnvironmentObject var model: AppModel
    let sheet: Sheet
    var body: some View {
        switch sheet {
        case .addTime: AddTimeSheet()
        case .hours(let r): HoursSheet(req: r)
        case .addLine(let k): AddLineSheet(startKind: k)
        case .meetings: MeetingsSheet()
        case .settings: SettingsSheet()
        case .typeEntry(let t): TypeEntrySheet(text: t)
        case .pick(let p): SearchPickView(title: p.title, items: p.items) { i in p.pick(i) }
        case .voice(let d): VoiceResultSheet(start: d)
        case .undo: UndoSheet()
        }
    }
}

/// Alerts, the progress box and short messages, drawn over whatever is on top.
struct Chrome: ViewModifier {
    @EnvironmentObject var model: AppModel
    let alerts: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if let title = model.jobTitle {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().controlSize(.large)
                            Text(title).font(.headline).multilineTextAlignment(.center)
                            if !model.jobStep.isEmpty {
                                Text(model.jobStep).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineLimit(4)
                            }
                            if model.jobCanStop {
                                Button("Stop") { model.stopJob() }.buttonStyle(.bordered)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: 320)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let t = model.toastText {
                    Text(t)
                        .font(.subheadline).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.ink.opacity(0.94)))
                        .padding(.horizontal, 20).padding(.bottom, 90)
                        .onTapGesture { model.toastText = nil }
                        .transition(.opacity)
                }
            }
            .alert(model.alert?.title ?? "", isPresented: Binding(
                get: { alerts && model.alert != nil },
                set: { if !$0 { model.alert = nil } }
            ), presenting: model.alert) { a in
                ForEach(Array(a.actions.enumerated()), id: \.offset) { _, act in
                    // Run after the alert closes, so an action can open the next alert.
                    Button(act.label, role: act.role) { DispatchQueue.main.async { act.run() } }
                }
            } message: { a in
                Text(a.message)
            }
    }
}

extension View {
    func chrome(alerts: Bool) -> some View { modifier(Chrome(alerts: alerts)) }

    /// iPhone Duo: keeps a form a comfortable width on the wide inner screen. Does nothing in the normal build.
    @ViewBuilder func duoReadable(_ width: CGFloat = 540) -> some View {
#if DUO
        self.frame(maxWidth: width).frame(maxWidth: .infinity)
#else
        self
#endif
    }
}
