import Foundation
import AVFoundation
import UserNotifications

/// When the daily timesheet reminders go off. Times are minutes after midnight.
enum ReminderTimes {
    static let defaults = [17 * 60, 18 * 60, 19 * 60]

    static func applies(_ day: Date, weekdaysOnly: Bool) -> Bool {
        let wd = Calendar.current.component(.weekday, from: day)  // 1 is Sunday, 7 is Saturday.
        return !weekdaysOnly || (wd != 1 && wd != 7)
    }

    /// A day counts as filed when PSOhub has its hours and nothing for it is waiting on the phone.
    static func filed(_ saved: Double?, _ unsaved: Bool) -> Bool { (saved ?? 0) > 0 && !unsaved }

    static func label(_ minutes: Int) -> String {
        let d = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short)
    }
}

/**
 The daily reminders to fill in the timesheet: by default at 5, 6 and 7 PM on weekdays, only
 on days that aren't filed. iOS shows the notification, plays a spoken voice clip the app
 makes on the iPhone, and vibrates as the iPhone's sound settings say.
 */
enum Reminders {
    static let voiceText = "Your timesheet for today isn't filed yet. Please fill in your timesheet."
    private static let prefix = "pso.remind."
    private static let soundName = "pso-reminder.caf"
    private static let d = UserDefaults.standard
    private static var synth: AVSpeechSynthesizer?

    static var enabled: Bool {
        get { d.object(forKey: "rem.on") == nil ? true : d.bool(forKey: "rem.on") }
        set { d.set(newValue, forKey: "rem.on") }
    }
    static var times: [Int] {
        get { let t = (d.array(forKey: "rem.times") as? [Int]) ?? []; return t.isEmpty ? ReminderTimes.defaults : Array(Set(t)).sorted() }
        set { d.set(Array(Set(newValue)).sorted(), forKey: "rem.times") }
    }
    static var weekdaysOnly: Bool {
        get { d.object(forKey: "rem.weekdays") == nil ? true : d.bool(forKey: "rem.weekdays") }
        set { d.set(newValue, forKey: "rem.weekdays") }
    }
    static var voice: Bool {
        get { d.object(forKey: "rem.voice") == nil ? true : d.bool(forKey: "rem.voice") }
        set { d.set(newValue, forKey: "rem.voice") }
    }

    /// What the app last saw of a day: the hours saved in PSOhub and whether changes wait on the phone.
    static func record(_ day: Date, saved: Double, unsaved: Bool) {
        let k = DateUtil.dayString(day)
        let was = isFiled(day)
        d.set(saved, forKey: "rem.saved|" + k)
        d.set(unsaved, forKey: "rem.unsaved|" + k)
        if was != isFiled(day) { schedule() }
    }

    static func isFiled(_ day: Date) -> Bool {
        let k = DateUtil.dayString(day)
        let saved = d.object(forKey: "rem.saved|" + k) == nil ? nil : d.double(forKey: "rem.saved|" + k)
        return ReminderTimes.filed(saved, d.bool(forKey: "rem.unsaved|" + k))
    }

    /// Asks once to show notifications, then sets the reminders.
    static func start() async {
        let c = UNUserNotificationCenter.current()
        let st = await c.notificationSettings()
        if st.authorizationStatus == .notDetermined && enabled {
            _ = try? await c.requestAuthorization(options: [.alert, .sound, .badge])
        }
        await MainActor.run { makeVoice() }
        schedule()
    }

    static func allowed() async -> Bool {
        let st = await UNUserNotificationCenter.current().notificationSettings()
        return st.authorizationStatus == .authorized || st.authorizationStatus == .provisional
    }

    /// iOS keeps up to 64 waiting notifications, so the next two weeks are set ahead and set again each time the app opens.
    static func schedule() {
        let c = UNUserNotificationCenter.current()
        c.getPendingNotificationRequests { reqs in
            c.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix(prefix) })
            guard enabled else { return }
            let now = Date()
            let cal = Calendar.current
            for add in 0..<14 {
                let day = DateUtil.addDays(DateUtil.startOfDay(now), add)
                guard ReminderTimes.applies(day, weekdaysOnly: weekdaysOnly), !isFiled(day) else { continue }
                for t in times {
                    guard let at = cal.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: day), at > now else { continue }
                    c.add(request(at, id: prefix + DateUtil.dayString(day) + "." + String(t)))
                }
            }
        }
    }

    static func request(_ at: Date, id: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Fill in your timesheet"
        content.body = "Today's timesheet isn't filed yet. Tap to open PSO Timesheet."
        content.sound = soundReady ? UNNotificationSound(named: UNNotificationSoundName(soundName)) : .default
        content.interruptionLevel = .active
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }

    /// Shows a reminder a few seconds from now, to try it.
    static func tryNow() {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pso.try",
            content: request(Date(), id: "x").content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
    }

    // MARK: - The spoken clip

    private static var soundURL: URL? {
        guard let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        return lib.appendingPathComponent("Sounds").appendingPathComponent(soundName)
    }

    private static var soundReady: Bool {
        voice && (soundURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
    }

    /// Records the reminder in the iPhone's own voice into Library/Sounds, where iOS looks for notification sounds.
    @MainActor
    static func makeVoice() {
        guard let url = soundURL, !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let s = AVSpeechSynthesizer()
        synth = s
        let u = AVSpeechUtterance(string: voiceText)
        u.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? "en-US") ?? AVSpeechSynthesisVoice(language: "en-US")
        var file: AVAudioFile?
        var done = false
        s.write(u) { buffer in
            guard !done, let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                done = true
                file = nil
                synth = nil
                schedule()
                return
            }
            if file == nil {
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: pcm.format.sampleRate,
                                               AVNumberOfChannelsKey: pcm.format.channelCount, AVLinearPCMBitDepthKey: 16,
                                               AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
                file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
            }
            try? file?.write(from: pcm)
        }
    }
}

/// Lets a reminder show and speak while the app is open too.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
