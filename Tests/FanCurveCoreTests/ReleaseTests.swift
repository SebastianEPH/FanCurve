import XCTest
@testable import FanCurveCore

final class ReleaseTests: XCTestCase {
    func testDecodingAndVersionOrder() throws {
        let json = """
        {"tag_name":"v1.0.10","draft":false,"assets":[{"name":"FanCurve.zip","browser_download_url":"https://example.com/FanCurve.zip","digest":"sha256:ab"}]}
        """
        let release = try JSONDecoder().decode(Release.self, from: Data(json.utf8))
        XCTAssertEqual(release.version, "1.0.10")
        XCTAssertEqual(release.package?.digest, "sha256:ab")
        XCTAssertTrue(release.isNewer(than: "1.0.9"))
        XCTAssertTrue(release.isNewer(than: "1.0"))
        XCTAssertFalse(release.isNewer(than: "1.0.10"))
        XCTAssertFalse(release.isNewer(than: "1.0.11"))
    }
}
