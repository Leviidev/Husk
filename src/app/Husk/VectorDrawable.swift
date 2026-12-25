// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import CoreGraphics

/// A vector drawable -- a `<vector>` under res/drawable -- read from its compiled form and drawn with Core Graphics.
///
/// An adaptive icon is two drawables, and more and more both are vectors: an app whose minimum is Android 8 has no
/// older launcher to please with bitmaps, and Android Studio's icon tool draws its foreground as a vector anyway.
/// Husk used to skip a layer that was not a picture, so such an app was left with no icon at all. This reads what
/// Android's VectorDrawable reads -- paths in SVG path syntax, fills, strokes, gradients, groups with their
/// transforms, clip paths -- and draws it the same way.
///
/// Left out: path trimming (`trimPathStart` and friends), which animators use and icons next to never do; colours a
/// theme would supply (`?attr/...`), which draw as no colour at all; and the other kinds of XML drawable (shapes,
/// layer lists, selectors), which still draw nothing.
struct VectorDrawable {
    enum Node {
        /// A `<group>`: its transform, then what it holds.
        case group(transform: CGAffineTransform, children: [Node])
        case path(Shape)
        /// A `<clip-path>`: what follows it in the same group is clipped to this.
        case clip(path: CGPath, evenOdd: Bool)
    }

    struct Tint {
        let color: Color
        /// Android's default for a vector is `src_in`: the tint's colour wherever the shape drew anything.
        let mode: CGBlendMode
    }

    struct Shape {
        let data: CGPath
        /// nil for a path that is only stroked.
        let fill: Paint?
        let fillEvenOdd: Bool
        /// nil for a path that is only filled.
        let stroke: Stroke?
        /// The vector's own `android:tint` and `android:tintMode`. nil for none.
        let tint: Tint?
    }

    struct Stroke {
        let paint: Paint
        /// In the vector's own units. 0 is Android's hairline: one pixel, however far the drawable is scaled.
        let width: CGFloat
        let cap: CGLineCap
        let join: CGLineJoin
        let miter: CGFloat
    }

    enum Paint {
        case solid(Color)
        case gradient(Gradient)
    }

    struct Gradient {
        enum Kind { case linear, radial, sweep }
        enum Tile { case clamp, `repeat`, mirror }

        let kind: Kind
        /// Where a linear gradient starts; the centre of the other two kinds.
        let from: CGPoint
        /// Where a linear gradient ends.
        let to: CGPoint
        /// How far a radial gradient reaches.
        let radius: CGFloat
        let tile: Tile
        /// The colours, and where each one sits, from 0 to 1 along the gradient.
        let stops: [(at: CGFloat, color: Color)]
    }

    /// A colour as Android writes it: 0xAARRGGBB.
    struct Color {
        var red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

        init(_ argb: UInt32) {
            red = CGFloat((argb >> 16) & 0xFF) / 255
            green = CGFloat((argb >> 8) & 0xFF) / 255
            blue = CGFloat(argb & 0xFF) / 255
            alpha = CGFloat((argb >> 24) & 0xFF) / 255
        }

        init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

        /// The same colour, less opaque: `fillAlpha`, `strokeAlpha`.
        func fading(by factor: CGFloat) -> Color {
            var faded = self
            faded.alpha = min(max(alpha * factor, 0), 1)
            return faded
        }

        /// This colour, then `other` at `part` of the way from one to the other.
        func mixed(with other: Color, at part: CGFloat) -> Color {
            Color(red: red + (other.red - red) * part, green: green + (other.green - green) * part,
                  blue: blue + (other.blue - blue) * part, alpha: alpha + (other.alpha - alpha) * part)
        }
    }

    /// The coordinates its paths are written in. Wherever the drawable is drawn, they are scaled to fill it, each
    /// axis on its own -- which is what Android does.
    let viewport: CGSize
    let root: Node
    /// `android:alpha` on the vector. It is already multiplied into every colour, so drawing needs no state
    /// of the context but what it comes with.
    let alpha: CGFloat

    /// nil unless the file is a vector drawable. `resources` is what it may point at outside itself.
    init?(_ xml: Data, resources: VectorDrawable.Resources = .none) {
        let flat = ApkMetadata.elements(xml)
        guard !flat.isEmpty else { return nil }
        let top = XmlNode.tree(flat)
        // An animated vector holds the picture it animates: that one, as it stands.
        let vector = top.name == "animated-vector" ? top.children.first { $0.name == "vector" } : top
        guard let vector, vector.name == "vector" else { return nil }

        let tags = Attributes(vector.element, resources)
        let width = tags.float("viewportWidth") ?? tags.float("width") ?? 0
        let height = tags.float("viewportHeight") ?? tags.float("height") ?? 0
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        viewport = CGSize(width: width, height: height)
        alpha = tags.float("alpha") ?? 1
        let nodes = VectorReader(resources: resources).nodes(vector.children, tint: tags.tint())
        root = .group(transform: .identity, children: alpha < 1 ? Self.faded(nodes, by: alpha) : nodes)
    }

