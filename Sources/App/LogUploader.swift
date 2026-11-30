//
//  LogUploader.swift
//  ID3Maps
//
//  Sends the shared log to the owner's own Worker (/log), so it can be read there instead of
//  being exported and pasted by hand. Triggered after a drive and when the app is opened, at
//  most every 30 min (always after a drive). The last 3 days are sent, zlib-compressed.
//
//  The log holds no positions (only SoC, OBD, model and trip numbers). As a safeguard anything
//  that looks like a coordinate pair is masked before sending.
//

import Foundation

enum LogUploader {
    private static let lastKey = "logUploadAt"
    private static let endpoint = URL(string: "https://id3.78fvr47qyz.workers.dev/log")!

    /// `force`: after a drive (ignores the 30-min throttle).
    static func upload(force: Bool = false) async {
        let last = UserDefaults.standard.double(forKey: lastKey)
        if !force, Date().timeIntervalSince1970 - last < 30 * 60 { return }
        guard let token = SharedStore.string(.statusToken), !token.isEmpty else { return }
        let since = Date().addingTimeInterval(-3 * 24 * 3600)
        let df = ISO8601DateFormatter()
        var text = SharedLog.shared.entries().filter { $0.date >= since }.map { e in
            "\(df.string(from: e.date)) [\(e.source.rawValue)/\(e.category)] \(e.message)"
        }.joined(separator: "\n")
        text = mask(text)
        guard let raw = text.data(using: .utf8),
              let body = try? (raw as NSData).compressed(using: .zlib) as Data else { return }
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (_, response) = try await Net.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
            } else {
                SharedLog.shared.log("log upload: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)", category: "app")
            }
        } catch {
            SharedLog.shared.log("log upload failed: \(error)", category: "app")
        }
    }

    /// Masks coordinate-like pairs ("55.12345, 12.34567").
    static func mask(_ s: String) -> String {
        s.replacingOccurrences(of: #"-?\d{1,3}\.\d{4,}\s*[,;/ ]\s*-?\d{1,3}\.\d{4,}"#,
                               with: "[pos]", options: .regularExpression)
    }
}
