import CoreGraphics
import Foundation

/// A corner of the screen.
nonisolated enum Corner: String, CaseIterable, Identifiable {
    case bottomLeft, bottomRight, topLeft, topRight

    var id: Self { self }
    var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    var isBottom: Bool { self == .bottomLeft || self == .bottomRight }

    /// Where the corner is in a rect whose y points up.
    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: isLeft ? rect.minX : rect.maxX, y: isBottom ? rect.minY : rect.maxY)
    }

    /// Which way the screen lies from here, with y pointing up.
    var inward: CGVector { CGVector(dx: isLeft ? 1 : -1, dy: isBottom ? 1 : -1) }

    /// Where an icon's menu goes: out of the icon and into the screen, so up and to the right if this is the bottom left.
    /// With too little room that way, it slides along the icon.
    func place(menu size: CGSize, from icon: CGRect, in screen: CGRect) -> CGRect {
        let x = isLeft ? icon.maxX : icon.minX - size.width, y = isBottom ? icon.maxY : icon.minY - size.height
        return CGRect(x: min(max(x, screen.minX), screen.maxX - size.width), y: min(max(y, screen.minY), screen.maxY - size.height),
                      width: size.width, height: size.height)
    }
}

/// Sizes for one display. Everything in the rings is a multiple of the icon size, so the donut can be scaled exactly.
nonisolated struct Metrics: Equatable {
    /// The most apps one ring of the full donut holds.
    let perRing: Int
    let icon: CGFloat

    /// 14 apps in a ring on 16-inch Macs and larger displays, 12 on the 13- and 14-inch ones.
    init(diagonal inches: Double) {
        (perRing, icon) = inches >= 15 ? (14, 56) : (12, 50)
    }

    private init(perRing: Int, icon: CGFloat) {
        self.perRing = perRing
        self.icon = icon
    }

    func scaled(by factor: CGFloat) -> Metrics { Metrics(perRing: perRing, icon: icon * factor) }

    /// How wide the glass of one ring is.
    var band: CGFloat { icon * 1.4 }
    /// From the middle of one ring to the middle of the next.
    var pitch: CGFloat { icon * 1.5 }
    /// The round button in the middle, which holds the arrow.
    var hub: CGFloat { icon * 1.05 }
    /// The small round button with the gear.
    var gear: CGFloat { icon * 0.6 }
    /// The donut's distance from the edges of the screen.
    var margin: CGFloat { 16 }
}

