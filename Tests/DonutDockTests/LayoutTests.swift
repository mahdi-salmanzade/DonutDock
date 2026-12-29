import CoreGraphics
import Testing
@testable import DonutDock

private let big = Metrics(diagonal: 16.2), small = Metrics(diagonal: 14.2)
private let screen = CGSize(width: 1728, height: 1117), smallScreen = CGSize(width: 1470, height: 956)

private func ids(_ range: Range<Int>) -> [String] { range.map(String.init) }

/// The smallest distance between the middles of any two icons.
private func closest(_ layout: DonutLayout) -> CGFloat {
    let points = layout.slots.map(layout.position(of:))
    var best = CGFloat.infinity
    for (index, a) in points.enumerated() {
        for b in points.dropFirst(index + 1) { best = min(best, hypot(a.x - b.x, a.y - b.y)) }
    }
    return best
}

@Test(arguments: [(16.2, 14), (15.3, 14), (27.0, 14), (14.2, 12), (13.6, 12), (13.3, 12)])
func appsPerRingFollowScreenSize(inches: Double, expected: Int) {
    #expect(Metrics(diagonal: inches).perRing == expected)
}

@Test(arguments: [big, small])
func quarterHoldsAQuickHandful(metrics: Metrics) {
    #expect(DonutLayout.quarterCapacities(metrics) == [4, 6, 8])
}

@Test(arguments: Corner.allCases, [big, small])
func quarterStaysOnScreenAndDoesNotOverlap(corner: Corner, metrics: Metrics) {
    let capacities = DonutLayout.quarterCapacities(metrics)
    let arcs = [ids(0..<capacities[0]), ids(100..<100 + capacities[1]), ids(200..<200 + capacities[2])]
    let layout = DonutLayout.quarter(arcs, corner: corner, metrics: metrics)
    for slot in layout.slots {
        let point = layout.position(of: slot)
        #expect(point.x * corner.inward.dx >= metrics.icon * 0.7)
        #expect(point.y * corner.inward.dy >= metrics.icon * 0.7)
    }
    #expect(closest(layout) >= metrics.icon * 1.18)
}

@Test(arguments: Corner.allCases)
func quarterRunsFromTopToBottom(corner: Corner) {
    let layout = DonutLayout.quarter([ids(0..<4)], corner: corner, metrics: big)
    let heights = layout.slots.map { layout.position(of: $0).y }
    #expect(heights == heights.sorted(by: >))
}

@Test(arguments: Corner.allCases)
func fullDonutIsEntirelyOnScreen(corner: Corner) {
    for (metrics, space) in [(big, screen), (small, smallScreen)] {
        for count in 1...80 {
            let rings = stride(from: 0, to: count, by: metrics.perRing).map { ids($0..<min($0 + metrics.perRing, count)) }
            let layout = DonutLayout.full(rings, corner: corner, metrics: metrics, space: space, inset: CGSize(width: 0, height: 37))
            #expect(layout.slots.count == count)
            #expect(closest(layout) >= layout.metrics.icon * 1.18)
            let x = layout.center.x * corner.inward.dx, y = layout.center.y * corner.inward.dy
            #expect(x - layout.outerRadius >= 15 && x + layout.outerRadius <= space.width)
            #expect(y - layout.outerRadius >= 37 + 15 && y + layout.outerRadius <= space.height)
        }
    }
}

@Test func fullDonutRunsClockwiseFromTheTop() throws {
    let layout = DonutLayout.full([ids(0..<4)], corner: .bottomLeft, metrics: big, space: screen)
    let points = layout.slots.map(layout.position(of:))
    #expect(points[0].y > layout.center.y && abs(points[0].x - layout.center.x) < 0.001)
    #expect(points[1].x > layout.center.x && abs(points[1].y - layout.center.y) < 0.001)
    #expect(points[2].y < layout.center.y)
    #expect(points[3].x < layout.center.x)
}

