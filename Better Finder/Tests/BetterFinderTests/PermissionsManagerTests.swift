import XCTest
@testable import BetterFinderCore

final class PermissionsManagerTests: XCTestCase {

    func testEvaluateFullDiskAccessReturnsTrueWhenAnyProbeGranted() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .granted]
        )
        XCTAssertTrue(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenMixedGrantedAndDenied() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.granted, .denied]
        )
        XCTAssertFalse(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenDeniedAndNoGranted() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .denied, .notFound]
        )
        XCTAssertFalse(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenAllProbesUnknown() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .notFound]
        )
        XCTAssertFalse(result)
    }
}
