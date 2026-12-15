import Foundation
import UIKit
import WebKit

/// PSOhub's own web page, kept loaded behind the app. pso.js reads and fills it.
@MainActor
final class PsoBridge: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let baseURL = URL(string: "https://www.psohubapp.com/")!
    /// PSOhub's desktop layout is what pso.js reads, so the page is told it's on a desktop browser.
    static let desktopAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    let web: WKWebView
    private let script: String
    private var waitToken = 0

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 860), configuration: cfg)
        web.customUserAgent = PsoBridge.desktopAgent
        let url = Bundle.main.url(forResource: "pso", withExtension: "js")
        script = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    func load() { web.load(URLRequest(url: PsoBridge.baseURL)) }
    func stopLoading() { web.stopLoading() }

    // MARK: - Calling pso.js

    /// Runs JavaScript and hands back its answer as text (an object comes back as JSON).
    private func eval(_ js: String) async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            web.evaluateJavaScript(js) { value, _ in
                cont.resume(returning: PsoBridge.text(of: value))
            }
        }
    }

    nonisolated static func text(of value: Any?) -> String? {
        switch value {
        case nil: return nil
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let o?:
            if JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) {
                return String(data: d, encoding: .utf8)
            }
            return "\(o)"
        }
    }

    /// Calls window.__pso.<call>, putting pso.js on the page first when the page doesn't have it yet.
    func call(_ call: String) async -> String? {
        let js = "(function(){try{if(!(window.__pso&&window.__pso.v===7))return '__nopso__';return window.__pso.\(call);}catch(e){return 'error:'+e.message;}})()"
        var r = await eval(js)
        if r == "__nopso__" {
            _ = await eval("(function(){try{\(script)\n;return 'ok';}catch(e){return 'error:'+e.message;}})()")
            r = await eval(js)
            if r == "__nopso__" { return "error:the helper couldn't load on PSOhub's page" }
        }
        return r
    }

    func state() async -> PageState? {
        guard let s = await call("state()"), s.hasPrefix("{") else { return nil }
        return PageState.parse(s)
    }

    /// Checks the page every half second until `until` holds or the time runs out. A new wait ends an older one.
    func waitFor(_ timeout: TimeInterval, until: (PageState) -> Bool,
                 tick: ((PageState?, TimeInterval) async -> Void)? = nil) async -> (PageState?, Bool) {
        waitToken += 1
        let token = waitToken
        let start = Date()
        while true {
            if token != waitToken { return (nil, false) }
            let s = await state()
            if token != waitToken { return (nil, false) }
            if let s, until(s) { return (s, true) }
            let elapsed = Date().timeIntervalSince(start)
            if elapsed > timeout { return (s, false) }
            await tick?(s, elapsed)
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    func cancelWaits() { waitToken += 1 }

    func login(_ email: String, _ password: String) async -> String? { await call("login(\(jsQuote(email)),\(jsQuote(password)))") }
    func openTimesheets() async -> String? { await call("openTimesheets()") }
    func week(_ dir: Int) async -> String? { await call("week(\(dir))") }
    func press(_ name: String) async -> String? { await call("press(\(jsQuote(name)))") }
    func setCell(_ row: Int, _ day: Int, _ value: String) async -> String? { await call("setCell(\(row),\(day),\(jsQuote(value)))") }
    /// Asks a running list pull to stop after the project it is on.
    func stopJob() { Task { _ = await call("stopJob()") } }

    struct JobError: Error { let message: String }

    /// Starts a job in pso.js and checks it every 0.4 s. `progress` gets the page's step text.
    func runJob(_ name: String, _ args: [String: Any], timeout: TimeInterval,
                progress: @escaping (String) -> Void) async -> Result<[String: Any], JobError> {
        cancelWaits()
        let r = await call("job(\(jsQuote(name)),\(jsQuote(jsonString(args))))")
        guard let r, r.hasPrefix("started") else {
            return .failure(JobError(message: r == "busy" ? "PSOhub is still busy with the last step. Try again in a moment."
                                                          : "The app couldn't start that on PSOhub's page (\(r ?? "no answer"))."))
        }
        let start = Date()
        while true {
            guard let o = jsonObject(await call("jobStatus()")) else {
                return .failure(JobError(message: "PSOhub's page stopped answering."))
            }
            if o.bool("done") {
                let err = o.str("error")
                if !err.isEmpty { return .failure(JobError(message: err)) }
                return .success((o["result"] as? [String: Any]) ?? [:])
            }
            if Date().timeIntervalSince(start) > timeout {
                _ = await call("job('cancel','{}')")
                return .failure(JobError(message: "PSOhub took too long (\(o.str("step")))."))
            }
            progress(o.str("step"))
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    /// Forgets PSOhub's sign-in on this phone.
    func clearSession() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: types, modifiedSince: .distantPast) { c.resume() }
        }
    }

    // Keep PSOhub's page on PSOhub: links to other sites open in Safari instead.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let host = url.host?.lowercased() else { decisionHandler(.allow); return }
        let ours = host.hasSuffix("psohubapp.com") || host.hasSuffix("microsoftonline.com") || host.hasSuffix("microsoft.com")
            || host.hasSuffix("live.com") || host.hasSuffix("google.com")
        if ours || action.targetFrame?.isMainFrame == false || !(url.scheme == "http" || url.scheme == "https") {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
        }
    }

    // A link that asks for a new window opens in the same page, as on a phone browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
}
