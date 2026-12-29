import XCTest
#if canImport(SbxMenuCore)
@testable import SbxMenuCore
#else
@testable import SbxMenu
#endif

// 要件 R-DUR-*: 時間（分）を、値と単位（分、時間、日）で扱う
final class DurationUnitTests: XCTestCase {
    func testSplitUsesLargestDivisibleUnit() {            // R-DUR-1
        XCTAssertEqual(DurationUnit.split(minutes: 120).value, 2)
        XCTAssertEqual(DurationUnit.split(minutes: 120).unit, .hour)
        XCTAssertEqual(DurationUnit.split(minutes: 1440).unit, .day)
        XCTAssertEqual(DurationUnit.split(minutes: 2880).value, 2)
        XCTAssertEqual(DurationUnit.split(minutes: 90).unit, .minute)
        XCTAssertEqual(DurationUnit.split(minutes: 90).value, 90)
        XCTAssertEqual(DurationUnit.split(minutes: 1).unit, .minute)
    }

    func testLabel() {                                    // R-DUR-2
        XCTAssertEqual(DurationUnit.label(minutes: 60), "1 時間")
        XCTAssertEqual(DurationUnit.label(minutes: 15), "15 分")
        XCTAssertEqual(DurationUnit.label(minutes: 1440), "1 日")
    }

    func testMinutesFromValueAndUnit() {                  // R-DUR-3
        XCTAssertEqual(DurationUnit.minutes(value: 3, unit: .hour), 180)
        XCTAssertEqual(DurationUnit.minutes(value: 2, unit: .day), 2880)
        XCTAssertEqual(DurationUnit.minutes(value: 5, unit: .minute), 5)
    }

    func testMinutesRejectsZeroNegativeAndOverflow() {    // R-DUR-4
        XCTAssertNil(DurationUnit.minutes(value: 0, unit: .minute))
        XCTAssertNil(DurationUnit.minutes(value: -1, unit: .hour))
        XCTAssertNil(DurationUnit.minutes(value: Int.max, unit: .day))
        XCTAssertNil(DurationUnit.minutes(value: Int.max / 2, unit: .hour))
    }

    func testTitles() {                                   // R-DUR-5
        XCTAssertEqual(DurationUnit.allCases.map { $0.title }, ["分", "時間", "日"])
    }
}
