// The one poll of Claude's service status (ClaudeStatus.swift has the model and its words). It runs in the agent, the background
// process that reads usage for every profile: one poll for the whole Mac, never one per profile. The agent ticks it with its
// own tick; it fetches when due, and the profiles' readers write what it holds into each record (StatusRecord.claudeStatus), which
// is how the app, the Dock tile and the widget get it. Nothing here is shown.
//
// - At most one fetch every 5 minutes, a short timeout, and a longer wait after each failure in a row (a
//   minute after the first, then 10, 20 and 30 minutes).
// - The request carries no cookies, no cl_audit name, no account and no user data: a plain GET with a generic User-Agent.
// - Not known until the first good fetch. A failed fetch keeps the last good state, which ages (ClaudeStatus.isStale).

import Foundation
import os

@preconcurrency @MainActor
final class ClaudeStatusPoller {
    /// The agent's poll. The checks build their own, with a fetch that touches no network.
    static let shared = ClaudeStatusPoller()

    /// Sends a request and hands back what came, on the main thread.
    typealias Fetch = (URLRequest, @escaping Answer) -> Void
    typealias Answer = @MainActor @Sendable (Data?, HTTPURLResponse?, Error?) -> Void

    /// Between fetches while they work: not more often than this.
    nonisolated static let interval: TimeInterval = 5 * 60
    /// The longest wait after failures.
    nonisolated static let backoffCap: TimeInterval = 30 * 60
    /// A fetch that gives no answer in this long is a failure.
    nonisolated static let timeout: TimeInterval = 10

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
        lastAt = now
        // (the session's timeout ends a fetch that never answers, with an error, so `inFlight` can't stay set)
        nextAt = now.addingTimeInterval(Self.interval)
        // (the answer is dated by the tick's own time, so a check can drive the clock; a real fetch answers within its timeout)
        fetch(Self.request()) { [weak self] data, response, error in
            self?.finished(data: data, response: response, error: error, now: now)
        }
    }

    /// Called with each tick: the profiles whose usage read is failing on the service's side (OldNumbers.serviceSide). When one
    /// is newly failing (the set grows; it is armed again when the reads recover), the poll looks at once instead of waiting out its
    /// interval, if the last fetch is over a minute old and no fetch waits out a backoff: the person's first question is whether it
    /// is Claude. One profile that keeps failing asks once, not at every tick.
    func reads(failing: Set<String>, now: Date = Date()) {
        guard !failing.isEmpty else { probedFor = []; return }
        guard !failing.isSubset(of: probedFor) else { probedFor.formIntersection(failing); return }
        probedFor.formUnion(failing)
        if failures == 0, now.timeIntervalSince(lastAt) > 60 { nextAt = min(nextAt, now) }
    }
    private var probedFor: Set<String> = []
    /// When the last fetch was made.
    private var lastAt = Date.distantPast

    /// Forgets what was fetched (the setting turned off): nothing shows, and the next fetch is the first again.
    func forget() { status = nil; failures = 0; nextAt = .distantPast; probedFor = []; published = nil }

    /// A fetch's answer. A good summary replaces the state; anything else keeps it and waits longer.
    func finished(data: Data?, response: HTTPURLResponse?, error: Error?, now: Date) {
        inFlight = false
        if error == nil, response?.statusCode == 200, let data, let parsed = ClaudeStatus.parse(data, now: now) {
            status = parsed.following(status, now: now); failures = 0
            nextAt = now.addingTimeInterval(Self.interval)
        } else {
            failures += 1
            nextAt = now.addingTimeInterval(Self.backoff(failures))
        }
    }

    /// The wait after `failures` in a row: a minute after the first (the Mac may only be waking, with no network yet), then 10 and
    /// 20 minutes, then the cap.
    nonisolated static func backoff(_ failures: Int) -> TimeInterval {
        switch failures {
        case ..<1: return interval
        case 1: return 60
        case 2: return 600
        case 3: return 1200
        default: return backoffCap
        }
    }

    /// The state as the records carry it: the same value (its fetch time included) while its content hasn't changed, renewed at
    /// most every 15 minutes (inside the 30 of staleness), so a profile's record is rewritten, and the apps told, when Claude's
    /// status changes, not at every fetch.
    func forRecords() -> ClaudeStatus? {
        guard let s = status else { published = nil; return nil }
        if let p = published, p.sameContent(as: s), s.fetchedAt.timeIntervalSince(p.fetchedAt) < Self.renewRecordsAfter { return p }
        published = s
        return s
    }
    private var published: ClaudeStatus?
    static let renewRecordsAfter: TimeInterval = 15 * 60

    /// The fetch's request: a plain GET. No cookies, no cache, no credentials, no names in the headers.
    static func request() -> URLRequest {
        var r = URLRequest(url: ClaudeStatus.feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpShouldHandleCookies = false
        r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// The real fetch's session settings: no cookie store, no cache.
    private nonisolated static let configuration: URLSessionConfiguration = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = timeout; c.timeoutIntervalForResource = timeout * 2
        c.httpAdditionalHeaders = [:]
        return c
    }()

    /// Keeps the body only while it is within the cap: a reply that says it is bigger is cancelled at its header, one that grows
    /// past it as it comes is cancelled there, never buffered whole.
    private final class Collector: NSObject, URLSessionDataDelegate {
        private struct Got: Sendable {
            var data = Data()
            var response: HTTPURLResponse?
            var tooBig = false
        }
        private let got = OSAllocatedUnfairLock(initialState: Got())
        private let done: Answer
        init(_ done: @escaping Answer) { self.done = done }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let head = response as? HTTPURLResponse, tooBig = response.expectedContentLength > Int64(ClaudeStatus.maxBytes)
            let old = got.withLock { g -> HTTPURLResponse? in
                let was = g.response; g.response = head
                if tooBig { g.tooBig = true }
                return was
            }
            withExtendedLifetime(old) {}            // (let go of once the lock is free)
            completionHandler(tooBig ? .cancel : .allow)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            let dropped = got.withLock { g -> Data? in
                g.data.append(chunk)
                guard g.data.count > ClaudeStatus.maxBytes else { return nil }
                let was = g.data; g.data = Data(); g.tooBig = true
                return was
            }
            withExtendedLifetime(dropped) {}        // (let go of once the lock is free)
            if dropped != nil { dataTask.cancel() }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let g = got.withLock { $0 }, d = g.data, r = g.response
            let e: Error? = g.tooBig ? URLError(.dataLengthExceedsMaximum) : error
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async { [done] in done(e == nil ? d : nil, r, e) }
        }
    }

    nonisolated static func send(_ request: URLRequest, _ done: @escaping Answer) {
        // (a session of its own per fetch, for its delegate; it is let go when the fetch ends)
        URLSession(configuration: configuration, delegate: Collector(done), delegateQueue: nil).dataTask(with: request).resume()
    }
}
