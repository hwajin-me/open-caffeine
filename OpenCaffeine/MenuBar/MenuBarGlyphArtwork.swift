import CoreGraphics

/// The shapes that make up one menu-bar icon, as plain paths on an 18 × 18 canvas
/// (top-left origin). The status item and the Settings picker both draw these.
///
/// The outlines of a style are the same in both states; waking up only adds to
/// them, so the icon never shifts or changes width. Outer edges sit on whole
/// points to stay sharp on 1x displays.
struct MenuBarGlyphArtwork {
    struct Stroke {
        let path: CGPath
        let width: CGFloat
    }

    static let side: CGFloat = 18

    private(set) var fills: [CGPath] = []
    private(set) var strokes: [Stroke] = []

    init(_ icon: MenuBarIcon) {
        switch icon.style {
        case .macBook: addMacBook(isAwake: icon.isAwake)
        case .outlineMug: addOutlineMug(isAwake: icon.isAwake)
        case .outlineToGo: addOutlineToGo(isAwake: icon.isAwake)
        case .outlineSaucer: addOutlineSaucer(isAwake: icon.isAwake)
        case .dot: addDot(isAwake: icon.isAwake)
        case .coffeeType1: addSolidMug(isAwake: icon.isAwake)
        case .coffeeType2: addSolidToGo(isAwake: icon.isAwake)
        case .coffeeType3: addSolidSaucer(isAwake: icon.isAwake)
        case .sunrise: addSunrise(isAwake: icon.isAwake)
        }
    }

    /// Draws in the context's current fill and stroke colors.
    func draw(in context: CGContext) {
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for fill in fills {
            context.addPath(fill)
            context.fillPath()
        }
        for stroke in strokes {
            context.setLineWidth(stroke.width)
            context.addPath(stroke.path)
            context.strokePath()
        }
    }

    // MARK: Hollow when idle, filled when awake

    private mutating func addMacBook(isAwake: Bool) {
        let screen = CGPath(
            roundedRect: CGRect(x: 2.75, y: 3.75, width: 12.5, height: 9.5),
            cornerWidth: 1.5, cornerHeight: 1.5, transform: nil
        )
        strokes.append(Stroke(path: screen, width: Self.outline))
        fills.append(CGPath(
            roundedRect: CGRect(x: 0, y: 13, width: 18, height: 2), cornerWidth: 1, cornerHeight: 1, transform: nil
        ))
        if isAwake { fills.append(screen) }
    }

    private mutating func addDot(isAwake: Bool) {
        let ring = CGPath(ellipseIn: CGRect(x: 4.75, y: 4.75, width: 8.5, height: 8.5), transform: nil)
        strokes.append(Stroke(path: ring, width: Self.outline))
        if isAwake { fills.append(ring) }
    }

    private mutating func addOutlineMug(isAwake: Bool) {
        let cup = CGMutablePath()
        cup.move(to: CGPoint(x: 2.75, y: 6.75))
        cup.addLine(to: CGPoint(x: 12.25, y: 6.75))
        cup.addLine(to: CGPoint(x: 12.25, y: 11.75))
        cup.addQuadCurve(to: CGPoint(x: 8.75, y: 15.25), control: CGPoint(x: 12.25, y: 15.25))
        cup.addLine(to: CGPoint(x: 6.25, y: 15.25))
        cup.addQuadCurve(to: CGPoint(x: 2.75, y: 11.75), control: CGPoint(x: 2.75, y: 15.25))
        cup.closeSubpath()
        addOutlineCup(cup, isAwake: isAwake)
        addHandle(atX: 12.25, top: 8.25, bottom: 12.25, reach: 4.6)
        addSteam(atX: [5.5, 9.5], top: 1.5, bottom: 4.25)
    }

    private mutating func addOutlineSaucer(isAwake: Bool) {
        let cup = CGMutablePath()
        cup.move(to: CGPoint(x: 3.75, y: 5.75))
        cup.addLine(to: CGPoint(x: 12.25, y: 5.75))
        cup.addLine(to: CGPoint(x: 12.25, y: 8))
        cup.addQuadCurve(to: CGPoint(x: 8, y: 12.25), control: CGPoint(x: 12.25, y: 12.25))
        cup.addQuadCurve(to: CGPoint(x: 3.75, y: 8), control: CGPoint(x: 3.75, y: 12.25))
        cup.closeSubpath()
        addOutlineCup(cup, isAwake: isAwake)
        addHandle(atX: 12.25, top: 6.75, bottom: 9.75, reach: 4)
        addSteam(atX: [6.25, 9.75], top: 1, bottom: 3.25)
        strokes.append(Stroke(path: Self.line(from: CGPoint(x: 2.75, y: 15.25), to: CGPoint(x: 14.25, y: 15.25)),
                              width: Self.outline))
    }