@Test(arguments: Corner.allCases)
func pointingAtAnIconFindsIt(corner: Corner) {
    let quarter = DonutLayout.quarter([ids(0..<4), ids(4..<10)], corner: corner, metrics: big)
    let full = DonutLayout.full([ids(0..<14), ids(14..<23)], corner: corner, metrics: big, space: screen)
    for layout in [quarter, full] {
        for slot in layout.slots { #expect(layout.target(at: layout.position(of: slot)) == .item(slot.id)) }
        #expect(layout.target(at: layout.center) == .arrow)
        #expect(layout.target(at: layout.arrow) == .arrow)
        let outside = layout.outerRadius + 20
        #expect(layout.target(at: CGPoint(x: layout.center.x + corner.inward.dx * outside, y: layout.center.y)) == nil)
    }
}

@Test(arguments: Corner.allCases, [big, small])
func theGearHasRoomOfItsOwn(corner: Corner, metrics: Metrics) {
    let quarter = DonutLayout.quarter([ids(0..<4), ids(4..<10)], corner: corner, metrics: metrics), radius = metrics.gear / 2
    let fromCorner = hypot(quarter.gear.x, quarter.gear.y)
    #expect(fromCorner - radius > quarter.hub + 10 && fromCorner + radius < quarter.radii[0] - metrics.band / 2 - 10)
    #expect(quarter.target(at: quarter.gear) == .settings && quarter.target(at: quarter.arrow) == .arrow)
    #expect(quarter.target(at: CGPoint(x: 0, y: quarter.gear.y)) == .settings, "at the edge of the screen too")
    // From next to nothing in the Dock to so much that everything has to shrink.
    for count in [3, 14, 30, 90] {
        let full = DonutLayout.full(ids(0..<count).chunks(of: metrics.perRing), corner: corner, metrics: metrics, space: screen, inset: CGSize(width: 0, height: corner.isBottom ? 0 : 37))
        let radius = full.metrics.gear / 2
        #expect(hypot(full.gear.x - full.center.x, full.gear.y - full.center.y) - radius > full.outerRadius + 5, "\(count) items")
        #expect(abs(full.gear.x) - radius >= 15 && abs(full.gear.y) - radius >= (corner.isBottom ? 15 : 37 + 15))
        #expect(abs(full.gear.y) + radius <= screen.height - 15)
        #expect(full.target(at: full.gear) == .settings && full.target(at: full.arrow) == .arrow)
        #expect(full.target(at: quarter.arrow) != .settings, "a double click on the arrow")
    }
}

@Test func theVeryCornerOfTheScreenIsTheArrow() {
    let layout = DonutLayout.quarter([ids(0..<4)], corner: .bottomLeft, metrics: big)
    #expect(layout.target(at: .zero) == .arrow)
}

@Test func theEdgeOfTheScreenBelongsToTheOutermostIcons() {
    let layout = DonutLayout.quarter([ids(0..<4), ids(4..<10)], corner: .bottomLeft, metrics: big)
    #expect(layout.target(at: CGPoint(x: 0, y: layout.radii[0])) == .item("0"))
    #expect(layout.target(at: CGPoint(x: layout.radii[1], y: 0)) == .item("9"))
}

@Test func arrowKeysReachEverything() {
    let layout = DonutLayout.full([ids(0..<14), ids(14..<23)], corner: .bottomLeft, metrics: big, space: screen)
    let directions = [CGVector(dx: 1, dy: 0), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1), CGVector(dx: 0, dy: -1)]
    var seen: Set<DonutLayout.Target> = [.item("0")], queue = Array(seen)
    while let target = queue.popLast() {
        for direction in directions {
            if let next = layout.next(from: target, toward: direction), seen.insert(next).inserted { queue.append(next) }
        }
    }
    #expect(seen.count == 25)
}

@Test func iconsSwellNearThePointer() throws {
    let layout = DonutLayout.full([ids(0..<14), ids(14..<23)], corner: .bottomLeft, metrics: big, space: screen)
    let outer = layout.slots.filter { $0.ring == 1 }
    let spot = try #require(layout.spot(at: layout.position(of: outer[0])))
    let swell = outer.map { layout.swell(of: $0, near: spot) }
    #expect(swell[0] > 0.99)
    #expect(swell[1] > 0.2 && swell[1] < 0.4 && abs(swell[1] - swell[13]) < 0.001, "both neighbours, across 12 o'clock too")
    #expect(swell[2...12].allSatisfy { $0 == 0 })
    #expect(layout.slots.filter { $0.ring == 0 }.allSatisfy { layout.swell(of: $0, near: spot) == 0 }, "not the other ring")
    #expect(layout.swell(of: outer[0], near: nil) == 0)
}