    // MARK: - Drawing

    /// Draw it filling `rect`.
    func draw(_ ctx: CGContext, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / viewport.width, y: rect.height / viewport.height)
        draw(root, ctx)
        ctx.restoreGState()
    }

    /// Every colour in `nodes` made less opaque.
    private static func faded(_ nodes: [Node], by factor: CGFloat) -> [Node] {
        func fadedPaint(_ paint: Paint?) -> Paint? {
            switch paint {
            case .solid(let color): return .solid(color.fading(by: factor))
            case .gradient(let g):
                return .gradient(Gradient(kind: g.kind, from: g.from, to: g.to, radius: g.radius, tile: g.tile,
                                          stops: g.stops.map { (at: $0.at, color: $0.color.fading(by: factor)) }))
            case nil: return nil
            }
        }
        return nodes.map { node in
            switch node {
            case .group(let transform, let children):
                return .group(transform: transform, children: faded(children, by: factor))
            case .path(let shape):
                return .path(Shape(data: shape.data, fill: fadedPaint(shape.fill), fillEvenOdd: shape.fillEvenOdd,
                                   stroke: shape.stroke.map { Stroke(paint: fadedPaint($0.paint) ?? $0.paint, width: $0.width,
                                                                     cap: $0.cap, join: $0.join, miter: $0.miter) },
                                   tint: shape.tint.map { Tint(color: $0.color.fading(by: factor), mode: $0.mode) }))
            case .clip:
                return node
            }
        }
    }

    private func draw(_ node: Node, _ ctx: CGContext) {
        switch node {
        case .group(let transform, let children):
            ctx.saveGState()
            ctx.concatenate(transform)
            // Each clip-path in a group clips what follows it, and the ones before it still count: so after one
            // is met, the state is taken back to the group's own and every clip so far is applied afresh.
            var clips: [Node] = []
            ctx.saveGState()
            for child in children {
                if case .clip = child {
                    clips.append(child)
                    ctx.restoreGState()
                    ctx.saveGState()
                    for clip in clips {
                        if case .clip(let path, let evenOdd) = clip {
                            ctx.beginPath()
                            ctx.addPath(path)
                            ctx.clip(using: evenOdd ? .evenOdd : .winding)
                        }
                    }
                } else {
                    draw(child, ctx)
                }
            }
            ctx.restoreGState()
            ctx.restoreGState()
        case .path(let shape):
            draw(shape, ctx)
        case .clip:
            break       // Only means something among its siblings, where the group reads it.
        }
    }

    private func draw(_ shape: Shape, _ ctx: CGContext) {
        let rule: CGPathFillRule = shape.fillEvenOdd ? .evenOdd : .winding
        if let fill = shape.fill {
            tinted(ctx, to: shape.data, rule: rule, tint: shape.tint) {
                switch fill {
                case .solid(let color):
                    ctx.setFillColor(color.cg)
                    ctx.beginPath()
                    ctx.addPath(shape.data)
                    ctx.fillPath(using: rule)
                case .gradient(let gradient):
                    ctx.saveGState()
                    ctx.beginPath()
                    ctx.addPath(shape.data)
                    ctx.clip(using: rule)
                    gradient.draw(ctx, over: shape.data.boundingBox)
                    ctx.restoreGState()
                }
            }
        }
        guard let stroke = shape.stroke else { return }
        // A stroke's pixels lie outside the path too, so its tint is clipped to the outline of the stroke.
        let outline = stroke.outline(of: shape.data, in: ctx)
        tinted(ctx, to: outline, rule: .winding, tint: shape.tint) {
            stroke.set(on: ctx)
            switch stroke.paint {
            case .solid(let color):
                ctx.setStrokeColor(color.cg)
                ctx.beginPath()
                ctx.addPath(shape.data)
                ctx.strokePath()
            case .gradient(let gradient):
                ctx.saveGState()
                ctx.beginPath()
                ctx.addPath(outline)
                ctx.clip(using: .winding)
                gradient.draw(ctx, over: outline.boundingBox)
                ctx.restoreGState()
            }
        }
    }

    /// Draw what `inside` draws, with `tint` blended into exactly the pixels it covers inside `region` -- not
    /// into what shows through them from underneath, which is why they are drawn in a layer of their own.
    private func tinted(_ ctx: CGContext, to region: CGPath, rule: CGPathFillRule, tint: Tint?,
                        inside: () -> Void) {
        guard let tint else { inside(); return }
        ctx.saveGState()
        ctx.beginPath()
        ctx.addPath(region)
        ctx.clip(using: rule)
        ctx.beginPath()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        inside()
        ctx.setBlendMode(tint.mode)
        ctx.setFillColor(tint.color.cg)
        ctx.fill(region.boundingBox)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

extension VectorDrawable.Stroke {
    /// The line's width, ends and joins, set on the context for stroking.
    func set(on ctx: CGContext) {
        ctx.setLineWidth(width > 0 ? width : Self.hairline(in: ctx))
        ctx.setLineCap(cap)
        ctx.setLineJoin(join)
        ctx.setMiterLimit(miter)
    }

    /// The path that encloses what stroking `path` with this stroke would cover.
    func outline(of path: CGPath, in ctx: CGContext) -> CGPath {
        ctx.saveGState()
        set(on: ctx)
        ctx.beginPath()
        ctx.addPath(path)
        ctx.replacePathWithStrokedPath()
        let outline = ctx.path ?? CGMutablePath()
        // The current path is not part of the state a save keeps, so it is cleared by hand.
        ctx.beginPath()
        ctx.restoreGState()
        return outline
    }

    /// One device pixel, in the units the context is drawing in.
    private static func hairline(in ctx: CGContext) -> CGFloat {
        let scale = min(abs(ctx.ctm.a), abs(ctx.ctm.d))
        return scale > 0 ? 1 / scale : 0
    }
}

extension VectorDrawable.Gradient {
    /// Draw over all of `box`, which is the path it fills: the context's clip keeps it to that path.
    func draw(_ ctx: CGContext, over box: CGRect) {
        guard !box.isNull, !box.isEmpty else { return }
        let corners: [CGPoint] = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.maxY),
                                  CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY)]
        var reach: CGFloat = 0
        for corner in corners { reach = max(reach, hypot(corner.x - from.x, corner.y - from.y)) }

        switch kind {
        case .linear:
            let step = CGPoint(x: to.x - from.x, y: to.y - from.y)
            let length = hypot(step.x, step.y)
            guard length > 0, let cg = cgGradient else { plain(ctx, box); return }
            if tile == .clamp {
                ctx.drawLinearGradient(cg, start: from, end: to,
                                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                return
            }
            // One period after another, out to the furthest corner: where the corners fall along the gradient
            // says which periods those are.
            var along: [CGFloat] = []
            for corner in corners { along.append(((corner.x - from.x) * step.x + (corner.y - from.y) * step.y) / (length * length)) }
            let low = along.min() ?? 0, high = along.max() ?? 0
            let first = Int(low.rounded(.down)), last = Int(high.rounded(.up))
            guard last - first <= 512, let back = reversed.cgGradient else {
                ctx.drawLinearGradient(cg, start: from, end: to,
                                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                return
            }
            for k in first...last {
                let start = CGPoint(x: from.x + CGFloat(k) * step.x, y: from.y + CGFloat(k) * step.y)
                ctx.drawLinearGradient(tile == .mirror && k % 2 != 0 ? back : cg, start: start,
                                        end: CGPoint(x: start.x + step.x, y: start.y + step.y), options: [])
            }
        case .radial:
            guard radius > 0, let cg = cgGradient else { plain(ctx, box); return }
            if tile == .clamp {
                ctx.drawRadialGradient(cg, startCenter: from, startRadius: 0, endCenter: from, endRadius: radius,
                                       options: [.drawsAfterEndLocation])
                return
            }
            guard let back = reversed.cgGradient else { return }
            let periods = min(Int((reach / radius).rounded(.up)) + 1, 512)
            for k in 0..<periods {
                ctx.drawRadialGradient(tile == .mirror && k % 2 != 0 ? back : cg, startCenter: from,
                                       startRadius: CGFloat(k) * radius, endCenter: from,
                                       endRadius: CGFloat(k + 1) * radius, options: [])
            }
        case .sweep:
            // Core Graphics has no conic gradient. A wedge per half degree is the same picture at any size an
            // icon is seen at. The wedges share their corner points and are drawn unantialiased: with antialiasing
            // every shared edge would leave a faint seam.
            guard !stops.isEmpty, reach > 0 else { return }
            let steps = 720
            let edge = (0...steps).map { i in
                let a = CGFloat(i) * 2 * .pi / CGFloat(steps)
                return CGPoint(x: from.x + reach * cos(a), y: from.y + reach * sin(a))
            }
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            for i in 0..<steps {
                ctx.setFillColor(color(at: (CGFloat(i) + 0.5) / CGFloat(steps)).cg)
                ctx.beginPath()
                ctx.move(to: from)
                ctx.addLine(to: edge[i])
                ctx.addLine(to: edge[i + 1])
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
    }

    /// A gradient that goes nowhere is Android's last colour everywhere.
    private func plain(_ ctx: CGContext, _ box: CGRect) {
        guard let last = stops.last else { return }
        ctx.setFillColor(last.color.cg)
        ctx.fill(box)
    }

    private var cgGradient: CGGradient? {
        guard !stops.isEmpty,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // A single colour is one at each end: Core Graphics wants the line to have some length.
        var colors = stops.map { $0.color.cg }
        if colors.count == 1 { colors += colors }
        return CGGradient(colorsSpace: space, colors: colors as CFArray,
                          locations: stops.count == 1 ? [0, 1] : stops.map { $0.at })
    }

    /// The same gradient run backwards: every other period of a mirroring one.
    private var reversed: VectorDrawable.Gradient {
        VectorDrawable.Gradient(kind: kind, from: from, to: to, radius: radius, tile: tile,
                                stops: stops.reversed().map { (at: 1 - $0.at, color: $0.color) })
    }

    /// The colour `part` of the way along the gradient.
    func color(at part: CGFloat) -> VectorDrawable.Color {
        guard let first = stops.first else { return VectorDrawable.Color(0) }
        guard let last = stops.last, part > first.at else { return first.color }
        guard part < last.at else { return last.color }
        for i in 1..<stops.count where stops[i].at >= part {
            let a = stops[i - 1], b = stops[i]
            let span = b.at - a.at
            return a.color.mixed(with: b.color, at: span > 0 ? (part - a.at) / span : 1)
        }
        return last.color
    }
}

// MARK: - Reading

/// What a vector may point at outside itself.
extension VectorDrawable {
    struct Resources {
        /// A colour resource's value, as 0xAARRGGBB.
        var color: (UInt32) -> UInt32?
        /// Another drawable of the app's, by resource id. aapt takes a gradient out of the vector drawn with it
        /// and files it as a drawable of its own; this is how it comes back.
        var drawable: (UInt32) -> Data?

        static let none = Resources(color: { _ in nil }, drawable: { _ in nil })
    }
}

/// The elements as a tree: `ApkMetadata.elements` walks them flat.
private final class XmlNode {
    let element: ApkMetadata.Element
    private(set) var children: [XmlNode] = []

    init(_ element: ApkMetadata.Element) { self.element = element }

    var name: String { element.name }

    static func tree(_ flat: [ApkMetadata.Element]) -> XmlNode {
        let root = XmlNode(flat[0])
        var open = [root]
        for element in flat.dropFirst() {
            while open.count > 1, open.count > element.depth { open.removeLast() }
            // A depth that jumps past its parent is a broken file: the element is left out.
            guard open.count == element.depth else { continue }
            let child = XmlNode(element)
            open[open.count - 1].children.append(child)
            open.append(child)
        }
        return root
    }
}

/// One element's attributes, each read the way Android reads that kind.
private struct Attributes {
    let element: ApkMetadata.Element
    let resources: VectorDrawable.Resources

    init(_ element: ApkMetadata.Element, _ resources: VectorDrawable.Resources) {
        self.element = element
        self.resources = resources
    }

    private func attr(_ name: String) -> ApkMetadata.Attr? { element.attributes.first { $0.name == name } }

    /// Written as text.
    func string(_ name: String) -> String? {
        guard let attr = attr(name), attr.dataType == 0x03 else { return nil }               // TYPE_STRING
        return attr.value
    }

    /// A whole number: an enum's value, among other things.
    func int(_ name: String) -> Int? {
        guard let attr = attr(name), (0x10...0x12).contains(attr.dataType) else { return nil }  // decimal, boolean, hex
        return Int(Int32(bitPattern: attr.data))
    }

    /// A reference to another resource.
    func reference(_ name: String) -> UInt32? {
        guard let attr = attr(name), attr.dataType == 0x01 else { return nil }               // TYPE_REFERENCE
        return attr.data
    }

    /// One of a named list, by its place in it. aapt2 writes an enum as its number; a file built by something
    /// else may keep the name.
    func choice(_ name: String, _ names: [String]) -> Int? {
        int(name) ?? string(name).flatMap { names.firstIndex(of: $0) }
    }

    /// A length, an angle or an alpha, as Android's TypedArray.getFloat reads it: a float, a whole number
    /// written as one (`strokeWidth="1"`), a dimension (`"10dp"`), or a fraction (`"50%p"`, which Android
    /// reads as the bare 0.5, parent or no parent).
    func float(_ name: String) -> CGFloat? {
        guard let attr = attr(name) else { return nil }
        switch attr.dataType {
        case 0x04: return CGFloat(Float(bitPattern: attr.data))                            // TYPE_FLOAT
        case 0x10, 0x11, 0x12: return CGFloat(Int32(bitPattern: attr.data))
        case 0x05, 0x06:                                                                    // dimension, fraction
            // A fixed-point number in bits 8 to 30, sign-magnitude with its sign in bit 31, scaled by its
            // radix -- bits 4 and 5 -- the way TypedValue.complexToFloat scales it.
            let value = CGFloat(attr.data & 0x7FFF_FF00) / CGFloat(1 << [8, 15, 23, 31][Int((attr.data >> 4) & 0x3)])
            return attr.data & 0x8000_0000 != 0 ? -value : value
        case 0x03: return attr.value.flatMap(Text.number)
        default: return nil
        }
    }

    /// A colour written out, or a reference to a colour resource. A theme attribute has no theme here, so it
    /// is no colour at all.
    func color(_ name: String) -> VectorDrawable.Color? {
        guard let attr = attr(name) else { return nil }
        let argb: UInt32?
        switch attr.dataType {
        case 0x1c...0x1f: argb = ApkMetadata.colorARGB(attr.dataType, attr.data)
        case 0x01: argb = resources.color(attr.data)
        default: argb = nil
        }
        return argb.map(VectorDrawable.Color.init)
    }

    /// The vector's tint. Its modes are an enum of Android's own: aapt2 writes src_over as 3, src_in as 5,
    /// src_atop as 9, multiply as 14, screen as 15 and add as 16. With none named, a vector's tint is src_in.
    func tint() -> VectorDrawable.Tint? {
        guard let color = color("tint") else { return nil }
        let mode: CGBlendMode
        switch int("tintMode") {
        case 3: mode = .normal            // src_over
        case 9: mode = .sourceAtop
        case 14: mode = .multiply
        case 15: mode = .screen
        case 16: mode = .plusLighter      // add
        default: mode = .sourceIn
        }
        return VectorDrawable.Tint(color: color, mode: mode)
    }
}

/// A number written where a float is wanted: `"50%"`, `"50%p"`, or just `"0.5"`.
private enum Text {
    static func number(_ text: String) -> CGFloat? {
        var text = text, percent = false
        if text.hasSuffix("%p") { percent = true; text = String(text.dropLast(2)) }
        else if text.hasSuffix("%") { percent = true; text = String(text.dropLast()) }
        guard let value = Double(text), value.isFinite else { return nil }
        return CGFloat(value) * (percent ? 0.01 : 1)
    }
}

/// What the elements of a vector mean.
private struct VectorReader {
    let resources: VectorDrawable.Resources

    func nodes(_ children: [XmlNode], tint: VectorDrawable.Tint?) -> [VectorDrawable.Node] {
        var out: [VectorDrawable.Node] = []
        for child in children {
            let tags = Attributes(child.element, resources)
            switch child.name {
            case "group":
                // Scale, rotate about the pivot, then translate: the order Android applies them in.
                let px = tags.float("pivotX") ?? 0, py = tags.float("pivotY") ?? 0
                let transform = CGAffineTransform(translationX: -px, y: -py)
                    .concatenating(CGAffineTransform(scaleX: tags.float("scaleX") ?? 1, y: tags.float("scaleY") ?? 1))
                    .concatenating(CGAffineTransform(rotationAngle: (tags.float("rotation") ?? 0) * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: (tags.float("translateX") ?? 0) + px,
                                                     y: (tags.float("translateY") ?? 0) + py))
                out.append(.group(transform: transform, children: nodes(child.children, tint: tint)))
            case "path":
                if let shape = shape(child, tint: tint) { out.append(.path(shape)) }
            case "clip-path":
                if let text = tags.string("pathData"), let path = PathData.parse(text) {
                    out.append(.clip(path: path, evenOdd: tags.choice("fillType", ["nonZero", "evenOdd"]) == 1))
                }
            default:
                continue
            }
        }
        return out
    }

    private func shape(_ element: XmlNode, tint: VectorDrawable.Tint?) -> VectorDrawable.Shape? {
        let tags = Attributes(element.element, resources)
        guard let text = tags.string("pathData"), let data = PathData.parse(text) else { return nil }

        var fill: VectorDrawable.Paint?
        if let gradient = gradient(tags, "fillColor") {
            fill = .gradient(gradient)
        } else if let color = tags.color("fillColor") {
            fill = .solid(color.fading(by: tags.float("fillAlpha") ?? 1))
        }
        var stroke: VectorDrawable.Stroke?
        let width = tags.float("strokeWidth") ?? 0
        let capValue = tags.choice("strokeLineCap", ["butt", "round", "square"]) ?? 0
        let joinValue = tags.choice("strokeLineJoin", ["miter", "round", "bevel"]) ?? 0
        let cap: CGLineCap = capValue == 1 ? .round : capValue == 2 ? .square : .butt
        let join: CGLineJoin = joinValue == 1 ? .round : joinValue == 2 ? .bevel : .miter
        if let gradient = gradient(tags, "strokeColor") {
            stroke = .init(paint: .gradient(gradient), width: width, cap: cap, join: join,
                           miter: tags.float("strokeMiterLimit") ?? 4)
        } else if let color = tags.color("strokeColor") {
            stroke = .init(paint: .solid(color.fading(by: tags.float("strokeAlpha") ?? 1)), width: width,
                           cap: cap, join: join, miter: tags.float("strokeMiterLimit") ?? 4)
        }
        guard fill != nil || stroke != nil else { return nil }
        return .init(data: data, fill: fill,
                     fillEvenOdd: tags.choice("fillType", ["nonZero", "evenOdd"]) == 1,
                     stroke: stroke, tint: tint)
    }

    /// The gradient a path is filled or stroked with. `<aapt:attr name="android:fillColor">` in the source
    /// does not stay in the vector: aapt files the gradient as a drawable of its own
    /// (`res/drawable/$icon__0.xml`) and leaves a reference, so it is fetched through the resource table. The
    /// file is a `<gradient>` with an `<item>` per colour.
    private func gradient(_ tags: Attributes, _ attribute: String) -> VectorDrawable.Gradient? {
        guard let id = tags.reference(attribute), let data = resources.drawable(id) else { return nil }
        let elements = ApkMetadata.elements(data)
        guard let root = elements.first, root.name == "gradient" else { return nil }
        let tags = Attributes(root, resources)

        var kind: VectorDrawable.Gradient.Kind = .linear
        switch tags.choice("type", ["linear", "radial", "sweep"]) {
        case 1: kind = .radial
        case 2: kind = .sweep
        default: break
        }
        var tile: VectorDrawable.Gradient.Tile = .clamp
        switch tags.choice("tileMode", ["clamp", "repeat", "mirror"]) {
        case 1: tile = .repeat
        case 2: tile = .mirror
        default: break
        }

        var stops: [(at: CGFloat, color: VectorDrawable.Color)] = []
        var placed = true
        for element in elements where element.name == "item" && element.depth == 1 {
            let item = Attributes(element, resources)
            guard let color = item.color("color") else { continue }
            // A gradient aapt wrote for an Android too old to place its colours lists them in order alone.
            if let at = item.float("offset") { stops.append((at, color)) } else {
                stops.append((0, color))
                placed = false
            }
        }
        if !placed { for i in stops.indices { stops[i].at = stops.count > 1 ? CGFloat(i) / CGFloat(stops.count - 1) : 0 } }
        if stops.isEmpty {
            for (at, name) in [(CGFloat(0), "startColor"), (0.5, "centerColor"), (1, "endColor")] {
                if let color = tags.color(name) { stops.append((at, color)) }
            }
        }
        guard !stops.isEmpty else { return nil }
        stops.sort { $0.at < $1.at }
        if stops.count == 1 { stops.append(stops[0]) }

        let centre = kind == .linear ? (tags.float("startX") ?? 0, tags.float("startY") ?? 0)
                                     : (tags.float("centerX") ?? 0.5, tags.float("centerY") ?? 0.5)
        return .init(kind: kind, from: CGPoint(x: centre.0, y: centre.1),
                     to: CGPoint(x: tags.float("endX") ?? 1, y: tags.float("endY") ?? 0),
                     radius: tags.float("gradientRadius") ?? 0, tile: tile, stops: stops)
    }
}

// MARK: - android:pathData

/// The path syntax of SVG, which Android took as it is.
enum PathData {
    /// The path the text describes, or nil if the text is not one.
    static func parse(_ text: String) -> CGPath? {
        var s = Cursor(text)
        let path = CGMutablePath()
        var x: CGFloat = 0, y: CGFloat = 0           // the current point
        var subpath = CGPoint.zero                   // where the current subpath began
        var cubic: CGPoint? = nil                    // the second control point of the last cubic curve
        var quad: CGPoint? = nil                     // the control point of the last quadratic one
        var command: Character = " "

        while true {
            s.skip()
            guard s.more else { break }
            if let c = s.letter() { command = c }
            let relative = command.isLowercase
            func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
                relative ? CGPoint(x: x + dx, y: y + dy) : CGPoint(x: dx, y: dy)
            }

            switch command {
            case "m", "M", "l", "L":
                guard let a = s.numbers(2) else { return nil }
                cubic = nil; quad = nil
                var moving = command == "m" || command == "M"
                for i in stride(from: 0, to: a.count, by: 2) {
                    let p = point(a[i], a[i + 1])
                    x = p.x; y = p.y
                    if moving { path.move(to: p); subpath = p; moving = false } else { path.addLine(to: p) }
                }
                // The pairs after a moveto's first are line points.
                command = relative ? "l" : "L"
            case "h", "H", "v", "V":
                guard let a = s.numbers(1) else { return nil }
                cubic = nil; quad = nil
                for n in a {
                    if command == "h" || command == "H" { x = relative ? x + n : n } else { y = relative ? y + n : n }
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            case "c", "C":
                guard let a = s.numbers(6) else { return nil }
                quad = nil
                for i in stride(from: 0, to: a.count, by: 6) {
                    let c1 = point(a[i], a[i + 1]), c2 = point(a[i + 2], a[i + 3]), p = point(a[i + 4], a[i + 5])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    x = p.x; y = p.y; cubic = c2
                }
            case "s", "S":
                guard let a = s.numbers(4) else { return nil }
                quad = nil
                for i in stride(from: 0, to: a.count, by: 4) {
                    // The first control point is the last one's reflection in the current point.
                    let c1 = cubic.map { CGPoint(x: 2 * x - $0.x, y: 2 * y - $0.y) } ?? CGPoint(x: x, y: y)
                    let c2 = point(a[i], a[i + 1]), p = point(a[i + 2], a[i + 3])
                    path.addCurve(to: p, control1: c1, control2: c2)
                    x = p.x; y = p.y; cubic = c2
                }
            case "q", "Q":
                guard let a = s.numbers(4) else { return nil }
                cubic = nil
                for i in stride(from: 0, to: a.count, by: 4) {
                    let c = point(a[i], a[i + 1]), p = point(a[i + 2], a[i + 3])
                    path.addQuadCurve(to: p, control: c)
                    x = p.x; y = p.y; quad = c
                }
            case "t", "T":
                guard let a = s.numbers(2) else { return nil }
                cubic = nil
                for i in stride(from: 0, to: a.count, by: 2) {
                    let c = quad.map { CGPoint(x: 2 * x - $0.x, y: 2 * y - $0.y) } ?? CGPoint(x: x, y: y)
                    let p = point(a[i], a[i + 1])
                    path.addQuadCurve(to: p, control: c)
                    x = p.x; y = p.y; quad = c
                }
            case "a", "A":
                cubic = nil; quad = nil
                while let rx = s.number() {
                    guard let ry = s.number(), let rotation = s.number(), let large = s.flag(), let sweep = s.flag(),
                          let dx = s.number(), let dy = s.number() else { return nil }
                    let p = point(dx, dy)
                    arc(path, from: CGPoint(x: x, y: y), to: p, rx: rx, ry: ry, rotation: rotation,
                        large: large, sweep: sweep)
                    x = p.x; y = p.y
                }
            case "z", "Z":
                path.closeSubpath()
                x = subpath.x; y = subpath.y
                cubic = nil; quad = nil
            default:
                return nil
            }
        }
        return path
    }

    /// An elliptical arc from one point to another, as cubic curves of at most a quarter turn each (SVG F.6.5).
    private static func arc(_ path: CGMutablePath, from: CGPoint, to: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat,
                            rotation: CGFloat, large: Bool, sweep: Bool) {
        if from.x == to.x && from.y == to.y { return }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 {
            path.addLine(to: to)
            return
        }
        let phi = rotation * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (from.x - to.x) / 2, dy = (from.y - to.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy

        // Radii too small for the two points are grown until they reach.
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 {
            let grown = sqrt(lambda)
            rx *= grown
            ry *= grown
        }
        // The centre, which is one of two points until the flags say which.
        let sign: CGFloat = large == sweep ? -1 : 1
        let under = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let over = rx * rx * ry * ry - under
        let factor = under == 0 ? 0 : sign * sqrt(max(0, over / under))
        let cxp = factor * rx * y1 / ry, cyp = factor * -ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (from.x + to.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (from.y + to.y) / 2

        // Where the two ends are around that centre, and how far apart.
        let ux = (x1 - cxp) / rx, uy = (y1 - cyp) / ry
        let vx = (-x1 - cxp) / rx, vy = (-y1 - cyp) / ry
        let start = atan2(uy, ux)
        var sweepAngle = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        if !sweep && sweepAngle > 0 { sweepAngle -= 2 * .pi }
        if sweep && sweepAngle < 0 { sweepAngle += 2 * .pi }

        let segments = max(1, Int((abs(sweepAngle) / (.pi / 2)).rounded(.up)))
        var fromAngle = start
        for i in 1...segments {
            let toAngle = start + sweepAngle * CGFloat(i) / CGFloat(segments)
            let k = 4 / 3 * tan((toAngle - fromAngle) / 4)
            let p0 = spot(fromAngle), p1 = spot(toAngle), d0 = way(fromAngle), d1 = way(toAngle)
            path.addCurve(to: p1,
                          control1: CGPoint(x: p0.x + k * d0.x, y: p0.y + k * d0.y),
                          control2: CGPoint(x: p1.x - k * d1.x, y: p1.y - k * d1.y))
            fromAngle = toAngle
        }

        /// A point on the ellipse at an angle.
        func spot(_ angle: CGFloat) -> CGPoint {
            let ex = rx * cos(angle), ey = ry * sin(angle)
            return CGPoint(x: cx + cosPhi * ex - sinPhi * ey, y: cy + sinPhi * ex + cosPhi * ey)
        }
        /// The direction the ellipse runs in there.
        func way(_ angle: CGFloat) -> CGPoint {
            let ex = -rx * sin(angle), ey = ry * cos(angle)
            return CGPoint(x: cosPhi * ex - sinPhi * ey, y: sinPhi * ex + cosPhi * ey)
        }
    }
}

/// Path data read one token at a time.
private struct Cursor {
    private let bytes: [UInt8]
    private var i = 0

    init(_ text: String) { bytes = Array(text.utf8) }

    var more: Bool { i < bytes.count }

    /// Whitespace and commas, which path data uses freely between numbers.
    mutating func skip() {
        while i < bytes.count, [32, 9, 10, 13, 44].contains(bytes[i]) { i += 1 }
    }

    mutating func letter() -> Character? {
        guard i < bytes.count, (65...90).contains(bytes[i]) || (97...122).contains(bytes[i]) else { return nil }
        defer { i += 1 }
        return Character(UnicodeScalar(bytes[i]))
    }

    /// The next number, if the text has one where this is looking: a sign, digits, a fraction, an exponent, and
    /// no more than that -- so "1.5.5" is two numbers, and so is "1-2".
    mutating func number() -> CGFloat? {
        skip()
        let start = i
        var digits = 0
        if i < bytes.count, bytes[i] == 43 || bytes[i] == 45 { i += 1 }
        while i < bytes.count, (48...57).contains(bytes[i]) { i += 1; digits += 1 }
        if i < bytes.count, bytes[i] == 46 {
            i += 1
            while i < bytes.count, (48...57).contains(bytes[i]) { i += 1; digits += 1 }
        }
        guard digits > 0 else { i = start; return nil }
        // An exponent only counts when digits follow it.
        if i < bytes.count, (bytes[i] | 32) == 101 {
            var end = i + 1
            if end < bytes.count, bytes[end] == 43 || bytes[end] == 45 { end += 1 }
            var last = end
            while last < bytes.count, (48...57).contains(bytes[last]) { last += 1 }
            if last > end { i = last }
        }
        guard let value = Double(String(decoding: bytes[start..<i], as: UTF8.self)), value.isFinite else { return nil }
        return CGFloat(value)
    }

    /// An arc's flags: one character each, 0 or 1, with no separator to spare -- "011.5" is 0, 1 and 1.5.
    mutating func flag() -> Bool? {
        skip()
        guard i < bytes.count, bytes[i] == 48 || bytes[i] == 49 else { return nil }
        defer { i += 1 }
        return bytes[i] == 49
    }

    /// The numbers up to the next command, in sets of `arity`.
    mutating func numbers(_ arity: Int) -> [CGFloat]? {
        var out: [CGFloat] = []
        while let n = number() { out.append(n) }
        return out.isEmpty || out.count % arity != 0 ? nil : out
    }
}
