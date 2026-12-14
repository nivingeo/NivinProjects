import Foundation

/**
 Optional: asks Claude (with the user's own Anthropic API key) which timesheet line a
 spoken sentence means, and the date and hours. Without a key the app uses VoiceParser instead.
 There is no official Anthropic SDK for Swift, so this calls the Messages API over HTTPS.
 */
enum AiParser {
    struct Candidate: Hashable {
        let id: String
        /// project, internal, absence, holiday, public_holiday
        let kind: String
        let customer: String
        let project: String
        let line: String
        let onWeek: Bool
        var label: String {
            switch kind {
            case "absence": return "Absence"
            case "holiday": return "Holiday"
            case "public_holiday": return "Public Holiday"
            default: return [customer, project, line].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " | ")
            }
        }
    }

    struct Result {
        var date: Date?
        var start: Double?
        var end: Double?
        var hours: Double?
        var candidate: String?
        var kind: String
        var note: String
    }

    struct Failure: Error { let message: String }

    static let model = "claude-opus-5-5"
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    /// Week lines first, then PSOhub's lists, then the three no-project kinds.
    static func candidates(_ s: PageState?, _ catalog: [CatalogItem]) -> [Candidate] {
        var out: [Candidate] = []
        for g in s?.groups ?? [] {
            for l in g.lines {
                let k: String
                switch l.task.lowercased().trimmingCharacters(in: .whitespaces) {
                case "absence": k = "absence"
                case "holiday": k = "holiday"
                case "public holiday": k = "public_holiday"
                default: k = "project"
                }
                out.append(Candidate(id: "W\(l.row)", kind: k, customer: "", project: g.title, line: l.task, onWeek: true))
            }
        }
        var n = 0
        for item in catalog {
            for line in item.lines {
                out.append(Candidate(id: "C\(n)", kind: item.tab == "Internal" ? "internal" : "project",
                                     customer: item.customer, project: item.project, line: line, onWeek: false))
                n += 1
            }
        }
        for k in ["absence", "holiday", "public_holiday"] where !out.contains(where: { $0.kind == k }) {
            out.append(Candidate(id: "K_" + k, kind: k, customer: "", project: "", line: "", onWeek: false))
        }
        return out
    }

    static func systemPrompt(_ today: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE d MMMM yyyy"
        let day = f.string(from: today)
        return """
        You read one sentence that a consultant spoke into a timesheet app and fill in the fields.
        Today is \(day) (\(DateUtil.dayString(today))). Weeks start on Monday.
        - date: the day the hours are for, as YYYY-MM-DD. A weekday name with no date means that day in the current week, or the most recent one if it has passed and "last" was said. "Today" and "yesterday" are relative to today. If no day is said, null: never guess a day.
        - start and end: 24-hour HH:MM if the person gave times, else null.
        - hours: the number of hours worked. If start and end are given, it is end minus start. Null if neither hours nor times were said.
        - candidate: the id of the one line in the list that best matches the customer, project, task or line ID that was said, allowing for speech-to-text spelling mistakes. Prefer a line already on this week (ids starting with W) when it matches equally well. Null if nothing in the list fits.
        - kind: project, internal, absence, holiday or public_holiday, from what was said and the line picked. Sick, leave or time off is absence.
        - note: anything else the person said about the work, or an empty string.
        """
    }

    static func userPrompt(_ spoken: String, _ candidates: [Candidate]) -> String {
        var s = "Lines (id | customer | project | line):\n"
        for c in candidates {
            s += c.id + " | " + c.label + (c.onWeek ? "  (on this week)" : "") + "\n"
        }
        s += "\nSentence: \"" + spoken.replacingOccurrences(of: "\"", with: "'") + "\""
        return s
    }

    static var schema: [String: Any] {
        let nullableString: [String: Any] = ["type": ["string", "null"]]
        return [
            "type": "object",
            "properties": [
                "date": nullableString, "start": nullableString, "end": nullableString,
                "hours": ["type": ["number", "null"]],
                "candidate": nullableString,
                "kind": ["type": "string", "enum": ["project", "internal", "absence", "holiday", "public_holiday"]],
                "note": ["type": "string"],
            ] as [String: Any],
            "required": ["date", "start", "end", "hours", "candidate", "kind", "note"],
            "additionalProperties": false,
        ]
    }

    static func body(_ spoken: String, _ today: Date, _ candidates: [Candidate]) -> [String: Any] {
        [
            "model": model,
            "max_tokens": 8000,
            "system": systemPrompt(today),
            "messages": [["role": "user", "content": userPrompt(spoken, candidates)]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]] as [String: Any],
            // If Claude declines, the API retries on a fallback model.
            "fallbacks": "default",
        ]
    }

    /// Throws Failure with a plain message the app can show.
    static func ask(apiKey: String, spoken: String, today: Date, candidates: [Candidate]) async throws -> Result {
        var req = URLRequest(url: endpoint, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body(spoken, today, candidates))
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw Failure(message: "Couldn't reach Anthropic. Check the iPhone's internet connection.") }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: break
        case 401: throw Failure(message: "Anthropic didn't accept the API key. Check it in Settings.")
        case 403: throw Failure(message: "This API key isn't allowed to use \(model).")
        case 429: throw Failure(message: "Anthropic says the key is over its limit right now. Try again in a minute.")
        default: throw Failure(message: "Anthropic's API answered with an error (\(code)).")
        }
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure(message: "Anthropic's answer couldn't be read.")
        }
        switch o.str("stop_reason") {
        case "refusal": throw Failure(message: "Claude declined this sentence. The app will use its own reading instead.")
        case "max_tokens": throw Failure(message: "Claude's answer was cut off.")
        default: break
        }
        let text = ((o["content"] as? [[String: Any]]) ?? []).filter { $0.str("type") == "text" }.map { $0.str("text") }.joined()
        guard var r = parse(text) else { throw Failure(message: "Claude's answer couldn't be read.") }
        if let c = r.candidate, !candidates.contains(where: { $0.id == c }) { r.candidate = nil }
        return r
    }

    /// Reads Claude's JSON answer.
    static func parse(_ json: String) -> Result? {
        guard let o = jsonObject(json) else { return nil }
        func str(_ k: String) -> String? {
            guard let v = o[k] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return v
        }
        let h = (o["hours"] as? NSNumber)?.doubleValue
        return Result(date: str("date").flatMap { DateUtil.parseDay($0) },
                      start: str("start").flatMap(clock), end: str("end").flatMap(clock),
                      hours: h.flatMap { $0 > 0 && $0 <= 24 ? $0 : nil },
                      candidate: str("candidate"), kind: str("kind") ?? "project", note: o.str("note"))
    }

    static func clock(_ t: String) -> Double? {
        guard let m = Rx("^(\\d{1,2}):(\\d{2})$").first(in: t.trimmingCharacters(in: .whitespaces)),
              let h = Int(m.g(1)), let min = Int(m.g(2)), h <= 24, min <= 59 else { return nil }
        return Double(h) + Double(min) / 60
    }

    /// The week line a candidate stands for, in whatever week is shown now.
    static func lineFor(_ c: Candidate, _ s: PageState) -> Line? {
        func norm(_ t: String) -> String { Rx("\\s+").replace(t.lowercased(), with: " ").trimmingCharacters(in: .whitespaces) }
        let pairs = s.groups.flatMap { g in g.lines.map { (g, $0) } }
        if ["absence", "holiday", "public_holiday"].contains(c.kind) {
            let want = c.kind == "public_holiday" ? "public holiday" : c.kind
            return pairs.first { norm($0.1.task) == want || (norm($0.0.title) == want && $0.1.task.trimmingCharacters(in: .whitespaces).isEmpty) }?.1
        }
        if c.onWeek, let hit = pairs.first(where: { norm($0.0.title) == norm(c.project) && norm($0.1.task) == norm(c.line) }) {
            return hit.1
        }
        let code = Rx("^\\s*([0-9]+(?:\\.[0-9]+)+)").first(in: c.line)?.g(1)
        let hits = pairs.filter { p in
            if let code { return Rx("^\\s*" + NSRegularExpression.escapedPattern(for: code) + "\\b").test(p.1.task) }
            return norm(p.1.task) == norm(c.line)
        }
        if hits.isEmpty { return nil }
        let proj = norm(c.project), cust = norm(c.customer)
        if !proj.isEmpty, let h = hits.first(where: { norm($0.0.title).contains(proj) }) { return h.1 }
        if !cust.isEmpty, let h = hits.first(where: { norm($0.0.title).contains(cust) }) { return h.1 }
        return hits.count == 1 ? hits[0].1 : nil
    }
}
