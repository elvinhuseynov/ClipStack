import Foundation

/// A colour literal copied as text: `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`/`rgba()`, `hsl()`/`hsla()`.
struct ColorValue: Sendable, Equatable {
    /// Components in 0…1.
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    /// Parses `text` if it is exactly one colour literal (surrounding whitespace allowed).
    static func parse(_ text: String) -> ColorValue? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.count <= 64 else { return nil }
        if value.hasPrefix("#") { return parseHex(String(value.dropFirst())) }
        if value.hasPrefix("rgb") { return parseFunction(value, isHSL: false) }
        if value.hasPrefix("hsl") { return parseFunction(value, isHSL: true) }
        return nil
    }

    /// Hex form, e.g. "#4A7AF6" (alpha appended when not opaque).
    var hexString: String {
        func byte(_ component: Double) -> String { String(format: "%02X", Int((min(max(component, 0), 1) * 255).rounded())) }
        return "#" + byte(red) + byte(green) + byte(blue) + (alpha < 1 ? byte(alpha) : "")
    }

    private static func parseHex(_ hex: String) -> ColorValue? {
        guard [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
        // "#123" is far more often an issue or ticket number than a colour: short forms need a letter.
        if hex.count <= 4 && hex.allSatisfy(\.isNumber) { return nil }
        let digits = hex.count <= 4 ? hex.map { "\($0)\($0)" }.joined() : hex
        var number: UInt64 = 0
        guard Scanner(string: digits).scanHexInt64(&number) else { return nil }
        let hasAlpha = digits.count == 8
        let shift: UInt64 = hasAlpha ? 8 : 0
        return ColorValue(
            red: Double((number >> (16 + shift)) & 0xFF) / 255,
            green: Double((number >> (8 + shift)) & 0xFF) / 255,
            blue: Double((number >> shift) & 0xFF) / 255,
            alpha: hasAlpha ? Double(number & 0xFF) / 255 : 1)
    }

    /// `rgb(10, 20, 30)`, `rgba(10,20,30,0.5)`, `rgb(10 20 30 / 50%)`, `hsl(210, 50%, 40%)`.
    private static func parseFunction(_ value: String, isHSL: Bool) -> ColorValue? {
        guard let open = value.firstIndex(of: "("), value.hasSuffix(")") else { return nil }
        let name = value[..<open]
        guard ["rgb", "rgba", "hsl", "hsla"].contains(name) else { return nil }
        let inner = value[value.index(after: open)..<value.index(before: value.endIndex)]
        let parts = inner.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").map(String.init)
        guard parts.count == 3 || parts.count == 4 else { return nil }

        func number(_ token: String, percentScale: Double, plainScale: Double) -> Double? {
            if token.hasSuffix("%") { return Double(token.dropLast()).map { $0 / 100 * percentScale } }
            if token.hasSuffix("deg") { return Double(token.dropLast(3)) }
            return Double(token).map { $0 * plainScale }
        }
        let alpha = parts.count == 4 ? number(parts[3], percentScale: 1, plainScale: 1) : 1
        guard let alpha, (0...1).contains(alpha) else { return nil }

        if isHSL {
            guard let hue = number(parts[0], percentScale: 360, plainScale: 1),
                let saturation = number(parts[1], percentScale: 1, plainScale: 0.01),
                let lightness = number(parts[2], percentScale: 1, plainScale: 0.01),
                (0...1).contains(saturation), (0...1).contains(lightness)
            else { return nil }
            let (red, green, blue) = hslToRGB(hue: hue, saturation: saturation, lightness: lightness)
            return ColorValue(red: red, green: green, blue: blue, alpha: alpha)
        }
        let channels = parts.prefix(3).compactMap { number($0, percentScale: 1, plainScale: 1.0 / 255) }
        guard channels.count == 3, channels.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return ColorValue(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    private static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> (Double, Double, Double) {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let sector = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let secondary = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double)
        switch sector {
        case 0..<1: (r, g, b) = (chroma, secondary, 0)
        case 1..<2: (r, g, b) = (secondary, chroma, 0)
        case 2..<3: (r, g, b) = (0, chroma, secondary)
        case 3..<4: (r, g, b) = (0, secondary, chroma)
        case 4..<5: (r, g, b) = (secondary, 0, chroma)
        default: (r, g, b) = (chroma, 0, secondary)
        }
        let match = lightness - chroma / 2
        return (r + match, g + match, b + match)
    }
}
