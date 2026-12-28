// DirectTransport: how every request that carries a sign-in's token is sent. The system's shared session may keep a request with
// its headers, so the token too, in a URL cache on the disk (~/Library/Caches/<bundle id>/Cache.db). This one keeps nothing: an
// ephemeral session per request, with no cache and no cookies, a cap on the reply, and no redirect to another host or away from https.
// What earlier versions left in that cache is removed as cl_audit and its agent start. (`scripts/static-gates.sh net` keeps the shared
// session out of the app.)

import AgentUsageDirect
import Darwin
import Foundation
import os

enum DirectTransport {
    /// A reply bigger than this is given up (the endpoints' are a few KB).
    static let maxBytes = 1 * 1024 * 1024

    static let configuration: URLSessionConfiguration = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpAdditionalHeaders = [:]
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 30
        return c
    }()

    /// A request to one of Anthropic's sign-in endpoints ("usage", "profile"), with the sign-in's token: no cache, no cookies.
    static func oauthRequest(_ path: String, _ credential: DirectCredential) -> URLRequest {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/\(path)")!)
        credential.withAccessToken { req.setValue("Bearer \($0)", forHTTPHeaderField: "Authorization") }
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("usage-dock/0.1", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.httpShouldHandleCookies = false
        return req
    }

    /// Only https on the very host and port that were asked: the token never follows a redirect elsewhere.
    static func shouldFollowRedirect(from original: URL?, to next: URL?) -> Bool {
        guard next?.scheme?.lowercased() == "https", let origHost = original?.host?.lowercased(), !origHost.isEmpty else { return false }
        return next?.host?.lowercased() == origHost && (original?.port ?? 443) == (next?.port ?? 443)
    }

    /// One request's answer. The body is kept only while it is within the cap: a reply that says it is bigger is cancelled at its
    /// header, one that grows past it is cancelled there. (The session calls it on one serial queue.)
    final class Collector: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
        /// What has come so far.
        private struct Got: Sendable {
            var data = Data()
            var response: HTTPURLResponse?
            var refused: URLError?
        }
        private let maxBytes: Int
        private let done: @Sendable (Data?, URLResponse?, Error?) -> Void
        private let got = OSAllocatedUnfairLock(initialState: Got())

        @preconcurrency
        init(maxBytes: Int = DirectTransport.maxBytes, done: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) {
            self.maxBytes = maxBytes
            self.done = done
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let allowed = DirectTransport.shouldFollowRedirect(from: task.originalRequest?.url, to: request.url)
            completionHandler(allowed ? request : nil)
        }

        // (the session has no cache to put it in; said here too, should it ever get one)
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                        completionHandler: @escaping (CachedURLResponse?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let head = response as? HTTPURLResponse, tooBig = response.expectedContentLength > Int64(maxBytes)
            let old = got.withLock { g -> HTTPURLResponse? in
                let was = g.response; g.response = head
                if tooBig { g.refused = URLError(.dataLengthExceedsMaximum) }
                return was
            }
            withExtendedLifetime(old) {}              // (let go of once the lock is free)
            completionHandler(tooBig ? .cancel : .allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            let cap = maxBytes
            let dropped = got.withLock { g -> Data? in
                guard g.refused == nil else { return nil }      // (a chunk already on its way when the task was cancelled)
                g.data.append(chunk)
                guard g.data.count > cap else { return nil }
                let was = g.data; g.data = Data(); g.refused = URLError(.dataLengthExceedsMaximum)
                return was
            }
            withExtendedLifetime(dropped) {}          // (let go of once the lock is free)
            if dropped != nil { dataTask.cancel() }
        }

        // The answer goes out right here, on the session's queue: a sign-in's word waits for it on a semaphore, and the reader moves to
        // the main queue itself.
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let g = got.withLock { $0 }
            let effectiveError: Error? = g.refused ?? error
            session.finishTasksAndInvalidate()
            done(effectiveError == nil ? g.data : nil, g.response, effectiveError)
        }
    }

    /// Sends it in a session of its own (for its delegate; let go of when the request ends). `done` runs on any thread.
    @preconcurrency
    static func send(_ request: URLRequest, maxBytes: Int = DirectTransport.maxBytes,
                     configuration: URLSessionConfiguration = DirectTransport.configuration,
                     done: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) {
        let session = URLSession(configuration: configuration, delegate: Collector(maxBytes: maxBytes, done: done), delegateQueue: nil)
        session.dataTask(with: request).resume()
    }

    // MARK: the system's own cache

    /// The process's shared URL cache keeps nothing, in memory or on the disk, whoever would use it.
    static func disableSharedURLCache() {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)
    }

    /// The database earlier versions' requests were kept in, with its side files.
    static let legacyCacheFiles = ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"]

    /// Removes that database from cl_audit's and its agent's own cache folders: those files only, and nothing through a link (neither a
    /// folder that is a link nor a file that is one).
    static func purgeLegacyURLCaches(in cachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                                     bundleIDs: [String] = [ManagerOpen.appID, ManagerOpen.agentID]) {
        guard let cachesDirectory else { return }
        func isKind(_ kind: mode_t, _ path: String) -> Bool {
            var st = stat()
            return lstat(path, &st) == 0 && st.st_mode & S_IFMT == kind
        }
        for id in bundleIDs {
            let folder = cachesDirectory.appendingPathComponent(id).path
            guard isKind(S_IFDIR, folder) else { continue }
            for file in legacyCacheFiles {
                let path = folder + "/" + file
                guard isKind(S_IFREG, path) else { continue }
                // (ENOENT: the other of the two, starting at the same time, was first)
                if Darwin.unlink(path) != 0 {
                    let err = errno
                    if err != ENOENT {
                        agentLog.error("the old URL cache's \(file, privacy: .public) couldn't be removed (errno \(err))")
                    }
                }
            }
        }
    }
}
