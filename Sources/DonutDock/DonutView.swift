import SwiftUI

/// Draws the donut. The quarter ring is the same donut with its middle in the corner of the screen,
/// so most of it is out of sight until the arrow rolls it out.
struct DonutView: View {
    let donut: Donut

    /// How much bigger an icon gets under the pointer.
    nonisolated static let magnification = 0.3

    var body: some View {
        GeometryReader { proxy in
            let canvas = Canvas(size: proxy.size, corner: donut.corner)
            ZStack {
                glass(on: canvas)
                items(of: donut.quarter, on: canvas)
                items(of: donut.full, on: canvas)
                buttons(on: canvas)
                arrow(on: canvas)
                label(on: canvas)
            }
        }
        .environment(\.layoutDirection, .leftToRight)  // the corner stays where it is in languages that start on the right
        .ignoresSafeArea()
    }

    /// Closed, and drawn small so it can grow from there. Without animations it only fades, so it always has its full size.
    private var isTucked: Bool { donut.isAnimated && !donut.isOpen }

    // MARK: Glass

    private func glass(on canvas: Canvas) -> some View {
        let layout = donut.layout, center = canvas.place(layout.center)
        let size = isTucked ? (donut.isFull ? 0.9 : 0.25) : 1
        return GlassGroup {
            ZStack {
                // The quarter ring and the full donut may have different numbers of rings. The extra ones have no width until they're needed.
                ForEach(0..<max(donut.quarter.radii.count, donut.full.radii.count), id: \.self) { ring in
                    let band = ring < layout.radii.count ? layout.metrics.band : 0
                    Color.clear.glass(in: Ring(center: center, radius: layout.radius(of: ring) * size, band: band * size))
                        .moves(with: donut, opening: .grow.delay(Double(ring) * 0.04))
                }
                Color.clear.glass(in: Ring(center: center, radius: layout.hub / 2 * size, band: layout.hub * size))
                    .moves(with: donut, opening: .grow)
            }
        }
        // It fades along with the window, unless that waits for the picked icon.
        .opacity(isTucked && donut.picked != nil ? 0 : 1)
        .animation(.shrink, value: donut.isOpen)
    }

    // MARK: Items

