import Foundation
import XCTest
@testable import SnapBatchCore

final class ShortcutTests: XCTestCase {
    func testDisplayAndPersistence() throws {
        let value = ShortcutBinding(keyCode: 21, modifiers: ShortcutBinding.control | ShortcutBinding.shift, keyName: "4")
        XCTAssertEqual(value.display, "⌃⇧4")
        XCTAssertTrue(value.isAllowed)
        XCTAssertEqual(try JSONDecoder().decode(ShortcutBinding.self, from: JSONEncoder().encode(value)), value)
    }
    func testNormalPasteAndOrdinaryTypingAreReserved() {
        XCTAssertFalse(ShortcutBinding(keyCode: 9, modifiers: ShortcutBinding.command, keyName: "V").isAllowed)
        XCTAssertFalse(ShortcutBinding(keyCode: 0, modifiers: 0, keyName: "A").isAllowed)
        XCTAssertFalse(ShortcutBinding(keyCode: 0, modifiers: ShortcutBinding.shift, keyName: "A").isAllowed)
        XCTAssertTrue(ShortcutBinding(keyCode: 9, modifiers: ShortcutBinding.command | ShortcutBinding.shift, keyName: "V").isAllowed)
    }
    func testMatchesPhysicalKeyNotDisplayLabel() {
        let a = ShortcutBinding(keyCode: 21, modifiers: ShortcutBinding.control, keyName: "4")
        let b = ShortcutBinding(keyCode: 21, modifiers: ShortcutBinding.control, keyName: "$")
        XCTAssertTrue(a.matches(b))
        XCTAssertFalse(a.matches(.init(keyCode: 21, modifiers: ShortcutBinding.option, keyName: "4")))
        XCTAssertFalse(a.matches(.init(keyCode: 22, modifiers: ShortcutBinding.control, keyName: "4")))
    }
    func testRejectsInvalidPreferenceValues() {
        XCTAssertFalse(ShortcutBinding(keyCode: -1, modifiers: ShortcutBinding.command, keyName: "A").isAllowed)
        XCTAssertFalse(ShortcutBinding(keyCode: 128, modifiers: ShortcutBinding.command, keyName: "A").isAllowed)
        XCTAssertFalse(ShortcutBinding(keyCode: 0, modifiers: ShortcutBinding.command | 1, keyName: "A").isAllowed)
        XCTAssertFalse(ShortcutBinding(keyCode: 0, modifiers: ShortcutBinding.command, keyName: "").isAllowed)
    }
}
