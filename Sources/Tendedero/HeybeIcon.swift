import CoreGraphics

/// The saddlebag that gives the app its name, seen from the side: a large
/// pouch in front, the other behind it, joined by the cloth over the back.
/// The menu bar, Settings and the app icon all draw this one shape.
enum HeybeIcon {
    /// Fits a 100 × 100 square with the origin at the bottom left.
    static let filled: CGPath = shape(detailed: true)
    /// The same bag, empty: shown while nothing is being collected.
    static let outline: CGPath = {
        let bag = shape(detailed: false)
        return bag.intersection(bag.copy(strokingWithWidth: 15, lineCap: .round, lineJoin: .round, miterLimit: 1))
    }()

    /// The empty bag with a pause sign: shown while capture is paused.
    static let paused: CGPath = [CGFloat(19), 34].reduce(outline) {
        $0.union(CGPath(rect: CGRect(x: $1, y: 25, width: 9, height: 23), transform: nil))
    }

    private static let gap: CGFloat = 7

    private static func shape(detailed: Bool) -> CGPath {
        let front = pouch(CGRect(x: 4, y: 12, width: 54, height: 48))
        let back = pouch(CGRect(x: 56, y: 24, width: 40, height: 36))
        let spine = CGMutablePath()
        spine.move(to: CGPoint(x: 18, y: 56))
        spine.addCurve(to: CGPoint(x: 42, y: 80), control1: CGPoint(x: 18, y: 73), control2: CGPoint(x: 26, y: 80))
        spine.addLine(to: CGPoint(x: 62, y: 80))
        spine.addCurve(to: CGPoint(x: 84, y: 56), control1: CGPoint(x: 77, y: 80), control2: CGPoint(x: 84, y: 73))
        let cloth = spine.copy(strokingWithWidth: 14, lineCap: .butt, lineJoin: .round, miterLimit: 1)
        let halo = front.union(front.copy(strokingWithWidth: gap * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
        var bag = back.subtracting(halo).union(cloth).union(front)
        guard detailed else { return bag }
        let flap = CGMutablePath()
        flap.move(to: CGPoint(x: -2, y: 44))
        flap.addQuadCurve(to: CGPoint(x: 64, y: 44), control: CGPoint(x: 31, y: 18))
        bag = bag.subtracting(flap.copy(strokingWithWidth: gap, lineCap: .butt, lineJoin: .round, miterLimit: 1).intersection(front))
        let clasp = CGMutablePath()
        clasp.addLines(between: [CGPoint(x: 31, y: 53), CGPoint(x: 39, y: 45), CGPoint(x: 31, y: 37), CGPoint(x: 23, y: 45)])
        clasp.closeSubpath()
        return bag.subtracting(clasp)
    }

    /// Straight at the opening, rounded where the load hangs.
    private static func pouch(_ box: CGRect) -> CGPath {
        let path = CGMutablePath(), curve = box.width * 0.3, lip = box.width * 0.08
        path.move(to: CGPoint(x: box.minX + lip, y: box.maxY))
        path.addLine(to: CGPoint(x: box.maxX - lip, y: box.maxY))
        path.addLine(to: CGPoint(x: box.maxX, y: box.minY + curve))
        path.addQuadCurve(to: CGPoint(x: box.maxX - curve, y: box.minY), control: CGPoint(x: box.maxX, y: box.minY))
        path.addLine(to: CGPoint(x: box.minX + curve, y: box.minY))
        path.addQuadCurve(to: CGPoint(x: box.minX, y: box.minY + curve), control: CGPoint(x: box.minX, y: box.minY))
        path.closeSubpath()
        return path
    }
}