    private func items(of layout: DonutLayout, on canvas: Canvas) -> some View {
        ForEach(layout.radii.indices, id: \.self) { ring in
            let slots = layout.slots.filter { $0.ring == ring }
            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                let isPicked = donut.picked == .item(slot.id) && layout == donut.layout
                let isShown = layout == donut.layout && (!isTucked || isPicked)
                // One after the other, so they come out like a hand of cards, or go around with the donut as it rolls.
                let turn = Double(index) / Double(slots.count)
                let opening = Animation.grow.delay(turn * 0.1 + Double(ring) * 0.03)
                let popping = isShown ? Animation.pop.delay(turn * 0.2) : .easeOut(duration: 0.14)
                let place = place(of: slot, first: slots[0], in: layout, isShown: isShown, on: canvas)

                icon(slot, in: layout)
                    .scaleEffect(isPicked && isTucked ? 1.5 : isShown ? 1 : 0.3)
                    .opacity(isShown ? 1 : 0)
                    .moves(with: donut, opening: opening, closing: isPicked ? .pop : .shrink, rolling: popping)
                    .modifier(place)
                    .moves(with: donut, opening: opening)
                    .zIndex(layout == donut.layout ? layout.swell(of: slot, near: donut.spot) : 0)
                    .transition(arrival(at: canvas.place(layout.position(of: slot)), after: turn, on: canvas))
                    .accessibilityHidden(!isShown)

                if index > 0, layout == donut.full, donut.items[slot.id]?.startsGroup == true {
                    separator(before: slot, in: layout)
                        .opacity(layout == donut.layout && !isTucked ? 1 : 0)
                        .moves(with: donut, opening: opening, rolling: popping)
                        .modifier(OnRing(center: place.center, radius: place.radius, angle: place.angle + layout.steps[ring] / 2))
                        .moves(with: donut, opening: opening)
                }
            }
        }
    }

    /// How the apps make way for the files of a folder, and the other way around: they go all at once, and come one after the other.
    private func arrival(at point: CGPoint, after turn: Double, on canvas: Canvas) -> AnyTransition {
        guard donut.isAnimated else { return .identity }  // the whole donut fades from one to the other
        return .asymmetric(insertion: .scale(scale: 0.3, anchor: canvas.anchor(point)).combined(with: .opacity).animation(.pop.delay(0.05 + turn * 0.15)),
                           removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    /// Where an item is, or where it waits while it's not shown.
    private func place(of slot: DonutLayout.Slot, first: DonutLayout.Slot, in layout: DonutLayout, isShown: Bool, on canvas: Canvas) -> OnRing {
        let roll = donut.full.roll(from: donut.quarter, corner: donut.corner)
        if isShown {
            return OnRing(center: canvas.place(layout.center), radius: layout.radii[slot.ring], angle: slot.angle)
        } else if layout != donut.layout {
            // On the donut wherever that is now, turned as far as it has rolled.
            return OnRing(center: canvas.place(donut.layout.center), radius: donut.layout.radius(of: slot.ring),
                          angle: slot.angle + (donut.isFull ? roll : -roll))
        } else if donut.isFull {
            return OnRing(center: canvas.place(layout.center), radius: layout.radii[slot.ring] * 0.9, angle: slot.angle)
        } else {
            // Stacked up in the corner, behind the first of them.
            return OnRing(center: canvas.place(layout.center), radius: layout.radii[slot.ring] * 0.25, angle: first.angle)
        }
    }

    /// The icon does all the work of showing what's selected, in its own shape: it swells, and its shadow gets deeper.
    private func icon(_ slot: DonutLayout.Slot, in layout: DonutLayout) -> some View {
        let size = layout.metrics.icon
        let item = donut.items[slot.id], badge = donut.badges.current[slot.id]
        let isSelected = donut.selection == .item(slot.id) && layout == donut.layout
        let isPressed = isSelected && donut.isPressed
        let swell = layout == donut.layout ? layout.swell(of: slot, near: donut.spot) : 0
        let scale = 1 + (donut.isAnimated ? swell * Self.magnification : isSelected ? 0.15 : 0)
        return Icon(donut: donut, id: slot.id)
            .frame(width: size, height: size)
            .brightness(isPressed ? -0.2 : 0)
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if let badge {
                        Badge(text: badge, icon: size).transition(.scale(donut.isAnimated ? 0.3 : 1).combined(with: .opacity))
                    }
                }
                .animation(donut.isAnimated ? .pop : .easeOut(duration: 0.15), value: badge)
            }
            .scaleEffect(isPressed ? scale * 0.92 : scale)
            .shadow(color: .black.opacity(isSelected ? 0.35 : 0), radius: isSelected ? 7 : 0, y: isSelected ? 4 : 0)
            .overlay(alignment: .bottom) {
                if item?.isRunning == true {
                    Circle().fill(.primary).frame(width: 4, height: 4).offset(y: size * (0.11 + (scale - 1) / 2) + 2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(item?.name ?? "")
            .accessibilityValue([item?.isRunning == true ? String(localized: "app.open", defaultValue: "Running") : nil, badge].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { donut.choose(.item(slot.id)) }
    }

    /// Cuts the ring where the Dock has a gap.
    private func separator(before slot: DonutLayout.Slot, in layout: DonutLayout) -> some View {
        Rectangle().fill(.primary.opacity(0.18))
            .frame(width: layout.metrics.band - 2, height: 1)
            .rotationEffect(.radians(-slot.angle - layout.steps[slot.ring] / 2))
            .accessibilityHidden(true)
    }

    // MARK: Buttons, arrow and name

    /// The quick actions. They're there in the quarter ring and in the full donut, so they go along when it rolls.
    private func buttons(on canvas: Canvas) -> some View {
        let layout = donut.layout
        let actions = QuickAction.allCases.filter { layout.buttons.angles[$0] != nil }
        return ForEach(Array(actions.enumerated()), id: \.element) { index, action in
            let isSelected = donut.selection == .action(action), isPicked = donut.picked == .action(action)
            let isInCorner = isTucked && !isPicked
            let swell = !isSelected ? 1 : donut.isPressed ? 1.08 : donut.isAnimated ? 1.22 : 1.12
            let size = layout.metrics.button
            let radius = layout.buttons.radius * (isInCorner ? (donut.isFull ? 0.8 : 0.25) : 1)
            let opening = Animation.grow.delay(Double(index) * 0.03)
            Image(systemName: action == donut.wayBack ? "xmark" : action.symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.primary)
                .contentTransition(donut.isAnimated ? .symbolEffect(.replace) : .identity)
                .frame(width: size, height: size)
                .glass(in: .circle)
                .scaleEffect(swell)
                .scaleEffect(isInCorner ? 0.3 : isPicked && isTucked ? 1.5 : 1)
                .opacity(isInCorner ? 0 : 1)
                .moves(with: donut, opening: opening, closing: isPicked ? .pop : .shrink)
                .modifier(OnRing(center: canvas.place(layout.center), radius: radius, angle: layout.buttons.angles[action] ?? 0))
                .moves(with: donut, opening: opening)
                .accessibilityElement()
                .accessibilityLabel(name(of: action))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { donut.choose(.action(action)) }
        }
    }


    private func arrow(on canvas: Canvas) -> some View {
        let isSelected = donut.selection == .arrow
        let inward: Double = switch donut.corner {
        case .bottomLeft: 0
        case .topLeft: 90
        case .topRight: 180
        case .bottomRight: 270
        }
        // It turns with the donut, and ends up pointing back at the corner.
        let halfTurn = donut.isFull ? 180 * donut.corner.inward.dx * donut.corner.inward.dy : 0
        let nudge: CGFloat = isSelected && donut.isAnimated ? 4 : 0
        let isInCorner = isTucked && !donut.isFull
        return Image(systemName: "arrow.up.right")
            .font(.system(size: donut.quarter.metrics.icon * 0.42, weight: .semibold))
            .foregroundStyle(.primary)
            .offset(x: nudge, y: -nudge)
            .scaleEffect(isSelected ? (donut.isPressed ? 1.05 : 1.2) : 1)
            .rotationEffect(.degrees(inward + halfTurn))
            .scaleEffect(isInCorner ? 0.25 : 1)
            .opacity(isTucked && donut.isFull ? 0 : 1)
            .accessibilityElement()
            .accessibilityLabel(donut.isFull ? "Show fewer apps" : "Show the whole Dock")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { donut.choose(.arrow) }
            .position(canvas.place(isInCorner ? .zero : donut.layout.arrow))
            .moves(with: donut, opening: .grow)
    }

    /// Nil for the arrow, which speaks for itself.
    private func name(of target: DonutLayout.Target) -> String? {
        switch target {
        case .arrow: nil
        case .item(let id): donut.items[id]?.name
        case .action(let action): name(of: action)
        }
    }

    private func name(of action: QuickAction) -> String { action == donut.wayBack ? String(localized: "Back to Apps") : action.name }

    /// The name of the selected item, above it like in the Dock. In the top corners there's more room below. It makes way for the menu.
    @ViewBuilder private func label(on canvas: Canvas) -> some View {
        let layout = donut.layout
        if let selection = donut.selection, let name = name(of: selection), let place = layout.position(of: selection) {
            let icon = canvas.place(place)
            let distance = layout.size(of: selection) * 0.65 + 20
            let point = CGPoint(x: icon.x, y: donut.corner.isBottom ? icon.y - distance : icon.y + distance)
            KeptInside(point: point) {
                Text(name.shortened(to: 60))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .glass(in: .capsule)
                    .animation(nil, value: selection)  // it slides from item to item, but has to fit the new name from the start
            }
            .opacity(isTucked || donut.isShowingMenu ? 0 : 1)
            .animation(.shrink, value: donut.isOpen)
            .animation(.easeOut(duration: 0.1), value: donut.isShowingMenu)
            .transition(.scale(0.5, anchor: canvas.anchor(icon)).combined(with: .opacity))
            .zIndex(2)  // over the icons, and it has to be set for the bubble to stay there while it disappears
            .accessibilityHidden(true)
        }
    }
}

/// An app's icon, or a picture of what's in a file, which needn't be square. It's a view of its own so that only this is drawn again
/// when a picture comes in.
private struct Icon: View {
    let donut: Donut
    let id: String

    var body: some View {
        Image(nsImage: donut.icons[id] ?? NSImage()).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
    }
}

/// A badge with the size and colors of the Dock's own. It's only as wide as it has to be.
private struct Badge: View {
    let text: String
    let icon: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: icon * 0.2))
            .tracking(icon * -0.008)
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.white)
            .padding(.horizontal, icon * 0.065)
            .frame(minWidth: icon * 0.39)
            .frame(height: icon * 0.39)
            .background {
                Capsule()
                    .fill(Color(red: 1, green: 0.23, blue: 0.19).opacity(0.94))
                    .shadow(color: .black.opacity(0.33), radius: icon * 0.045, y: icon * 0.018)
            }
    }
}

