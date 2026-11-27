import CoreGraphics
import UIKit
import XCTest
@testable import Brow

final class CoordinateTests: XCTestCase {
    // Portrait camera still (ARKit front camera upright size) in a 390 × 844 view, aspect-fill.
    let image = CGSize(width: 1440, height: 1920)
    let view = CGSize(width: 390, height: 844)

    func testVisionToPixelFlipsY() {
        let p = VisionPoint(x: 0.25, y: 0.75).pixel(in: image)
        XCTAssertEqual(p.x, 360, accuracy: 0.001)
        XCTAssertEqual(p.y, 480, accuracy: 0.001)
    }

    func testMirroringAppliedExactlyOnce() {
        let vp = SelfieViewport(imageSize: image, viewSize: view)
        // Wearer's left brow is on the unmirrored image's right; the selfie view shows it on the screen's left.
        let wearerLeft = PixelPoint(x: image.width * 0.65, y: image.height * 0.4)
        XCTAssertLessThan(vp.view(wearerLeft).x, view.width / 2)
        var plain = vp; plain.mirrored = false
        XCTAssertGreaterThan(plain.view(wearerLeft).x, view.width / 2)
    }

    func testRoundTripAndExportCoincideWithinOnePixel() {
        for zoom: CGFloat in [1, 2] {
            let vp = SelfieViewport(imageSize: image, viewSize: view, zoom: zoom, focus: CGPoint(x: 900, y: 760))
            let output = CGSize(width: 1080, height: 2337) // same aspect as the view
            for p in [PixelPoint(x: 700, y: 760), PixelPoint(x: 950, y: 700), PixelPoint(x: 820, y: 900)] {
                let v = vp.view(p)
                let back = vp.pixel(v)
                XCTAssertEqual(back.x, p.x, accuracy: 0.01); XCTAssertEqual(back.y, p.y, accuracy: 0.01)
                let e = vp.export(p, outputSize: output)
                let viaTransform = p.cg.applying(vp.exportTransform(outputSize: output))
                XCTAssertEqual(e.x, viaTransform.x, accuracy: 1)
                XCTAssertEqual(e.y, viaTransform.y, accuracy: 1)
                XCTAssertEqual(e.x / output.width, v.x / view.width, accuracy: 1 / output.width)
            }
        }
    }

    func testAspectFillCoversView() {
        for zoom: CGFloat in [1, 2] {
            let rect = SelfieViewport(imageSize: image, viewSize: view, zoom: zoom, focus: CGPoint(x: 1300, y: 100)).visiblePixelRect
            XCTAssertGreaterThanOrEqual(rect.minX, -0.5); XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
            XCTAssertLessThanOrEqual(rect.maxX, image.width + 0.5); XCTAssertLessThanOrEqual(rect.maxY, image.height + 0.5)
        }
    }

    func testSimilarityRecoversKnownTransform() throws {
        let truth = Similarity(a: 1.1 * cos(0.2), b: 1.1 * sin(0.2), tx: 30, ty: -12)
        let src = [CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 205), CGPoint(x: 200, y: 330)]
        let dst = src.map(truth.apply)
        let fit = try XCTUnwrap(Similarity.fit(from: src, to: dst))
        XCTAssertEqual(fit.a, truth.a, accuracy: 1e-6); XCTAssertEqual(fit.b, truth.b, accuracy: 1e-6)
        XCTAssertEqual(fit.tx, truth.tx, accuracy: 1e-4); XCTAssertEqual(fit.ty, truth.ty, accuracy: 1e-4)
        XCTAssertLessThan(Similarity.residual(fit, src, dst), 1e-4)
        XCTAssertNil(Similarity.fit(from: [src[0]], to: [dst[0]]))
    }

    func testElapsedDayLabels() {
        let cal = Calendar(identifier: .gregorian)
        let first = cal.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 22))!
        let later = cal.date(byAdding: .day, value: 46, to: first)!
        XCTAssertEqual(ElapsedDays.day(of: first, first: first, calendar: cal), 1)
        XCTAssertEqual(ElapsedDays.day(of: later, first: first, calendar: cal), 47)
    }

    func testAdjustmentsClampAndMirrorCopy() {
        var d = StyleDesign()
        d.set(.left, SideAdjustment(lift: 1, thickness: 9, tail: 0))
        XCTAssertEqual(d.left, SideAdjustment(lift: 0.14, thickness: 1.8, tail: 0.5))
        XCTAssertEqual(d.copyingLeftToRight().right, d.left)
    }
}

final class LayoutTests: XCTestCase {
    private func frame() -> FrozenFrame {
        let ctx = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 1600,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        // Anatomical left first: on the unmirrored image it sits on the right.
        let left = [CGPoint(x: 220, y: 200), CGPoint(x: 300, y: 185), CGPoint(x: 330, y: 200), CGPoint(x: 300, y: 205), CGPoint(x: 220, y: 215)]
        let right = [CGPoint(x: 180, y: 200), CGPoint(x: 100, y: 185), CGPoint(x: 70, y: 200), CGPoint(x: 100, y: 205), CGPoint(x: 180, y: 215)]
        return FrozenFrame(image: image, contours: [left, right], metrics: nil, viewSnapshot: nil, date: Date())
    }

