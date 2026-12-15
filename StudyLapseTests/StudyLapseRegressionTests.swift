import XCTest
@testable import StudyLapse

final class StudyLapseRegressionTests: XCTestCase {
    func testSupabaseRestrictionIsNotReportedAsMissingProfile() {
        let error = NSError(
            domain: "Supabase",
            code: 402,
            userInfo: [NSLocalizedDescriptionKey: "exceed_cached_egress_quota"]
        )

        let message = StudyCloudErrorMessage.message(for: error)

        XCTAssertTrue(message.contains("利用制限"))
        XCTAssertFalse(message.contains("プロフィール"))
    }

    func testNetworkFailureKeepsLocalDataMessage() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)

        let message = StudyCloudErrorMessage.message(for: error)

        XCTAssertTrue(message.contains("端末内の記録は利用できます"))
        XCTAssertTrue(message.contains("接続できませんでした"))
    }

    func testSignedR2URLExpirationIsParsed() {
        let url = URL(string: "https://example.com/media?expires=1893456000&signature=test")!

        let expiration = StudyMediaURLExpiration.date(from: url)

        XCTAssertEqual(expiration, Date(timeIntervalSince1970: 1_893_456_000))
    }

    func testURLWithoutExpirationIsTreatedAsNonExpiring() {
        let url = URL(string: "https://example.com/media?token=test")!

        XCTAssertNil(StudyMediaURLExpiration.date(from: url))
    }
}