/// Swollen icons have to stay clear of each other wherever the pointer is. App icons fill about 82% of their frame.
@Test(arguments: [big, small])
func swollenIconsDoNotCollide(metrics: Metrics) {
    let quarter = DonutLayout.quarter([ids(0..<4), ids(4..<10), ids(10..<18)], corner: .bottomLeft, metrics: metrics)
    let full = DonutLayout.full([ids(0..<metrics.perRing), ids(20..<29)], corner: .bottomLeft, metrics: metrics, space: smallScreen)
    for layout in [quarter, full] {
        for ring in layout.radii.indices {
            let slots = layout.slots.filter { $0.ring == ring }
            for (a, b) in zip(slots, slots.dropFirst()) {
                for part in stride(from: 0, through: 1, by: 0.1) {
                    let spot = DonutLayout.Spot(ring: ring, angle: a.angle + (b.angle - a.angle) * part)
                    let sizes = [a, b].map { layout.metrics.icon * 0.82 * (1 + DonutView.magnification * layout.swell(of: $0, near: spot)) }
                    let from = layout.position(of: a), to = layout.position(of: b)
                    #expect(hypot(from.x - to.x, from.y - to.y) > (sizes[0] + sizes[1]) / 2)
                }
            }
        }
    }
}

@Test func theDonutRollsAwayFromItsCorner() {
    func roll(_ corner: Corner) -> Double {
        DonutLayout.full([ids(0..<14)], corner: corner, metrics: big, space: screen)
            .roll(from: .quarter([ids(0..<4)], corner: corner, metrics: big), corner: corner)
    }
    #expect(roll(.bottomLeft) < -1 && roll(.topRight) < -1, "clockwise")
    #expect(roll(.bottomRight) > 1 && roll(.topLeft) > 1, "anticlockwise")
}

@Test(arguments: [
    // Away from the corner the donut is in: up and to the right from the bottom left, and so on.
    (Corner.bottomLeft, CGPoint(x: 870, y: 570)), (.bottomRight, CGPoint(x: 600, y: 570)),
    (.topLeft, CGPoint(x: 870, y: 200)), (.topRight, CGPoint(x: 600, y: 200)),
])
func menusOpenIntoTheScreen(corner: Corner, origin: CGPoint) {
    let menu = corner.place(menu: CGSize(width: 200, height: 300), from: CGRect(x: 800, y: 500, width: 70, height: 70), in: CGRect(origin: .zero, size: screen))
    #expect(menu == CGRect(origin: origin, size: CGSize(width: 200, height: 300)))
}

@Test(arguments: Corner.allCases, [CGSize(width: 180, height: 40), CGSize(width: 420, height: 720)])
func evenLongMenusStayInViewAndOffTheirIcons(corner: Corner, size: CGSize) {
    let space = CGRect(origin: .zero, size: smallScreen), origin = corner.point(in: space)
    for layout in [DonutLayout.quarter([ids(0..<4), ids(4..<10), ids(10..<18)], corner: corner, metrics: small),
                   DonutLayout.full([ids(0..<12), ids(12..<24), ids(24..<30)], corner: corner, metrics: small, space: smallScreen)] {
        for slot in layout.slots {
            let middle = layout.position(of: slot), side = layout.metrics.icon * (1 + DonutView.magnification)
            let icon = CGRect(x: origin.x + middle.x - side / 2, y: origin.y + middle.y - side / 2, width: side, height: side)
            let menu = corner.place(menu: size, from: icon, in: space)
            #expect(space.contains(menu))
            #expect(menu.intersection(icon).width * menu.intersection(icon).height < 0.01)
        }
    }
}