    func testSideLabelsFollowAnatomy() throws {
        let layout = ShareLayout(kind: .artist, frame: frame(), outputSize: ShareLayout.artistSize)
        let labels = Dictionary(uniqueKeysWithValues: layout.sideLabelPositions().map { ($0.0, $0.1) })
        XCTAssertGreaterThan(try XCTUnwrap(labels[.left]).x, try XCTUnwrap(labels[.right]).x)
    }

    func testCropStaysInsideImageAndKeepsBothTails() {
        let f = frame()
        for (kind, size) in [(ShareLayout.Kind.score, ShareLayout.videoSize), (.artist, ShareLayout.artistSize)] {
            let crop = ShareLayout(kind: kind, frame: f, outputSize: size).crop
            XCTAssertTrue(CGRect(origin: .zero, size: f.size).insetBy(dx: -0.5, dy: -0.5).contains(crop))
            XCTAssertLessThanOrEqual(crop.minX, 70); XCTAssertGreaterThanOrEqual(crop.maxX, 330)
            XCTAssertEqual(crop.width / crop.height, size.width / size.height, accuracy: 0.01)
        }
    }

    func testStillRendersAtOutputSize() {
        let still = ShareLayout(kind: .score, frame: frame(), outputSize: ShareLayout.videoSize).renderStill()
        XCTAssertEqual(still.size, ShareLayout.videoSize)
    }

    func testTimelapseAlignsAnchorsToReference() throws {
        let img = UIImage()
        let ref = TimelapseFrame(image: img, anchors: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 150, y: 170)], day: 1)
        let moved = TimelapseFrame(image: img, anchors: ref.anchors.map { CGPoint(x: $0.x * 1.2 + 15, y: $0.y * 1.2 - 8) }, day: 47)
        let r = TimelapseRenderer(frames: [ref, moved], size: ShareLayout.videoSize)
        let t = try XCTUnwrap(r.transform(for: moved))
        for (a, b) in zip(moved.anchors, ref.anchors) {
            let p = a.applying(t), q = b.applying(r.outputCrop)
            XCTAssertEqual(p.x, q.x, accuracy: 0.5); XCTAssertEqual(p.y, q.y, accuracy: 0.5)
        }
    }
}

@MainActor
final class StorageTests: XCTestCase {
    private var root: URL!
    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func entry(_ store: LocalStore, profile: UUID, id: UUID = UUID()) throws -> ProgressEntry {
        let photo = try store.storeMedia(Data([1, 2, 3]), name: "p-\(id).jpg")
        let thumb = try store.storeMedia(Data([4]), name: "t-\(id).jpg")
        return ProgressEntry(id: id, date: Date(), profileID: profile, revisionID: UUID(), photoFile: photo, thumbFile: thumb,
                             anchors: [.zero, CGPoint(x: 1, y: 0), CGPoint(x: 0.5, y: 1)], imageSize: CGSize(width: 10, height: 10))
    }

    func testProgressIsIdempotentAndDeletesTogether() throws {
        let store = LocalStore(root: root)
        let e = try entry(store, profile: UUID())
        try store.addProgress(e); try store.addProgress(e)
        XCTAssertEqual(store.progress.count, 1)
        store.deleteProgress(e.id)
        XCTAssertTrue(store.progress.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.mediaURL(e.photoFile).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.mediaURL(e.thumbFile).path))
    }

    func testReloadAndAbandonedCleanup() throws {
        let store = LocalStore(root: root)
        let e = try entry(store, profile: UUID())
        try store.addProgress(e)
        _ = try store.storeMedia(Data([9]), name: "orphan.jpg")
        try Data([0]).write(to: store.stagingDir.appendingPathComponent("half-written.jpg"))
        store.updatePreferences { $0.completedFirstCheck = true }

        let reopened = LocalStore(root: root)
        XCTAssertEqual(reopened.progress.map(\.id), [e.id])
        XCTAssertTrue(reopened.preferences.completedFirstCheck)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.mediaURL("orphan.jpg").path))
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: reopened.stagingDir.path)).isEmpty)
    }

    func testEraseAllRemovesEverything() throws {
        let store = LocalStore(root: root)
        try store.addProgress(try entry(store, profile: UUID()))
        store.updatePreferences { $0.completedFirstCheck = true }
        store.eraseAll()
        XCTAssertTrue(store.progress.isEmpty)
        XCTAssertFalse(store.preferences.completedFirstCheck)
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: store.photosDir.path)).isEmpty)
    }

    func testBackupExclusion() throws {
        _ = LocalStore(root: root)
        let values = try root.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }
}
