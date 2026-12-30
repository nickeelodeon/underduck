import AppKit

/// The duck from the app icon as a one-colour menu bar image. macOS tints it to match the bar.
enum MenuIcon {
    static let duck: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            // Same coordinates as the duck in assets/icon.svg.
            let t = NSAffineTransform()
            t.translateX(by: -4.7, yBy: -3.6); t.scale(by: 0.25)
            NSGraphicsContext.current?.saveGraphicsState()
            t.concat()
            NSColor.black.set()
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
            let body = NSBezierPath()
            body.move(to: p(22, 54))
            body.curve(to: p(43, 52), controlPoint1: p(30, 60), controlPoint2: p(37, 58))
            body.curve(to: p(36, 36), controlPoint1: p(38, 46), controlPoint2: p(36, 41))
            body.curve(to: p(54, 18), controlPoint1: p(36, 25), controlPoint2: p(44, 18))
            body.curve(to: p(72, 34), controlPoint1: p(64, 18), controlPoint2: p(71, 25))
            body.curve(to: p(65, 50), controlPoint1: p(72, 41), controlPoint2: p(69, 46))
            body.curve(to: p(77, 69), controlPoint1: p(74, 54), controlPoint2: p(79, 60))
            body.line(to: p(26, 69))
            body.curve(to: p(22, 54), controlPoint1: p(23, 65), controlPoint2: p(21, 60))
            body.close()
            body.appendOval(in: NSRect(x: 55.5, y: 27.5, width: 9, height: 9))
            body.windingRule = .evenOdd
            body.fill()
            let beak = NSBezierPath()
            beak.move(to: p(74.5, 29.5))
            beak.curve(to: p(89, 36), controlPoint1: p(80, 29.5), controlPoint2: p(86, 32))
            beak.curve(to: p(74, 41.5), controlPoint1: p(85, 41), controlPoint2: p(79, 42))
            beak.close(); beak.fill()
            let water = NSBezierPath()
            water.lineWidth = 6; water.lineCapStyle = .round
            water.move(to: p(23, 79)); water.line(to: p(85, 79)); water.stroke()
            NSGraphicsContext.current?.restoreGraphicsState()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
