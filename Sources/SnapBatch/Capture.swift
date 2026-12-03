import AppKit
import ScreenCaptureKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct CaptureRegion {
    let displayID: CGDirectDisplayID
    let rect: CGRect // local points, top-left origin
    let screenSize: CGSize
    let backingScale: CGFloat
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class SelectionView: NSView {
    var completion: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var end: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: CGRect? {
        guard let start, let end else { return nil }
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(start.x - end.x), height: abs(start.y - end.y))
    }
    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }
    override func mouseDown(with event: NSEvent) { start = point(event); end = start; needsDisplay = true }
    override func mouseDragged(with event: NSEvent) { end = point(event); needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        end = point(event)
        if let rect = selection, rect.width >= 3, rect.height >= 3 { completion?(rect) }
        else { start = nil; end = nil; needsDisplay = true }
    }
    override func rightMouseDown(with event: NSEvent) { completion?(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { completion?(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let shade = NSBezierPath(rect: bounds)
        if let selection { shade.append(NSBezierPath(rect: selection)); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.30).setFill(); shade.fill()
        if let selection {
            NSColor.white.setStroke()
            let outline = NSBezierPath(rect: selection); outline.lineWidth = 1.5; outline.stroke()
        } else {
            let message = "Drag to capture an area · Esc to cancel"
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white]
            let size = (message as NSString).size(withAttributes: attrs)
            let box = CGRect(x: bounds.midX - size.width / 2 - 12, y: 36, width: size.width + 24, height: size.height + 16)
            NSColor.black.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
            (message as NSString).draw(at: CGPoint(x: box.minX + 12, y: box.minY + 8), withAttributes: attrs)
        }
    }
}

@MainActor final class RegionSelector {
    private var panel: SelectionPanel?
    private var completion: ((CaptureRegion?) -> Void)?
    func begin(screen: NSScreen, completion: @escaping (CaptureRegion?) -> Void) {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { completion(nil); return }
        self.completion = completion
        let frame = screen.frame
        let view = SelectionView(frame: CGRect(origin: .zero, size: frame.size))
        let panel = SelectionPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(frame, display: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.contentView = view
        self.panel = panel
        let scale = screen.backingScaleFactor
        view.completion = { [weak self] rect in
            let region = rect.map { CaptureRegion(displayID: id.uint32Value, rect: $0, screenSize: frame.size, backingScale: scale) }
            self?.finish(region)
        }
        panel.orderFrontRegardless(); panel.makeKey(); panel.makeFirstResponder(view)
    }
    func cancel() { finish(nil) }
    private func finish(_ region: CaptureRegion?) {
        let callback = completion; completion = nil
        panel?.orderOut(nil); panel = nil
        callback?(region)
    }
}

enum CaptureError: LocalizedError {
    case displayUnavailable, encodingFailed, invalidRegion
    var errorDescription: String? {
        switch self {
        case .displayUnavailable: return "The selected display is no longer available."
        case .encodingFailed: return "Could not encode the screenshot."
        case .invalidRegion: return "The screenshot area is no longer valid."
        }
    }
}

@MainActor enum CaptureEngine {
    static func screenshot(region: CaptureRegion) async throws -> (Data, ContinuousClock.Instant) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else { throw CaptureError.displayUnavailable }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        // Capture a single frame, then crop in pixel coordinates. This avoids mixed-DPI sourceRect ambiguity.
        let config = SCStreamConfiguration()
        config.width = max(1, Int((region.screenSize.width * region.backingScale).rounded()))
        config.height = max(1, Int((region.screenSize.height * region.backingScale).rounded()))
        config.showsCursor = false
        let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let capturedAt = ContinuousClock().now
        try Task.checkCancellation()
        let sx = CGFloat(frame.width) / region.screenSize.width
        let sy = CGFloat(frame.height) / region.screenSize.height
        let pixelRect = CGRect(x: region.rect.minX * sx, y: region.rect.minY * sy,
                               width: region.rect.width * sx, height: region.rect.height * sy).integral
            .intersection(CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        guard !pixelRect.isEmpty, let crop = frame.cropping(to: pixelRect) else { throw CaptureError.invalidRegion }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw CaptureError.encodingFailed }
        CGImageDestinationAddImage(dest, crop, nil)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.encodingFailed }
        try Task.checkCancellation()
        return (data as Data, capturedAt)
    }
}