// MARK: Motion

extension Animation {
    /// Out of the corner.
    static let grow = Animation.spring(duration: 0.38, bounce: 0.24)
    /// Back into it.
    static let shrink = Animation.easeIn(duration: 0.15)
    /// Between the corner and the middle of the donut's place on screen.
    static let roll = Animation.spring(duration: 0.5, bounce: 0.2)
    /// An icon appearing on the rolling donut, or leaping out when it's picked.
    static let pop = Animation.spring(duration: 0.36, bounce: 0.35)
}

private extension View {
    /// Animates a piece of the donut when it opens or closes, and when it rolls out of the corner or back.
    func moves(with donut: Donut, opening: Animation, closing: Animation = .shrink, rolling: Animation = .roll) -> some View {
        animation(donut.isAnimated ? (donut.isOpen ? opening : closing) : nil, value: donut.isOpen)
            .animation(donut.isAnimated ? rolling : nil, value: donut.isFull)
    }
}

// MARK: Shapes and placement

/// The view the donut is drawn on, which has the corner of the screen as one of its own.
private struct Canvas {
    let size: CGSize
    let corner: Corner

    /// From the layout's points, measured from the screen corner with y pointing up.
    func place(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (corner.isLeft ? 0 : size.width) + point.x, y: (corner.isBottom ? size.height : 0) - point.y)
    }

    func anchor(_ point: CGPoint) -> UnitPoint { UnitPoint(x: point.x / size.width, y: point.y / size.height) }
}

