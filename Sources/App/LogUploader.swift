//
//  LogUploader.swift
//  ID3Maps
//
//  Sends the shared log to the owner's own Worker (/log), so it can be read there instead of
//  being exported and pasted by hand. Triggered after a drive and when the app is opened, at
//  most every 30 min (always after a drive). The last 3 days are sent, compressed and encrypted.
//
//  The log contains GPS positions (once a minute while driving), so it is encrypted on the phone
//  (AES-GCM, key derived from the status token with HKDF) and the Worker stores only ciphertext.
//  Format: "ID3L1" + AES.GCM combined (12-byte nonce | ciphertext | 16-byte tag) of the
//  raw-DEFLATE-compressed UTF-8 text.
//

import CryptoKit
import Foundation
import UIKit

enum LogUploader {
    private static let lastKey = "logUploadAt"
    private static let endpoint = URL(string: "https://id3.78fvr47qyz.workers.dev/log")!

    /// When the Worker last confirmed an upload.
    static var lastSent: Date? {
        let t = UserDefaults.standard.double(forKey: lastKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// At the end of a drive: sent at once, with time asked from iOS to finish. Waiting 3 min
    /// first failed after most drives (4-8 Dec, timeout): iOS had suspended the app by then.
    @MainActor
    static func uploadAfterDrive() async {
        let box = BackgroundTaskBox()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "log upload") { MainActor.assumeIsolated { box.end() } }
        await upload(force: true)
        box.end()
    }

    /// `force`: after a drive (ignores the 30-min throttle).
    static func upload(force: Bool = false) async {
        let last = UserDefaults.standard.double(forKey: lastKey)
        if !force, Date().timeIntervalSince1970 - last < 30 * 60 { return }
        guard let token = SharedStore.string(.statusToken), !token.isEmpty else { return }
        let since = Date().addingTimeInterval(-3 * 24 * 3600)
        let df = ISO8601DateFormatter()
        let text = SharedLog.shared.entries().filter { $0.date >= since }.map { e in
            "\(df.string(from: e.date)) [\(e.source.rawValue)/\(e.category)] \(e.message)"
        }.joined(separator: "\n")
        guard let raw = text.data(using: .utf8),
              let packed = try? (raw as NSData).compressed(using: .zlib) as Data,
              let sealed = try? AES.GCM.seal(packed, using: key(token)).combined else { return }
        let body = Data("ID3L1".utf8) + sealed
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (_, response) = try await Net.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
                SharedLog.shared.log("log uploaded: \(text.split(separator: "\n").count) lines, \(body.count / 1024) kB encrypted", category: "app")
            } else {
                SharedLog.shared.log("log upload: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)", category: "app")
            }
        } catch {
            SharedLog.shared.log("log upload failed: \(error)", category: "app")
        }
    }

    private static func key(_ token: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(token.utf8)),
                               salt: Data("id3maps-log-v1".utf8), info: Data("log".utf8), outputByteCount: 32)
    }
}

/// Holds a background task id so the expiration handler and the normal path end it once.
@MainActor
private final class BackgroundTaskBox {
    var id = UIBackgroundTaskIdentifier.invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
