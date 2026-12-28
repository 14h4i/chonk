import SwiftUI
import ChonkCore

/// Each clean-up group always has the same cat, so people can tell groups apart at a glance.
enum CatCoat {
    case tuxedo, calico, orange, siamese

    fileprivate var fur: Color {
        switch self {
        case .tuxedo: return Color(hex: 0x3A3D50)
        case .calico: return Color(hex: 0xFBF5EC)
        case .orange: return Color(hex: 0xEE9447)
        case .siamese: return Color(hex: 0xEFE0CB)
        }
    }

    fileprivate var marking: Color {
        switch self {
        case .tuxedo: return Color(hex: 0xF6F5F2)
        case .calico: return Color(hex: 0xFFFDF8)
        case .orange: return Color(hex: 0xFFF1DF)
        case .siamese: return Color(hex: 0x54402F)
        }
    }

    fileprivate var eye: Color {
        switch self {
        case .tuxedo: return Color(hex: 0xF0C23C)
        case .calico, .orange: return Color(hex: 0x5C8F3A)
        case .siamese: return Color(hex: 0x4C93CF)
        }
    }
}

extension CleanupGroup {
    var coat: CatCoat {
        switch self {
        case .caches: return .tuxedo
        case .aiTools: return .calico
        case .projects: return .orange
        case .installers: return .siamese
        }
    }
}

// MARK: - Views

/// The face alone, next to a screen title.
struct CatHead: View {
    let coat: CatCoat
    var isAwake = true

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 108, size.height / 98)
            context.translateBy(x: size.width / 2, y: size.height / 2 + 7 * scale)
            context.scaleBy(x: scale, y: scale)
            CatDrawing.head(in: context, coat: coat, isAwake: isAwake)
        }
        .accessibilityHidden(true)
    }
}

/// A cat in a cardboard box. The box flattens and the cat stays.
struct CatInBox: View {
    enum BoxState {
        case sealed, open, flat
    }

    let coat: CatCoat
    let box: BoxState
    var isAwake = true
    /// Rocks the sealed box while its contents are being checked.
    var isSearching = false
    /// Half the width of the box. Everything else is drawn in proportion.
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func height(for size: CGFloat) -> CGFloat { size * 2.5 }
    static func width(for size: CGFloat) -> CGFloat { size * 2.56 }

    var body: some View {
        ZStack(alignment: .bottom) {
            layer { CatDrawing.headInBox(in: $0, coat: coat, isAwake: isAwake) }
                .offset(y: catOffset)
                .opacity(box == .sealed ? 0 : 1)
            layer(CatDrawing.openBox)
                .scaleEffect(x: 1, y: box == .flat ? 0.13 : 1, anchor: .bottom)
                .opacity(box == .sealed ? 0 : 1)
            layer { CatDrawing.paws(in: $0, coat: coat) }
                .offset(y: catOffset)
                .opacity(box == .sealed ? 0 : 1)
            layer(CatDrawing.sealedBox)
                .phaseAnimator(isSearching && !reduceMotion ? [-1.6, 1.6] : [0]) { content, angle in
                    content.rotationEffect(.degrees(angle), anchor: .bottom)
                } animation: { _ in .easeInOut(duration: 1.1) }
                .opacity(box == .sealed ? 1 : 0)
        }
        .frame(width: Self.width(for: size), height: Self.height(for: size))
        .animation(reduceMotion ? nil : .timingCurve(0.5, 0, 0.3, 1, duration: 0.8), value: box)
        .accessibilityHidden(true)
    }

    private var catOffset: CGFloat {
        switch box {
        case .sealed: return size * 0.7
        case .open: return 0
        case .flat: return size * 0.845
        }
    }

    /// Draws with the origin at the middle of the box's bottom edge, one unit being half the box width.
    private func layer(_ draw: @escaping (GraphicsContext) -> Void) -> some View {
        Canvas { context, canvas in
            context.translateBy(x: canvas.width / 2, y: canvas.height)
            context.scaleBy(x: size, y: size)
            draw(context)
        }
    }
}