/// Where everything in the donut goes. Points are measured from the screen corner, with y pointing up;
/// angles are in radians, anticlockwise from 3 o'clock.
nonisolated struct DonutLayout: Equatable {
    nonisolated struct Slot: Identifiable, Equatable {
        let id: String
        let ring: Int
        let angle: Double
    }

    nonisolated enum Target: Hashable {
        case arrow
        case settings
        case item(String)
    }

    /// A place on one of the rings.
    nonisolated struct Spot: Equatable {
        var ring: Int
        var angle: Double
    }

    let metrics: Metrics
    var center: CGPoint
    var hub: CGFloat
    /// Where the arrow itself is drawn; in the quarter it can't be in the middle, which is off screen.
    var arrow: CGPoint
    /// The middle of the gear's button.
    var gear: CGPoint
    /// Innermost first.
    var radii: [CGFloat]
    /// The angle from one item to the next, for each ring.
    var steps: [Double]
    var slots: [Slot]

    // MARK: The quarter ring

    /// How many items fit in each arc of the quarter, innermost first.
    static func quarterCapacities(_ metrics: Metrics) -> [Int] {
        (0..<3).map { arc in
            let radius = quarterRadius(arc, metrics)
            return Int(usableAngle(radius, metrics) * radius / (metrics.icon * 1.22)) + 1
        }
    }

    private static func quarterRadius(_ arc: Int, _ metrics: Metrics) -> CGFloat {
        metrics.icon * 3.4 + CGFloat(arc) * metrics.pitch
    }

    /// The part of a quarter turn where a whole icon fits, clear of both screen edges.
    private static func usableAngle(_ radius: CGFloat, _ metrics: Metrics) -> Double {
        .pi / 2 - 2 * asin(metrics.icon * 0.72 / radius)
    }

    /// The donut tucked into `corner`, with only a quarter of it on screen. Items run from top to bottom.
    static func quarter(_ arcs: [[String]], corner: Corner, metrics: Metrics) -> DonutLayout {
        let capacities = quarterCapacities(metrics)
        let start = corner.isBottom ? Double.pi / 2 : (corner.isLeft ? 0 : .pi)
        let direction: Double = corner.isLeft ? -1 : 1
        var layout = DonutLayout(metrics: metrics, center: .zero, hub: metrics.hub * 1.3, arrow: .zero, gear: .zero, radii: [], steps: [], slots: [])
        for (arc, items) in arcs.enumerated() {
            let radius = quarterRadius(arc, metrics)
            let step = usableAngle(radius, metrics) / Double(capacities[arc] - 1)
            layout.radii.append(radius)
            layout.steps.append(step)
            for (index, id) in items.enumerated() {
                let fromMiddle = Double(index) - Double(items.count - 1) / 2
                layout.slots.append(Slot(id: id, ring: arc, angle: start + direction * (.pi / 4 + fromMiddle * step)))
            }
        }
        let offset = layout.hub * 0.42
        layout.arrow = CGPoint(x: corner.inward.dx * offset, y: corner.inward.dy * offset)
        // Halfway from the button to the first arc, at the side of the screen, where there's no menu bar.
        let distance = (layout.hub + quarterRadius(0, metrics) - metrics.band / 2) / 2, side = metrics.margin + metrics.gear / 2
        layout.gear = CGPoint(x: corner.inward.dx * side, y: corner.inward.dy * (distance * distance - side * side).squareRoot())
        return layout
    }

    // MARK: The full donut

    /// The whole donut, beside `corner`. `rings` come outermost first, and each runs clockwise from 12 o'clock.
    /// `space` is the room the screen has, and `inset` is what to stay clear of, such as the menu bar.
    static func full(_ rings: [[String]], corner: Corner, metrics: Metrics, space: CGSize, inset: CGSize = .zero) -> DonutLayout {
        func radii(_ metrics: Metrics) -> [CGFloat] {
            rings.reversed().reduce(into: []) { radii, ring in
                let roomy = CGFloat(ring.count) * metrics.icon * 1.32 / (2 * .pi)
                radii.append(max(radii.last.map { $0 + metrics.pitch } ?? metrics.icon * 2, roomy))
            }
        }
        func edge(_ metrics: Metrics) -> CGFloat { (radii(metrics).last ?? 0) + metrics.band / 2 }

        // Shrink everything if there are more rings than the screen has room for.
        let room = min(space.width - inset.width, space.height - inset.height) / 2 - metrics.margin
        let metrics = metrics.scaled(by: min(1, room / edge(metrics)))
        let radius = edge(metrics)
        let center = CGPoint(x: corner.inward.dx * (radius + metrics.margin + inset.width),
                             y: corner.inward.dy * (radius + metrics.margin + inset.height))
        var layout = DonutLayout(metrics: metrics, center: center, hub: metrics.hub, arrow: center, gear: .zero, radii: radii(metrics), steps: [], slots: [])
        // Beside a round donut there's room at the edge of the screen. Not in the corner: the pointer is still there after
        // a click on the arrow, and the second half of a double click would open the settings.
        let side = metrics.margin + metrics.gear / 2
        layout.gear = CGPoint(x: corner.inward.dx * (side + inset.width), y: 2 * center.y - corner.inward.dy * (side + inset.height))
        for (ring, items) in rings.reversed().enumerated() {
            let step = 2 * Double.pi / Double(max(items.count, 1))
            layout.steps.append(step)
            for (index, id) in items.enumerated() {
                layout.slots.append(Slot(id: id, ring: ring, angle: .pi / 2 - Double(index) * step))
            }
        }
        return layout
    }

    // MARK: Using a layout

    /// How far the donut reaches from the corner, both ways.
    var reach: CGFloat { max(abs(center.x), abs(center.y)) + outerRadius }
    var outerRadius: CGFloat { (radii.last ?? 0) + metrics.band / 2 }

    /// Of the outermost ring if there's no such ring.
    func radius(of ring: Int) -> CGFloat { radii.isEmpty ? hub : radii[min(ring, radii.count - 1)] }

    func position(of slot: Slot) -> CGPoint {
        CGPoint(x: center.x + radii[slot.ring] * cos(slot.angle), y: center.y + radii[slot.ring] * sin(slot.angle))
    }

    func position(of target: Target) -> CGPoint? {
        switch target {
        case .arrow: arrow
        case .settings: gear
        case .item(let id): slots.first { $0.id == id }.map(position)
        }
    }

    /// What's under the pointer. Each item owns its whole slice of the ring, so there are no dead spots between icons,
    /// and the hole belongs to the arrow. The gear has a little room around it, up to the edge of the screen, where the pointer stops.
    func target(at point: CGPoint) -> Target? {
        guard let innermost = radii.first else { return nil }
        if hypot(max(abs(point.x) - abs(gear.x), 0), point.y - gear.y) < metrics.gear * 0.7 { return .settings }
        if hypot(point.x - center.x, point.y - center.y) < innermost - metrics.band / 2 { return .arrow }

        guard let spot = spot(at: point) else { return nil }
        let nearest = slots.filter { $0.ring == spot.ring }.min { Self.turn($0.angle, spot.angle) < Self.turn($1.angle, spot.angle) }
        // A little more than half a step, so the outer items of a quarter reach the edge of the screen.
        guard let nearest, Self.turn(nearest.angle, spot.angle) <= steps[spot.ring] * 0.75 else { return nil }
        return .item(nearest.id)
    }

    /// Which ring `point` is on, and where along it.
    func spot(at point: CGPoint) -> Spot? {
        let x = point.x - center.x, y = point.y - center.y
        let distance = hypot(x, y)
        guard let ring = radii.indices.min(by: { abs(radii[$0] - distance) < abs(radii[$1] - distance) }),
              abs(radii[ring] - distance) <= metrics.pitch / 2 else { return nil }
        return Spot(ring: ring, angle: atan2(y, x))
    }

    /// How much an item swells when the pointer is at `spot`, from 0 to 1. Its neighbours join in a little, as in the Dock.
    func swell(of slot: Slot, near spot: Spot?) -> Double {
        guard let spot, spot.ring == slot.ring else { return 0 }
        let itemsAway = Self.turn(slot.angle, spot.angle) / steps[slot.ring]
        return itemsAway < 1.6 ? (1 + cos(.pi * itemsAway / 1.6)) / 2 : 0
    }

    /// How far the donut turns if it rolls from `start` to where it is here, along the top or bottom of the screen.
    func roll(from start: DonutLayout, corner: Corner) -> Double {
        guard outerRadius > 0 else { return 0 }
        return -corner.inward.dx * corner.inward.dy * hypot(center.x - start.center.x, center.y - start.center.y) / outerRadius
    }

    /// The nearest thing in the direction of an arrow key.
    func next(from current: Target?, toward direction: CGVector) -> Target? {
        guard let current, let start = position(of: current) else { return slots.first.map { .item($0.id) } }
        let candidates = [(Target.arrow, arrow), (.settings, gear)] + slots.map { (Target.item($0.id), position(of: $0)) }
        let ahead = candidates.compactMap { target, point -> (target: Target, cost: CGFloat)? in
            let dx = point.x - start.x, dy = point.y - start.y
            let along = dx * direction.dx + dy * direction.dy
            let across = abs(dx * direction.dy - dy * direction.dx)
            guard target != current, along > 1, across < along * 2 else { return nil }
            return (target, along + across * 2)
        }
        return ahead.min { $0.cost < $1.cost }?.target ?? current
    }

    /// The angle between two directions, at most half a turn.
    private static func turn(_ a: Double, _ b: Double) -> Double { abs(remainder(a - b, 2 * .pi)) }
}
