import AppKit

/// The logo as a one-colour menu bar icon; it sings when something needs you.
/// Coordinates are those of `assets/AppIcon.png`.
func birdIcon(singing: Bool) -> NSImage {
    let left = 175.0, top = 220.0, height = 550.0
    let width = singing ? 795.0 : 635.0
    let scale = 18 / height
    let image = NSImage(size: NSSize(width: width * scale, height: 18), flipped: true) { _ in
        guard let c = NSGraphicsContext.current?.cgContext else { return false }
        c.scaleBy(x: scale, y: scale)
        c.translateBy(x: -left, y: -top)
        c.setLineCap(.round)
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

        c.setLineWidth(42)
        for (node, bend, end) in [
            (p(260, 275), p(385, 330), p(465, 480)),
            (p(228, 400), p(360, 405), p(500, 490)),
            (p(238, 548), p(345, 520), p(470, 545)),
        ] {
            c.move(to: node)
            c.addQuadCurve(to: end, control: bend)
            c.strokePath()
            c.fillEllipse(in: CGRect(x: node.x - 48, y: node.y - 48, width: 96, height: 96))
        }

        let body = CGMutablePath()
        body.move(to: p(510, 255))
        body.addQuadCurve(to: p(632, 328), control: p(575, 270))
        body.addCurve(to: p(702, 385), control1: p(678, 320), control2: p(702, 350))
        body.addLine(to: p(805, 370))
        body.addLine(to: p(710, 415))
        body.addCurve(to: p(445, 682), control1: p(710, 570), control2: p(600, 675))
        body.addLine(to: p(268, 768))
        body.addLine(to: p(317, 700))
        body.addLine(to: p(232, 692))
        body.addQuadCurve(to: p(405, 578), control: p(315, 655))
        body.addQuadCurve(to: p(568, 370), control: p(505, 475))
        body.addQuadCurve(to: p(510, 255), control: p(578, 325))
        body.closeSubpath()

        // A clear gap keeps the body apart from the branches at 18 points.
        c.setBlendMode(.clear)
        c.setLineWidth(45)
        c.addPath(body)
        c.strokePath()
        c.setBlendMode(.normal)
        c.addPath(body)
        c.fillPath()
        c.setBlendMode(.clear)
        c.fillEllipse(in: CGRect(x: 618, y: 350, width: 60, height: 60))
        c.setBlendMode(.normal)

        if singing {
            c.setLineWidth(40)
            for radius in [65.0, 130.0] {
                c.addArc(center: p(805, 390), radius: radius, startAngle: -0.7, endAngle: 0.7, clockwise: false)
                c.strokePath()
            }
        }
        return true
    }
    image.isTemplate = true
    return image
}