/// The orange cat asleep on a flattened box, when there is nothing to clean.
struct LoungingCat: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 264, size.height / 148)
            context.translateBy(x: size.width / 2 - 110 * scale, y: size.height - 116 * scale)
            context.scaleBy(x: scale, y: scale)
            CatDrawing.lounging(in: context)
        }
        .aspectRatio(264 / 148, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Drawing

@MainActor
private enum CatDrawing {
    private static let boxHeight: CGFloat = 1.12

    static func head(in context: GraphicsContext, coat: CatCoat, isAwake: Bool) {
        context.fill(outline, with: .color(coat.fur))
        context.drawLayer { layer in
            layer.clip(to: outline)
            switch coat {
            case .calico:
                layer.fill(.oval(-32, -30, 30, 30), with: .color(Color(hex: 0xEC9A4E)))
                layer.fill(.oval(36, -26, 28, 32), with: .color(Color(hex: 0x3A3442)))
            case .siamese:
                for side in [-1.0, 1.0] {
                    layer.fill(.lines([(50 * side, -60), (16 * side, -60), (26 * side, -20), (50 * side, -14)], closed: true), with: .color(coat.marking))
                }
                layer.fill(.oval(0, 16, 27, 25), with: .color(coat.marking))
            case .tuxedo:
                layer.fill(Path { path in
                    path.move(to: CGPoint(x: 0, y: -20))
                    path.curve(-7, 0, -28, 8, -27, 25)
                    path.curve(-24, 44, 24, 44, 27, 25)
                    path.curve(28, 8, 7, 0, 0, -20)
                }, with: .color(coat.marking))
            case .orange:
                layer.fill(.oval(0, 24, 24, 18), with: .color(coat.marking))
                layer.line([
                    [(0, -36), (0, -19)], [(-12, -35), (-9, -21)], [(12, -35), (9, -21)],
                    [(-48, 4), (-34, 7)], [(-47, 15), (-33, 15)], [(48, 4), (34, 7)], [(47, 15), (33, 15)]
                ], Color(hex: 0xC86A24), 4.5)
            }
        }

        let innerEar = Color(hex: coat == .siamese ? 0x7A5D49 : 0xF2A9A4)
        for side in [-1.0, 1.0] {
            context.fill(.lines([(39 * side, -42), (37 * side, -20), (23 * side, -31)], closed: true), with: .color(innerEar))
        }
        for x in [-19.0, 19.0] {
            if isAwake {
                context.fill(.oval(x, 1, 9.5, 9.5), with: .color(coat.eye))
                context.fill(.oval(x, 1, 4.2, 8), with: .color(Color(hex: 0x17131C)))
                context.fill(.oval(x + 2, -3, 2, 2), with: .color(.white))
            } else {
                context.stroke(Path { path in
                    path.move(to: CGPoint(x: x - 8, y: 2))
                    path.addQuadCurve(to: CGPoint(x: x + 8, y: 2), control: CGPoint(x: x, y: 9))
                }, with: .color(Color(hex: coat == .tuxedo ? 0xF0C23C : 0x3A2A22)), style: .round(2.6))
            }
        }

        context.fill(.lines([(-4.5, 13), (4.5, 13), (0, 18)], closed: true), with: .color(Color(hex: 0xE8837F)))
        context.stroke(Path { path in
            for side in [-1.0, 1.0] {
                path.move(to: CGPoint(x: 0, y: 18))
                path.addQuadCurve(to: CGPoint(x: 8 * side, y: 23), control: CGPoint(x: side, y: 24))
            }
        }, with: .color(Color(hex: coat == .siamese ? 0xD9BFA3 : 0x4A3430)), style: .round(2))
        context.line([
            [(-27, 16), (-52, 11)], [(-27, 21), (-51, 23)], [(27, 16), (52, 11)], [(27, 21), (51, 23)]
        ], Color(hex: coat == .tuxedo ? 0x9A9CAE : 0xB39A86), 1.3)
    }

    static func headInBox(in context: GraphicsContext, coat: CatCoat, isAwake: Bool) {
        var context = context
        context.translateBy(x: 0, y: -boxHeight - 27.0 / 62)
        context.scaleBy(x: 1.0 / 62, y: 1.0 / 62)
        head(in: context, coat: coat, isAwake: isAwake)
    }

    static func paws(in context: GraphicsContext, coat: CatCoat) {
        for x: CGFloat in [-0.5, 0.5] {
            context.fill(
                .box(x - 0.15, -boxHeight - 0.09, 0.3, 0.27, radius: 0.13),
                with: .color(coat == .orange ? coat.fur : coat.marking)
            )
            let top: CGFloat = -boxHeight + 0.08, bottom: CGFloat = -boxHeight + 0.14
            let toes: [[(CGFloat, CGFloat)]] = [[(x - 0.05, top), (x - 0.05, bottom)], [(x + 0.05, top), (x + 0.05, bottom)]]
            context.line(toes, Color(hex: coat == .siamese ? 0x2B1F16 : 0xB98F6D), 0.018)
        }
    }

    static func openBox(in context: GraphicsContext) {
        for side: CGFloat in [-1, 1] {
            var flap = Path()
            flap.move(to: CGPoint(x: side, y: -boxHeight))
            flap.addLine(to: CGPoint(x: side * 1.28, y: -boxHeight + 0.26))
            flap.addLine(to: CGPoint(x: side * 1.16, y: -boxHeight + 0.32))
            flap.addLine(to: CGPoint(x: side * 0.96, y: -boxHeight + 0.1))
            flap.closeSubpath()
            context.fill(flap, with: .color(ChonkTheme.boxFlap))
        }
        context.fill(.box(-1, -boxHeight, 2, boxHeight, radius: 0.03), with: .color(ChonkTheme.box))
        context.fill(.box(-1, -boxHeight, 2, 0.1), with: .color(ChonkTheme.boxShade))
        context.fill(.box(-0.13, -boxHeight + 0.1, 0.26, 0.42), with: .color(ChonkTheme.boxTape))
        thisSideUp(in: context)
    }

    static func sealedBox(in context: GraphicsContext) {
        context.fill(.box(-1, -boxHeight, 2, boxHeight, radius: 0.03), with: .color(ChonkTheme.box))
        context.fill(.box(-1, -boxHeight, 2, 0.16, radius: 0.03), with: .color(ChonkTheme.boxFlap))
        context.fill(.box(-0.13, -boxHeight, 0.26, 0.55), with: .color(ChonkTheme.boxTape))
        thisSideUp(in: context)
    }

    static func lounging(in context: GraphicsContext) {
        let fur = CatCoat.orange.fur, stripe = Color(hex: 0xC86A24)
        context.fill(.lines([(-6, 100), (226, 100), (240, 108), (-20, 108)], closed: true), with: .color(ChonkTheme.boxFlap))
        context.fill(.box(-20, 108, 260, 7), with: .color(ChonkTheme.boxShade))
        context.stroke(Path { path in
            path.move(to: CGPoint(x: 176, y: 86))
            path.curve(216, 84, 220, 42, 200, 24)
            path.curve(194, 18, 188, 22, 190, 28)
        }, with: .color(fur), style: .round(15))

        let body = Path { path in
            path.move(to: CGPoint(x: 52, y: 100))
            path.curve(36, 58, 50, 12, 104, 6)
            path.curve(162, 0, 200, 38, 200, 82)
            path.curve(200, 94, 196, 100, 186, 100)
            path.closeSubpath()
        }
        context.fill(body, with: .color(fur))
        context.drawLayer { layer in
            layer.clip(to: body)
            layer.stroke(Path { path in
                let stripes: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                    (124, -2, 118, 22, 126, 42), (148, 0, 142, 26, 150, 50),
                    (172, 12, 164, 36, 170, 60), (194, 34, 182, 52, 186, 72)
                ]
                for (x, y, controlX, controlY, endX, endY) in stripes {
                    path.move(to: CGPoint(x: x, y: y))
                    path.addQuadCurve(to: CGPoint(x: endX, y: endY), control: CGPoint(x: controlX, y: controlY))
                }
            }, with: .color(stripe), style: .round(7))
            layer.fill(.oval(72, 76, 22, 30), with: .color(CatCoat.orange.marking))
        }
        context.stroke(Path { path in
            path.move(to: CGPoint(x: 146, y: 100))
            path.curve(144, 76, 174, 70, 190, 84)
        }, with: .color(stripe), style: .round(2.5))
        context.stroke(Path { path in
            path.move(to: CGPoint(x: 96, y: 88))
            path.curve(84, 95, 72, 95, 52, 95)
        }, with: .color(fur), style: .round(17))
        context.line([[(56, 95), (50, 95)]], CatCoat.orange.marking, 15)

        var face = context
        face.translateBy(x: 74, y: 20)
        face.scaleBy(x: 0.86, y: 0.86)
        head(in: face, coat: .orange, isAwake: false)
    }

    private static func thisSideUp(in context: GraphicsContext) {
        let bottom: CGFloat = -boxHeight * 0.16
        let top = bottom - 0.26, wing = bottom - 0.16
        for x: CGFloat in [0.52, 0.78] {
            context.line([[(x, bottom), (x, top)], [(x - 0.09, wing), (x, top), (x + 0.09, wing)]], ChonkTheme.boxShade, 0.047)
        }
    }

    fileprivate static let outline = Path { path in
        path.move(to: CGPoint(x: -45, y: 6))
        path.curve(-47, -8, -46, -22, -44, -47)
        path.curve(-43, -53, -38, -54, -34, -50)
        path.addLine(to: CGPoint(x: -17, y: -34))
        path.curve(-6, -37, 6, -37, 17, -34)
        path.addLine(to: CGPoint(x: 34, y: -50))
        path.curve(38, -54, 43, -53, 44, -47)
        path.curve(46, -22, 47, -8, 45, 6)
        path.curve(43, 29, 23, 39, 0, 39)
        path.curve(-23, 39, -43, 29, -45, 6)
        path.closeSubpath()
    }
}

