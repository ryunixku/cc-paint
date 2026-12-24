// Draws the one-page help sheet that travels with the disk image.
//   swift scripts/guide.swift packaging/Garabato.icns packaging/Help.pdf
// The names of buttons are the ones macOS itself uses in each language.
import AppKit

let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!
let out = URL(fileURLWithPath: CommandLine.arguments[2])
var page = CGRect(x: 0, y: 0, width: 612, height: 792)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
let ink = color(0x23264A), soft = color(0x5B6080), brand = color(0x4650B8), ring = color(0xFF7A00)

func font(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont {
    let f = NSFont.systemFont(ofSize: s, weight: w)
    return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: s) } ?? f
}

/// Text with **bold** parts. Returns its height.
@discardableResult
func text(_ s: String, at p: CGPoint, width: CGFloat, size: CGFloat = 11.5, weight: NSFont.Weight = .regular, color c: NSColor = ink, center: Bool = false, draw: Bool = true) -> CGFloat {
    let style = NSMutableParagraphStyle(); style.alignment = center ? .center : .left; style.lineSpacing = 1.5
    let t = NSMutableAttributedString()
    for (i, part) in s.components(separatedBy: "**").enumerated() {
        t.append(NSAttributedString(string: part, attributes: [.font: font(size, i % 2 == 1 ? .bold : weight), .foregroundColor: c, .paragraphStyle: style]))
    }
    let h = t.boundingRect(with: CGSize(width: width, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height.rounded(.up)
    if draw { t.draw(with: CGRect(x: p.x, y: p.y, width: width, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading]) }
    return h
}

func box(_ r: CGRect, _ radius: CGFloat, fill: NSColor, stroke: NSColor? = nil) {
    let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    fill.setFill(); p.fill()
    if let stroke { stroke.setStroke(); p.lineWidth = 0.8; p.stroke() }
}

/// A loose hand-drawn ring around the button to press.
func circle(_ r: CGRect) {
    let p = NSBezierPath(), a = r.insetBy(dx: -7, dy: -5)
    for i in 0...64 {
        let t = CGFloat(i) / 64 * 2.18 * .pi - 0.6, k = 1 + 0.045 * CGFloat(i) / 64
        let q = CGPoint(x: a.midX + a.width / 2 * k * cos(t), y: a.midY + a.height / 2 * k * sin(t))
        if i == 0 { p.move(to: q) } else { p.line(to: q) }
    }
    p.lineWidth = 2.4; p.lineCapStyle = .round; ring.setStroke(); p.stroke()
}

struct Words {
    let title, one, two, done, ask, why, a, b, c, dialog, trash, ok, settings, blocked, open, usb: String
}

let es = Words(
    title: "En español",
    one: "Arrastra el icono de **Garabato** a la carpeta **Applications** (Aplicaciones).",
    two: "Abre la carpeta Aplicaciones y haz doble clic en **Garabato**.",
    done: "¡Listo, a dibujar!",
    ask: "¿La Mac no lo quiso abrir?",
    why: "Es normal y pasa una sola vez, cuando el archivo llegó por internet, correo o AirDrop: Garabato no viene de la App Store.",
    a: "En el aviso, haz clic en **Listo** (o Aceptar). No lo mandes al basurero.",
    b: "Abre **Configuración del Sistema** (o Ajustes del Sistema), entra a **Privacidad y seguridad** y baja hasta Seguridad.",
    c: "Haz clic en **Abrir de todos modos** (o Abrir igualmente) y escribe la contraseña de la Mac.",
    dialog: "No se abrió “Garabato”", trash: "Mover al basurero", ok: "Listo",
    settings: "Seguridad", blocked: "Se bloqueó Garabato para proteger tu Mac.", open: "Abrir de todos modos",
    usb: "**Truco:** si copias el archivo con una memoria USB, la Mac normalmente no pregunta nada.")
let en = Words(
    title: "In English",
    one: "Drag the **Garabato** icon onto the **Applications** folder.",
    two: "Open the Applications folder and double-click **Garabato**.",
    done: "That’s it, start drawing!",
    ask: "Did the Mac refuse to open it?",
    why: "That is normal and happens only once, when the file came over the internet, by email or by AirDrop: Garabato is not from the App Store.",
    a: "In the message, click **Done**. Do not move it to the Trash.",
    b: "Open **System Settings**, go to **Privacy & Security** and scroll down to Security.",
    c: "Click **Open Anyway** and type the Mac’s password.",
    dialog: "“Garabato” Not Opened", trash: "Move to Trash", ok: "Done",
    settings: "Security", blocked: "“Garabato” was blocked to protect your Mac.", open: "Open Anyway",
    usb: "**Tip:** if you copy the file with a USB stick, the Mac normally does not ask anything.")

/// Steps start at the same height in both columns, whichever text is longer.
func tallest(_ k: KeyPath<Words, String>, _ width: CGFloat, _ size: CGFloat = 11.5) -> CGFloat {
    max(text(es[keyPath: k], at: .zero, width: width, size: size, draw: false), text(en[keyPath: k], at: .zero, width: width, size: size, draw: false))
}

func step(_ mark: String, _ s: String, x: CGFloat, y: CGFloat, width: CGFloat, fill: NSColor) {
    let r = CGRect(x: x, y: y - 2, width: 22, height: 22)
    fill.setFill(); NSBezierPath(ovalIn: r).fill()
    text(mark, at: CGPoint(x: r.minX, y: r.minY + 3.5), width: 22, size: 12, weight: .bold, color: .white, center: true)
    text(s, at: CGPoint(x: x + 31, y: y), width: width - 31)
}

func column(_ w: Words, x: CGFloat) {
    let width: CGFloat = 252
    var y: CGFloat = 150
    text(w.title, at: CGPoint(x: x, y: y), width: width, size: 18, weight: .bold, color: brand); y += 34
    step("1", w.one, x: x, y: y, width: width, fill: brand); y += tallest(\.one, width - 31) + 14
    step("2", w.two, x: x, y: y, width: width, fill: brand); y += tallest(\.two, width - 31) + 12
    text(w.done, at: CGPoint(x: x + 31, y: y), width: width - 31, size: 13, weight: .bold); y += 38

    box(CGRect(x: x - 12, y: y, width: width + 24, height: 768 - y), 16, fill: color(0xF1F2FC))
    y += 16
    let inside = width
    text(w.ask, at: CGPoint(x: x, y: y), width: inside, size: 14.5, weight: .bold); y += 23
    text(w.why, at: CGPoint(x: x, y: y), width: inside, size: 10.5, color: soft); y += tallest(\.why, inside, 10.5) + 13

    step("A", w.a, x: x, y: y, width: inside, fill: ring); y += tallest(\.a, inside - 31) + 12
    let d = CGRect(x: x + 48, y: y, width: 156, height: 92)
    box(d, 15, fill: .white, stroke: color(0xCDD0E4))
    text(w.dialog, at: CGPoint(x: d.minX + 10, y: d.minY + 11), width: d.width - 20, size: 9.5, weight: .bold)
    for (i, t) in [w.trash, w.ok].enumerated() {
        let b = CGRect(x: d.minX + 10, y: d.minY + 34 + CGFloat(i) * 25, width: d.width - 20, height: 19)
        box(b, 9.5, fill: i == 0 ? color(0xC9CCDD) : color(0xE6E8F2))
        text(t, at: CGPoint(x: b.minX, y: b.minY + 3.5), width: b.width, size: 9, weight: .medium, center: true)
        if i == 1 { circle(CGRect(x: b.midX - 24, y: b.minY, width: 48, height: b.height)) }
    }
    y = d.maxY + 18

    step("B", w.b, x: x, y: y, width: inside, fill: ring); y += tallest(\.b, inside - 31) + 13
    step("C", w.c, x: x, y: y, width: inside, fill: ring); y += tallest(\.c, inside - 31) + 11
    text(w.settings, at: CGPoint(x: x + 14, y: y), width: 200, size: 9, weight: .bold, color: soft); y += 14
    let s = CGRect(x: x + 8, y: y, width: 236, height: 40)
    box(s, 9, fill: .white, stroke: color(0xCDD0E4))
    text(w.blocked, at: CGPoint(x: s.minX + 9, y: s.minY + 8.5), width: 112, size: 8.5)
    let o = CGRect(x: s.maxX - 110, y: s.minY + 11, width: 100, height: 18)
    box(o, 9, fill: color(0xE6E8F2))
    text(w.open, at: CGPoint(x: o.minX, y: o.minY + 3.5), width: o.width, size: 8.5, weight: .medium, center: true)
    circle(o.insetBy(dx: 2, dy: 1))
    y = s.maxY + 18
    text(w.usb, at: CGPoint(x: x, y: y), width: inside, size: 10.5, color: soft)
}

let c = CGContext(out as CFURL, mediaBox: &page, [kCGPDFContextTitle: "Garabato: Ayuda - Help"] as CFDictionary)!
c.beginPDFPage(nil)
c.translateBy(x: 0, y: page.height); c.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
NSColor.white.setFill(); page.fill()
c.saveGState()
c.clip(to: CGRect(x: 0, y: 0, width: 612, height: 122))
c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(0x3C4390).cgColor, color(0x6A76D2).cgColor] as CFArray, locations: nil)!, start: .zero, end: CGPoint(x: 612, y: 0), options: [])
c.restoreGState()
icon.draw(in: CGRect(x: 36, y: 13, width: 96, height: 96), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
text("Garabato", at: CGPoint(x: 144, y: 25), width: 400, size: 34, weight: .bold, color: .white)
text("Cómo instalarlo  ·  How to install it", at: CGPoint(x: 146, y: 69), width: 400, size: 15, weight: .medium, color: color(0xE4E7FF))
column(es, x: 38)
column(en, x: 322)
c.endPDFPage()
c.closePDF()