    private mutating func addOutlineToGo(isAwake: Bool) {
        let cup = CGMutablePath()
        cup.move(to: CGPoint(x: 4.75, y: 5.75))
        cup.addLine(to: CGPoint(x: 13.25, y: 5.75))
        cup.addLine(to: CGPoint(x: 12.25, y: 16.25))
        cup.addLine(to: CGPoint(x: 5.75, y: 16.25))
        cup.closeSubpath()
        addOutlineCup(cup, isAwake: isAwake)

        strokes.append(Stroke(path: Self.line(from: CGPoint(x: 3.75, y: 5.75), to: CGPoint(x: 14.25, y: 5.75)),
                              width: Self.outline))
        let lid = CGMutablePath()
        lid.move(to: CGPoint(x: 5, y: 5.5))
        lid.addLine(to: CGPoint(x: 5.75, y: 2.75))
        lid.addLine(to: CGPoint(x: 12.25, y: 2.75))
        lid.addLine(to: CGPoint(x: 13, y: 5.5))
        strokes.append(Stroke(path: lid, width: Self.outline))
    }

    /// The app icon's cup with the sun rising above it: hollow when idle; when awake
    /// both fill and the sun sends out its rays.
    private mutating func addSunrise(isAwake: Bool) {
        let rim: CGFloat = 9.75
        let sunCenter = CGPoint(x: 7.5, y: 7.5)
        let sunRadius: CGFloat = 2.75  // outer edges on whole points: 4, 11 and 4
        let sun = CGMutablePath()
        sun.move(to: CGPoint(x: sunCenter.x - sunRadius, y: sunCenter.y))
        sun.addArc(center: sunCenter, radius: sunRadius, startAngle: .pi, endAngle: 0, clockwise: false)
        sun.closeSubpath()
        strokes.append(Stroke(path: sun, width: Self.outline))

        let cup = CGMutablePath()
        cup.move(to: CGPoint(x: 2.75, y: rim))
        cup.addLine(to: CGPoint(x: 12.25, y: rim))
        cup.addLine(to: CGPoint(x: 12.25, y: 11.75))
        cup.addQuadCurve(to: CGPoint(x: 8.75, y: 15.25), control: CGPoint(x: 12.25, y: 15.25))
        cup.addLine(to: CGPoint(x: 6.25, y: 15.25))
        cup.addQuadCurve(to: CGPoint(x: 2.75, y: 11.75), control: CGPoint(x: 2.75, y: 15.25))
        cup.closeSubpath()
        addOutlineCup(cup, isAwake: isAwake)
        addHandle(atX: 12.25, top: 11.25, bottom: 13.75, reach: 4.4)

        guard isAwake else { return }
        fills.append(sun)
        let rays = CGMutablePath()
        for degrees in [-135.0, -90.0, -45.0] {
            let angle = CGFloat(degrees) * .pi / 180
            rays.move(to: CGPoint(x: sunCenter.x + 4.5 * cos(angle), y: sunCenter.y + 4.5 * sin(angle)))
            rays.addLine(to: CGPoint(x: sunCenter.x + 5.875 * cos(angle), y: sunCenter.y + 5.875 * sin(angle)))
        }
        strokes.append(Stroke(path: rays, width: 1.25))
    }

    private static let outline: CGFloat = 1.5

    private mutating func addOutlineCup(_ cup: CGPath, isAwake: Bool) {
        strokes.append(Stroke(path: cup, width: Self.outline))
        if isAwake { fills.append(cup) }
    }

    private mutating func addHandle(atX originX: CGFloat, top: CGFloat, bottom: CGFloat, reach: CGFloat) {
        let handle = CGMutablePath()
        handle.move(to: CGPoint(x: originX, y: top))
        handle.addLine(to: CGPoint(x: originX + reach * 0.35, y: top))
        handle.addQuadCurve(to: CGPoint(x: originX + reach * 0.35, y: bottom),
                            control: CGPoint(x: originX + reach, y: (top + bottom) / 2))
        handle.addLine(to: CGPoint(x: originX, y: bottom))
        strokes.append(Stroke(path: handle, width: Self.outline))
    }

    private mutating func addSteam(atX positions: [CGFloat], top: CGFloat, bottom: CGFloat) {
        let steam = CGMutablePath()
        for originX in positions {
            steam.move(to: CGPoint(x: originX, y: bottom))
            steam.addQuadCurve(to: CGPoint(x: originX, y: top), control: CGPoint(x: originX - 1, y: (top + bottom) / 2))
        }
        strokes.append(Stroke(path: steam, width: 1.25))
    }

    private static func line(from start: CGPoint, to end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }
}

// MARK: - Solid cups: steam rises when awake

