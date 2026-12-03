// The one poll of Claude's service status (ClaudeStatus.swift has the model and its words). It runs in the agent, the background
// process that reads usage for every profile: one poll for the whole Mac, never one per profile. The agent ticks it with its
// own tick; it fetches when due, and the profiles' readers write what it holds into each record (StatusRecord.claudeStatus), which
// is how the app, the Dock tile and the widget get it. Nothing here is shown.
//
// - At most one fetch every 5 minutes, a short timeout, and a longer wait after each failure in a row (10, 20, then 30 minutes).
// - The request carries no cookies, no cl_audit name, no account and no user data: a plain GET with a generic User-Agent.
// - Not known until the first good fetch. A failed fetch keeps the last good state, which ages (ClaudeStatus.isStale).

import Foundation

final class ClaudeStatusPoller {
    /// The agent's poll. The checks build their own, with a fetch that touches no network.
    static let shared = ClaudeStatusPoller()

    /// Sends a request and hands back what came (any thread: the poller moves to the main queue itself).
    typealias Fetch = (URLRequest, @escaping (Data?, HTTPURLResponse?, Error?) -> Void) -> Void

    /// Between fetches while they work: not more often than this.
    static let interval: TimeInterval = 5 * 60
    /// The longest wait after failures.
    static let backoffCap: TimeInterval = 30 * 60
    /// A fetch that gives no answer in this long is a failure.
    static let timeout: TimeInterval = 10

    /// The last good state; nil until the first good fetch.
    private(set) var status: ClaudeStatus?
    /// Failures in a row since the last good fetch.
    private(set) var failures = 0
    /// Not before this.
    private(set) var nextAt = Date.distantPast
    private var inFlight = false
    private let fetch: Fetch

    init(fetch: @escaping Fetch = ClaudeStatusPoller.send) { self.fetch = fetch }

    /// Called often (the agent's tick): fetches when the interval has passed, once at a time.
    func tick(now: Date = Date()) {
        guard !inFlight, now >= nextAt else { return }
        inFlight = true
        // (the session's timeout ends a fetch that never answers, with an error, so `inFlight` can't stay set)
        nextAt = now.addingTimeInterval(Self.interval)
        // (the answer is dated by the tick's own time, so a check can drive the clock; a real fetch answers within its timeout)
        fetch(Self.request()) { [weak self] data, response, error in
            self?.finished(data: data, response: response, error: error, now: now)
        }
    }

    /// A fetch's answer. A good summary replaces the state; anything else keeps it and waits longer.
    func finished(data: Data?, response: HTTPURLResponse?, error: Error?, now: Date) {
        inFlight = false
        if error == nil, response?.statusCode == 200, let data, let parsed = ClaudeStatus.parse(data, now: now) {
            status = parsed; failures = 0
            nextAt = now.addingTimeInterval(Self.interval)
        } else {
            failures += 1
            nextAt = now.addingTimeInterval(min(Self.interval * pow(2, Double(failures)), Self.backoffCap))
        }
    }

    /// The fetch's request: a plain GET. No cookies, no cache, no credentials, no names in the headers.
    static func request() -> URLRequest {
        var r = URLRequest(url: ClaudeStatus.feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpShouldHandleCookies = false
        r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// The real fetch: its own session with no cookie store and no cache, answering on the main queue.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = timeout; c.timeoutIntervalForResource = timeout * 2
        c.httpAdditionalHeaders = [:]
        return URLSession(configuration: c)
    }()

    static func send(_ request: URLRequest, _ done: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        session.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async { done(data, response as? HTTPURLResponse, error) }
        }.resume()
    }
}
