import Foundation
import UIKit
import CoreImage.CIFilterBuiltins

/// One-tap group invites. A group's `invite_code` rides in a link:
///   https://ontrack-focus.com/join/ABCD1234  (opens the app if installed, else a web page with the App Store)
///   ontrack://join/ABCD1234                   (the web page's "Open in OnTrack" button)
/// The same parser reads a pasted message, a scanned QR or a bare code.
enum GroupInviteLink {
    static let host = "ontrack-focus.com"
    static let appStoreURL = URL(string: "https://apps.apple.com/app/id6760957657")!

    static func url(for code: String) -> URL {
        URL(string: "https://\(host)/join/\(code.uppercased())")!
    }

    static func shareText(groupName: String, code: String) -> String {
        "Join my group \"\(groupName)\" on OnTrack Focus. Tap to join: \(url(for: code).absoluteString)"
    }

    /// The invite code in a link the app was opened with, or nil if the link is not a group invite.
    static func code(from url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.scheme?.lowercased() {
        case "https", "http":
            guard let host = url.host?.lowercased(), host == Self.host || host == "www.\(Self.host)",
                  parts.count >= 2, parts[0].lowercased() == "join" else { return nil }
            return normalised(parts[1])
        case "ontrack":
            // ontrack://join/CODE puts "join" in the host.
            guard url.host?.lowercased() == "join", let first = parts.first else { return nil }
            return normalised(first)
        default:
            return nil
        }
    }

    /// The invite code in any text: a shared message with the link in it, a scanned QR, or a code typed alone.
    static func code(fromText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
                if let url = match.url, let code = code(from: url) { return code }
            }
        }
        if let url = URL(string: trimmed), url.scheme != nil, let code = code(from: url) { return code }
        // A bare code: the whole text, give or take a leading # or spaces.
        let bare = trimmed.replacingOccurrences(of: "#", with: "").replacingOccurrences(of: " ", with: "")
        return normalised(bare)
    }

    /// Invite codes are 8 upper-case letters or digits. Anything else is not a code.
    static func normalised(_ raw: String) -> String? {
        let code = raw.uppercased()
        guard code.count == 8, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return code
    }

    /// A crisp QR of the invite link, for a friend standing next to you to scan with their camera.
    static func qrImage(for code: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url(for: code).absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
