//
//  Net.swift
//  Shared by the app, the widget and the Intents extension.
//
//  One URLSession for all Worker calls that starts over after a timeout. On 28–29 Nov the app
//  process timed out on every /status request for hours (-1001 after 8 s) while the extension
//  and the widget, fresh processes, got answers in 200–700 ms at the same minute. A long-lived
//  process can keep reusing a pooled connection that has gone dead; replacing the session
//  drops the pool, so the next request opens a new connection.
//

import Foundation

enum Net {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current = make()

    private static func make() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }

    static var session: URLSession { lock.withLock { current } }

    /// After a timeout or a dropped connection: a fresh session (and connection) for the next call.
    static func recover(after error: Error) {
        guard let e = error as? URLError,
              [.timedOut, .networkConnectionLost, .cannotConnectToHost, .secureConnectionFailed].contains(e.code) else { return }
        let old: URLSession = lock.withLock {
            let o = current
            current = make()
            return o
        }
        old.finishTasksAndInvalidate()
    }

    static func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            recover(after: error)
            throw error
        }
    }
}