// MARK: - Menu bar

extension CatHead {
    /// The face as a single-colour image that macOS tints for the menu bar.
    /// The dot shows that an app is using the microphone or camera.
    static func menuBarImage(showsDot: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 17), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: 9, y: 9.7)
            context.scaleBy(x: 0.175, y: 0.175)
            context.addPath(CatDrawing.outline.cgPath)
            context.fillPath()

            context.setBlendMode(.clear)
            for side in [CGFloat(-1), 1] {
                context.fillEllipse(in: CGRect(x: side * 19 - 7.5, y: -9, width: 15, height: 19))
            }
            context.addLines(between: [CGPoint(x: -7, y: 14), CGPoint(x: 7, y: 14), CGPoint(x: 0, y: 23)])
            context.fillPath()
            context.restoreGState()

            if showsDot {
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(x: 10.4, y: 9.4, width: 7.6, height: 7.6))
                context.setBlendMode(.normal)
                context.fillEllipse(in: CGRect(x: 11.7, y: 10.7, width: 5, height: 5))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Helpers

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double(hex >> 16 & 0xFF) / 255,
            green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

private extension StrokeStyle {
    static func round(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }
}

private extension Path {
    static func oval(_ x: CGFloat, _ y: CGFloat, _ radiusX: CGFloat, _ radiusY: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radiusX, y: y - radiusY, width: radiusX * 2, height: radiusY * 2))
    }

    static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat = 0) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
    }

    static func lines(_ points: [(CGFloat, CGFloat)], closed: Bool = false) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            if closed { path.closeSubpath() }
        }
    }

    mutating func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
    }
}

private extension GraphicsContext {
    func line(_ segments: [[(CGFloat, CGFloat)]], _ color: Color, _ width: CGFloat) {
        var path = Path()
        for segment in segments { path.addPath(.lines(segment)) }
        stroke(path, with: .color(color), style: .round(width))
    }
}