/// The original coffee icons, unchanged while awake. They are already filled, so
/// the steam is what tells the two states apart.
private extension MenuBarGlyphArtwork {
    /// They were drawn on a 20 × 20 grid, zoomed 1.18× into the 18 pt canvas.
    static let gridScale: CGFloat = side * 1.18 / 20
    static let gridOffset: CGFloat = (side - side * 1.18) / 2

    static func point(_ unitX: CGFloat, _ unitY: CGFloat) -> CGPoint {
        CGPoint(x: unitX * gridScale + gridOffset, y: unitY * gridScale + gridOffset)
    }

    static func bar(_ rect: CGRect) -> CGPath {
        let radius = rect.height / 2 * gridScale
        let size = CGSize(width: rect.width * gridScale, height: rect.height * gridScale)
        return CGPath(
            roundedRect: CGRect(origin: point(rect.minX, rect.minY), size: size),
            cornerWidth: radius, cornerHeight: radius, transform: nil
        )
    }

    mutating func addGridStroke(_ path: CGPath, width: CGFloat) {
        strokes.append(Stroke(path: path, width: width * Self.gridScale))
    }

    mutating func addGridSteam(_ columns: [CGFloat], bottom: CGFloat, top: CGFloat, bend: CGFloat, width: CGFloat) {
        let steam = CGMutablePath()
        for column in columns {
            steam.move(to: Self.point(column, bottom))
            steam.addQuadCurve(to: Self.point(column, top), control: Self.point(column - bend, (top + bottom) / 2))
        }
        addGridStroke(steam, width: width)
    }

    mutating func addSolidMug(isAwake: Bool) {
        let body = CGMutablePath()
        body.move(to: Self.point(3.6, 7.4))
        body.addLine(to: Self.point(12.4, 7.4))
        body.addLine(to: Self.point(12.4, 12.0))
        body.addQuadCurve(to: Self.point(8.0, 16.4), control: Self.point(12.4, 16.4))
        body.addQuadCurve(to: Self.point(3.6, 12.0), control: Self.point(3.6, 16.4))
        body.closeSubpath()
        fills.append(body)

        let handle = CGMutablePath()
        handle.move(to: Self.point(12.4, 8.6))
        handle.addLine(to: Self.point(14.3, 8.6))
        handle.addQuadCurve(to: Self.point(14.3, 13.2), control: Self.point(16.9, 10.9))
        handle.addLine(to: Self.point(12.4, 13.2))
        addGridStroke(handle, width: 1.5)

        if isAwake { addGridSteam([5.6, 8.0, 10.4], bottom: 5.4, top: 3.4, bend: 1, width: 1.4) }
    }

    mutating func addSolidToGo(isAwake: Bool) {
        let lid = CGMutablePath()
        lid.move(to: Self.point(5, 7.2))
        lid.addLine(to: Self.point(15, 7.2))
        lid.addLine(to: Self.point(14.5, 8.9))
        lid.addLine(to: Self.point(5.5, 8.9))
        lid.closeSubpath()
        fills.append(lid)

        let body = CGMutablePath()
        body.move(to: Self.point(6, 9.4))
        body.addLine(to: Self.point(14, 9.4))
        body.addLine(to: Self.point(13, 16.5))
        body.addQuadCurve(to: Self.point(12.1, 17.3), control: Self.point(13, 17.3))
        body.addLine(to: Self.point(7.9, 17.3))
        body.addQuadCurve(to: Self.point(7, 16.5), control: Self.point(7, 17.3))
        body.closeSubpath()
        fills.append(body)
        fills.append(Self.bar(CGRect(x: 8.4, y: 4.6, width: 3.2, height: 1.8)))

        if isAwake { addGridSteam([7.4, 12.6], bottom: 3.6, top: 2.0, bend: 0.8, width: 1.3) }
    }

    mutating func addSolidSaucer(isAwake: Bool) {
        let cup = CGMutablePath()
        cup.move(to: Self.point(4.4, 7.2))
        cup.addLine(to: Self.point(12.0, 7.2))
        cup.addLine(to: Self.point(12.0, 10.0))
        cup.addQuadCurve(to: Self.point(8.2, 13.8), control: Self.point(12.0, 13.8))
        cup.addQuadCurve(to: Self.point(4.4, 10.0), control: Self.point(4.4, 13.8))
        cup.closeSubpath()
        fills.append(cup)
        fills.append(Self.bar(CGRect(x: 3.2, y: 15.0, width: 12.6, height: 1.5)))

        let handle = CGMutablePath()
        handle.move(to: Self.point(12.0, 8.2))
        handle.addLine(to: Self.point(13.7, 8.2))
        handle.addQuadCurve(to: Self.point(13.7, 11.8), control: Self.point(16.0, 10.0))
        handle.addLine(to: Self.point(12.0, 11.8))
        addGridStroke(handle, width: 1.4)

        if isAwake { addGridSteam([6.6, 9.4], bottom: 5.6, top: 3.6, bend: 0.9, width: 1.3) }
    }
}
