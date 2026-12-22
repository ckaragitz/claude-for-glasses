import XCTest
@testable import ClaudeKit

final class GoogleDriveTests: XCTestCase {
  private func drive() throws -> GoogleDrive {
    let base = try FakeAPI.url().appendingPathComponent("google")
    return try XCTUnwrap(GoogleDrive(clientId: " 123-abc.apps.googleusercontent.com\n", tokenURL: base.appendingPathComponent("token"),
                                     revokeURL: base.appendingPathComponent("revoke"), uploadURL: base.appendingPathComponent("files")))
  }

  func testSignIn() async throws {
    XCTAssertNil(GoogleDrive(clientId: "GOCSPX-not-an-id"))
    let d = try drive()
    XCTAssertEqual(d.scheme, "com.googleusercontent.apps.123-abc")
    let url = d.signInURL(state: "s1", challenge: "c1").absoluteString
    XCTAssertTrue(url.contains("code_challenge=c1") && url.contains("drive.file") && url.contains("com.googleusercontent.apps.123-abc:/oauth2redirect"), url)
    let back = URL(string: d.scheme + ":/oauth2redirect?state=s1&code=good%2Fcode")!
    let token = try await d.finish(back, state: "s1", verifier: "v")
    XCTAssertEqual(token, "refresh+1")
    // A reply to somebody else's sign-in is refused.
    do { _ = try await d.finish(back, state: "other", verifier: "v"); XCTFail("accepted") } catch {}
  }

  func testSavesUpdatesAndReplacesDeletedFiles() async throws {
    let d = try drive()
    for old in [nil, "drive_old", "drive_gone"] {
      let s = try await d.save(Data("deck".utf8), name: "Fall launch.pptx", type: "application/pdf", replacing: old, refreshToken: "refresh+1")
      XCTAssertEqual(s.id, "drive_1")
      XCTAssertEqual(s.link?.host, "drive.google.com")
    }
    do { _ = try await d.save(Data(), name: "x", type: "text/plain", refreshToken: "old"); XCTFail("accepted") } catch {
      XCTAssertEqual((error as? GoogleDriveError)?.description, "Google signed you out. Connect Drive again in Settings.")
    }
  }
}
