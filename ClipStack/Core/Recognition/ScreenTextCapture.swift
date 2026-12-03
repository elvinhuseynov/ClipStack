import AppKit
import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// Screen Recording permission, needed to read pixels of other apps' windows (screen text capture).
///
/// Asked for only when the user turns screen text capture on or uses it; nothing else in ClipStack needs it.
enum ScreenCapturePermission {
    /// May stay `false` after the user allows access until ClipStack is relaunched (macOS behaviour).
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt the first time and adds ClipStack to the list in System Settings.
    /// Later calls return immediately without a prompt.
    @discardableResult
    static func request() -> Bool { CGRequestScreenCaptureAccess() }

    static func openSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// An area of one display chosen by the user.
struct ScreenRegion: Sendable, Equatable {
    /// The selection in global AppKit coordinates (points; origin at the bottom left of the main display).
    let rect: CGRect
    /// The frame of the display the selection was made on, in the same coordinates.
    let screenFrame: CGRect
    let displayID: CGDirectDisplayID
    /// Backing scale factor of the display (2 on Retina displays).
    let scale: CGFloat

    /// The selection within its display, in points with a top-left origin: ScreenCaptureKit's `sourceRect`.
    var sourceRect: CGRect {
        let clipped = rect.intersection(screenFrame)
        guard !clipped.isNull else { return .zero }
        return CGRect(
            x: clipped.minX - screenFrame.minX, y: screenFrame.maxY - clipped.maxY,
            width: clipped.width, height: clipped.height
        ).integral
    }

    /// Output size in pixels, so text is captured at the display's full resolution.
    var pixelWidth: Int { max(Int((sourceRect.width * scale).rounded()), 1) }
    var pixelHeight: Int { max(Int((sourceRect.height * scale).rounded()), 1) }

    /// Big enough to contain text; smaller drags (a click) cancel.
    var isUsable: Bool { sourceRect.width >= 4 && sourceRect.height >= 4 }
}

/// Captures one screen region with ScreenCaptureKit, leaving out ClipStack's own windows
/// (the selection overlay, the panel and toasts).
enum ScreenRegionCapturer {
    enum CaptureError: Error, Equatable {
        /// Screen Recording permission is missing or was revoked.
        case permissionDenied
        /// The display was disconnected while selecting.
        case displayNotFound
    }

    static func capture(_ region: ScreenRegion) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Log.capture.error("Screen content unavailable: \(String(describing: error), privacy: .public)")
            throw CaptureError.permissionDenied
        }
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let ownApplications = content.applications.filter { $0.processID == ownProcess }
        let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = region.sourceRect
        configuration.width = region.pixelWidth
        configuration.height = region.pixelHeight
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