/// A ring, or a disc if the band reaches the middle.
private nonisolated struct Ring: Shape {
    var center: CGPoint
    var radius: CGFloat
    var band: CGFloat

    var animatableData: AnimatablePair<CGPoint.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(center.animatableData, AnimatablePair(radius, band)) }
        set {
            center.animatableData = newValue.first
            (radius, band) = (newValue.second.first, newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            .strokedPath(StrokeStyle(lineWidth: band))
    }
}

/// Puts a view on a ring. Animating the angle rather than x and y makes it travel around the ring instead of cutting across.
private struct OnRing: ViewModifier, Animatable {
    var center: CGPoint
    var radius: CGFloat
    var angle: Double

    var animatableData: AnimatablePair<CGPoint.AnimatableData, AnimatablePair<CGFloat, Double>> {
        get { AnimatablePair(center.animatableData, AnimatablePair(radius, angle)) }
        set {
            center.animatableData = newValue.first
            (radius, angle) = (newValue.second.first, newValue.second.second)
        }
    }

    func body(content: Content) -> some View {
        content.position(x: center.x + radius * cos(angle), y: center.y - radius * sin(angle))
    }
}

/// Centres its content on a point, nudged as needed to keep all of it in view.
private struct KeptInside: Layout {
    var point: CGPoint

    var animatableData: CGPoint.AnimatableData {
        get { point.animatableData }
        set { point.animatableData = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(.unspecified), inset = size.width / 2 + 8
            let x = min(max(point.x, inset), bounds.width - inset)
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + point.y), anchor: .center, proposal: .unspecified)
        }
    }
}

// MARK: Glass

extension View {
    /// Liquid Glass on macOS 26 and later, or a frosted material before that. The regular kind of glass is as clear or as tinted as
    /// the user has set it in System Settings. The clear kind looks livelier over a wallpaper, but over a white page it can't be
    /// seen at all.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.25), lineWidth: 1))
        }
    }
}

/// Lets neighbouring pieces of Liquid Glass be drawn together.
private struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}
