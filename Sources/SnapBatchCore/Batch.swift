import Foundation

/// A batch has exactly one deadline, measured using a monotonic clock that includes sleep.
/// Later additions never extend that deadline. No image persistence is performed.
public struct ScreenshotBatch {
    public enum AddResult: Equatable { case added, capacityExceeded, expired }
    public private(set) var firstCapture: ContinuousClock.Instant?
    public private(set) var deadline: ContinuousClock.Instant?
    private var images: [Data] = []
    public private(set) var bytes = 0
    public let maxBytes: Int
    public let maxCount: Int

    public init(maxBytes: Int = 128 * 1024 * 1024, maxCount: Int = 100) {
        self.maxBytes = max(1, maxBytes)
        self.maxCount = max(1, maxCount)
    }

    public var count: Int { images.count }
    public func image(at index: Int) -> Data? {
        images.indices.contains(index) ? images[index] : nil
    }

    public func secondsRemaining(at now: ContinuousClock.Instant) -> Int {
        guard let deadline, now < deadline else { return 0 }
        let parts = now.duration(to: deadline).components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    @discardableResult public mutating func expire(at now: ContinuousClock.Instant) -> Bool {
        guard let deadline, now >= deadline else { return false }
        clear()
        return true
    }

    @discardableResult public mutating func append(_ image: Data, capturedAt: ContinuousClock.Instant,
                                                    now: ContinuousClock.Instant, timeout: Int) -> AddResult {
        // A screenshot captured before an existing deadline belongs to that batch,
        // even if encoding finishes after the deadline. Never revive expired data.
        if let deadline, now >= deadline, capturedAt < deadline {
            clear()
            return .expired
        }
        expire(at: now)
        guard images.count < maxCount, image.count <= maxBytes - bytes else { return .capacityExceeded }
        let end = deadline ?? capturedAt.advanced(by: .seconds(max(1, timeout)))
        guard now < end else { return .expired }
        if deadline == nil { firstCapture = capturedAt; deadline = end }
        images.append(image)
        bytes += image.count
        return .added
    }

    /// A timeout setting change affects the current batch from its original start.
    @discardableResult public mutating func changeTimeout(_ seconds: Int, now: ContinuousClock.Instant) -> Bool {
        if expire(at: now) { return true }
        guard let firstCapture else { return false }
        deadline = firstCapture.advanced(by: .seconds(max(1, seconds)))
        return expire(at: now)
    }

    public mutating func clear() {
        images.removeAll(keepingCapacity: false)
        bytes = 0
        firstCapture = nil
        deadline = nil
    }
}
