import AmbientCore
import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Takes a picture of one app's front window for the phone, small enough to send: a JPEG of at most
/// `PhoneResult.maxImageBytes`. Needs Screen Recording; nothing else on the screen is captured.
enum WindowShot {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for Screen Recording; the first time it shows the prompt, later it opens System Settings.
    static func askForAccess() {
        if !CGRequestScreenCaptureAccess() {
            let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
        }
    }

    /// The front window of the app with process `pid`: the first normal window macOS lists for it, front to back.
    static func frontWindow(of pid: pid_t) -> CGWindowID? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) >= 200, (bounds["Height"] ?? 0) >= 150,
                  let id = window[kCGWindowNumber as String] as? CGWindowID else { continue }
            return id
        }
        return nil
    }

    /// Captures `window` and returns a JPEG, or why it couldn't.
    static func capture(_ window: CGWindowID) async -> Result<Data, ShotError> {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let target = content.windows.first(where: { $0.windowID == window }) else {
                return .failure(ShotError("The chat's window went away."))
            }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            let size = CGSize(width: target.frame.width * scale, height: target.frame.height * scale)
            // A phone screen is narrow: past this many pixels on the long side the picture only gets heavier.
            let fit = min(1, 1600 / max(size.width, size.height))
            config.width = Int(size.width * fit)
            config.height = Int(size.height * fit)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let jpeg = jpeg(image, under: PhoneResult.maxImageBytes) else {
                return .failure(ShotError("The screenshot came out too big to send."))
            }
            return .success(jpeg)
        } catch {
            return .failure(ShotError("macOS didn't take the screenshot: \(error.localizedDescription)"))
        }
    }

    /// The image as a JPEG under `limit` bytes: lower quality first, then smaller.
    static func jpeg(_ image: CGImage, under limit: Int) -> Data? {
        var current = image
        for _ in 0..<4 {
            let rep = NSBitmapImageRep(cgImage: current)
            for quality in [0.7, 0.55, 0.4] {
                if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]),
                   data.count <= limit { return data }
            }
            guard let smaller = scaled(current, by: 0.75) else { return nil }
            current = smaller
        }
        return nil
    }

    private static func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        let width = Int(CGFloat(image.width) * factor), height = Int(CGFloat(image.height) * factor)
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    struct ShotError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }
}
