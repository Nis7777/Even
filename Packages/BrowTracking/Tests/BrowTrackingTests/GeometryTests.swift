import XCTest
@testable import BrowTracking
final class GeometryTests: XCTestCase {
    func testDepthAndOcclusion() throws {
        let (w,z) = try XCTUnwrap(rayWeights([1,1],[0,0],[4,0],[0,4],depths:[1,2,2]))
        XCTAssertEqual(w.x,2/3,accuracy:0.00001)
        XCTAssertEqual(z,4/3,accuracy:0.00001)
        XCTAssertNil(rayWeights([4,4],[0,0],[4,0],[0,4],depths:[1,1,1]))
    }
    func testDeformedPin() {
        let pin = SkinPin(indices:[0,1,2],weights:[0.5,0.25,0.25])
        XCTAssertEqual(pin.point([[0,0,0],[4,0,0],[0,4,4]]),[1,1,1])
        XCTAssertNil(pin.point([]))
    }
    func testMetricScale() {
        let r: [V3] = [[0.01,0.001,0],[0.02,0.004,0],[0.03,0.001,0],[0.03,-0.001,0],[0.02,0.002,0],[0.01,-0.001,0]]
        let m = metrics(r)
        XCTAssertEqual(m[0],10,accuracy:0.001)
        XCTAssertEqual(m[1],3,accuracy:0.001)
        XCTAssertEqual(m[4],2,accuracy:0.001)
    }
    func testGapFillingKeepsColumnPositions() throws {
        let xs: [Float] = [0,10,20,30]
        let filled = try XCTUnwrap(Observe.fillGaps([nil,[10,4],nil,[30,8]], xs))
        XCTAssertEqual(filled[0], [0,4])
        XCTAssertEqual(filled[2], [20,6])
        XCTAssertNil(Observe.fillGaps([nil,nil], [0,1]))
    }
}
