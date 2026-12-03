import XCTest
@testable import SnapBatchCore

final class BatchTests: XCTestCase {
    let start = ContinuousClock().now
    let png = Data([1, 2, 3])
    func time(_ seconds: Int) -> ContinuousClock.Instant { start.advanced(by: .seconds(seconds)) }
    func testFirstShotSetsFixedDeadline() {
        var batch = ScreenshotBatch()
        for t in [0, 5, 12, 25] {
            XCTAssertEqual(batch.append(png, capturedAt: time(t), now: time(t), timeout: 30), .added)
            XCTAssertEqual(batch.deadline, time(30))
        }
        XCTAssertEqual(batch.count, 4)
        XCTAssertEqual(batch.secondsRemaining(at: time(25)), 5)
        XCTAssertFalse(batch.expire(at: time(29)))
        XCTAssertTrue(batch.expire(at: time(30)))
        XCTAssertEqual(batch.count, 0)
        XCTAssertEqual(batch.bytes, 0)
        XCTAssertNil(batch.deadline)
    }
    func testNextCaptureStartsNewBatch() {
        var batch = ScreenshotBatch()
        batch.append(png, capturedAt: start, now: start, timeout: 30)
        batch.append(Data([9]), capturedAt: time(35), now: time(35), timeout: 30)
        XCTAssertEqual(batch.deadline, time(65))
        XCTAssertEqual(batch.count, 1)
        XCTAssertEqual(batch.image(at: 0), Data([9]))
    }
    func testLateEncodingDoesNotReviveExpiredBatch() {
        var batch = ScreenshotBatch()
        batch.append(png, capturedAt: start, now: start, timeout: 30)
        XCTAssertEqual(batch.append(png, capturedAt: time(29), now: time(30), timeout: 30), .expired)
        XCTAssertEqual(batch.count, 0)
    }
    func testTimeoutEditUsesOriginalStartAndCannotRevive() {
        var batch = ScreenshotBatch()
        batch.append(png, capturedAt: start, now: start, timeout: 30)
        XCTAssertFalse(batch.changeTimeout(60, now: time(12)))
        XCTAssertEqual(batch.deadline, time(60))
        XCTAssertTrue(batch.changeTimeout(10, now: time(12)))
        XCTAssertNil(batch.deadline)
        batch.append(png, capturedAt: time(15), now: time(15), timeout: 10)
        XCTAssertTrue(batch.changeTimeout(60, now: time(26)))
        XCTAssertEqual(batch.count, 0)
    }
    func testCapacityDoesNotMoveDeadline() {
        var batch = ScreenshotBatch(maxBytes: 5, maxCount: 2)
        batch.append(png, capturedAt: start, now: start, timeout: 30)
        XCTAssertEqual(batch.append(png, capturedAt: time(1), now: time(1), timeout: 30), .capacityExceeded)
        XCTAssertEqual(batch.deadline, time(30))
        XCTAssertEqual(batch.bytes, 3)
        batch.clear()
        XCTAssertNil(batch.firstCapture)
    }
    func testFirstImageAlreadyExpired() {
        var batch = ScreenshotBatch()
        XCTAssertEqual(batch.append(png, capturedAt: start, now: time(30), timeout: 30), .expired)
        XCTAssertEqual(batch.count, 0)
    }
}
