//
//  GroupInviteLinkTests.swift
//  OnTrackTests
//
//  The one-tap group invite: every way a code can reach the app must come out as the same code.
//

import XCTest
@testable import OnTrack

final class GroupInviteLinkTests: XCTestCase {

    func testBuildsTheShareLink() {
        XCTAssertEqual(GroupInviteLink.url(for: "abcd1234").absoluteString, "https://ontrack-focus.com/join/ABCD1234")
    }

    func testReadsUniversalLink() {
        XCTAssertEqual(GroupInviteLink.code(from: URL(string: "https://ontrack-focus.com/join/ABCD1234")!), "ABCD1234")
        XCTAssertEqual(GroupInviteLink.code(from: URL(string: "https://www.ontrack-focus.com/join/abcd1234/")!), "ABCD1234")
        XCTAssertEqual(GroupInviteLink.code(from: URL(string: "https://ontrack-focus.com/join/ABCD1234?utm=x")!), "ABCD1234")
    }

    func testReadsCustomScheme() {
        XCTAssertEqual(GroupInviteLink.code(from: URL(string: "ontrack://join/ABCD1234")!), "ABCD1234")
    }

    func testIgnoresOtherLinks() {
        XCTAssertNil(GroupInviteLink.code(from: URL(string: "ontrack://readiness")!))
        XCTAssertNil(GroupInviteLink.code(from: URL(string: "ontrack://stack/ABCD1234")!))
        XCTAssertNil(GroupInviteLink.code(from: URL(string: "https://ontrack-focus.com/blog/ABCD1234")!))
        XCTAssertNil(GroupInviteLink.code(from: URL(string: "https://evil.example/join/ABCD1234")!))
        XCTAssertNil(GroupInviteLink.code(from: URL(string: "https://ontrack-focus.com/join/../../x")!))
    }

    func testReadsThePastedShareMessage() {
        let message = GroupInviteLink.shareText(groupName: "CRAKT", code: "9F3A1C2B")
        XCTAssertEqual(GroupInviteLink.code(fromText: message), "9F3A1C2B")
    }

    func testReadsABareCode() {
        XCTAssertEqual(GroupInviteLink.code(fromText: "  9f3a1c2b \n"), "9F3A1C2B")
        XCTAssertEqual(GroupInviteLink.code(fromText: "#9F3A1C2B"), "9F3A1C2B")
    }

    func testRejectsNonsense() {
        XCTAssertNil(GroupInviteLink.code(fromText: "hello"))
        XCTAssertNil(GroupInviteLink.code(fromText: "9F3A-1C2B"))
        XCTAssertNil(GroupInviteLink.code(fromText: "Add me with friend code #ABC123"))
    }

    func testQRImageIsMade() {
        XCTAssertNotNil(GroupInviteLink.qrImage(for: "ABCD1234"))
    }
}
