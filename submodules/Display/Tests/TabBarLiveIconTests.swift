import XCTest
import UIKit
import Display

final class TabBarLiveIconTests: XCTestCase {
    func testAvatarUsesTheInnerRectAndSurvivesRepeatedUpdates() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in }
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        let glyph = UIView()
        var created = 0
        TabBarLiveIcon.attach(to: image, rect: CGRect(x: 4, y: 4, width: 24, height: 24)) {
            created += 1
            return glyph
        }
        TabBarLiveIcon.display(image, in: host)
        host.layoutIfNeeded()
        XCTAssertEqual(glyph.convert(glyph.bounds, to: host), CGRect(x: 8, y: 8, width: 48, height: 48))
        TabBarLiveIcon.display(image, in: host)
        XCTAssertEqual(created, 1)
        TabBarLiveIcon.display(nil, in: host)
        XCTAssertTrue(host.subviews.isEmpty)
    }

    func testCompositedTabLeavesTheTitleOutsideTheAvatar() {
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in }
        let composite = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 48)).image { _ in }
        let glyph = UIView()
        TabBarLiveIcon.attach(to: icon, rect: CGRect(x: 4, y: 4, width: 24, height: 24)) { glyph }
        TabBarLiveIcon.copy(from: icon, drawnIn: CGRect(x: 34, y: 0, width: 32, height: 32), to: composite)
        let host = UIView(frame: CGRect(origin: .zero, size: composite.size))
        TabBarLiveIcon.display(composite, in: host)
        host.layoutIfNeeded()
        XCTAssertEqual(glyph.convert(glyph.bounds, to: host), CGRect(x: 38, y: 4, width: 24, height: 24))
        TabBarLiveIcon.display(UIImage(), in: host)
        XCTAssertTrue(host.subviews.isEmpty)
    }
    func testContextPreviewReusesTheAnimationAcrossCompositeAndSelectionChanges() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48))
        let source = renderer.image { _ in }
        let first = renderer.image { _ in }
        let second = renderer.image { _ in }
        let normal = UIView(frame: CGRect(origin: .zero, size: source.size))
        let extracted = UIView(frame: normal.frame)
        let glyph = UIView()
        var creations = 0
        TabBarLiveIcon.attach(to: source, rect: CGRect(origin: .zero, size: source.size)) {
            creations += 1
            return glyph
        }
        let firstRect = CGRect(x: 4, y: 4, width: 40, height: 40)
        let secondRect = CGRect(x: 8, y: 8, width: 32, height: 32)
        TabBarLiveIcon.copy(from: source, drawnIn: firstRect, to: first)
        TabBarLiveIcon.copy(from: source, drawnIn: secondRect, to: second)
        TabBarLiveIcon.display(first, in: normal)
        TabBarLiveIcon.display(second, in: normal)
        normal.layoutIfNeeded()
        XCTAssertEqual(glyph.convert(glyph.bounds, to: normal), secondRect)
        TabBarLiveIcon.display(first, in: extracted, reusingFrom: normal)
        extracted.layoutIfNeeded()
        XCTAssertTrue(normal.subviews.isEmpty)
        XCTAssertEqual(glyph.convert(glyph.bounds, to: extracted), firstRect)
        TabBarLiveIcon.display(source, in: normal, reusingFrom: extracted)
        normal.layoutIfNeeded()
        XCTAssertTrue(extracted.subviews.isEmpty)
        XCTAssertEqual(glyph.convert(glyph.bounds, to: normal), normal.bounds)
        XCTAssertEqual(creations, 1)
        TabBarLiveIcon.display(nil, in: extracted, reusingFrom: normal)
        XCTAssertTrue(normal.subviews.isEmpty && extracted.subviews.isEmpty)
    }

}
