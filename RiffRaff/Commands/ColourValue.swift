import Foundation

nonisolated struct ColourValue: Equatable, Sendable {
	let red: UInt8
	let green: UInt8
	let blue: UInt8
	let alpha: UInt8

	static func parse(_ input: String) -> Self? {
		let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
		let hexDigits = "0123456789abcdef"
		if [3, 4, 6, 8].contains(hex.count), hex.allSatisfy({ hexDigits.contains($0) }) {
			let expanded = hex.count <= 4 ? hex.map { String(repeating: String($0), count: 2) }.joined() : hex
			guard let value = UInt32(expanded, radix: 16) else { return nil }
			let rgba = expanded.count == 6 ? (value << 8) | 255 : value
			return Self(red: UInt8(truncatingIfNeeded: rgba >> 24), green: UInt8(truncatingIfNeeded: rgba >> 16),
				blue: UInt8(truncatingIfNeeded: rgba >> 8), alpha: UInt8(truncatingIfNeeded: rgba))
		}
		let name = String(text.prefix(while: \.isLetter))
		guard ["rgb", "rgba", "hsl", "hsla"].contains(name) else { return nil }
		var argument = text.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
		if argument.hasPrefix("(") {
			guard argument.hasSuffix(")") else { return nil }
			argument = String(argument.dropFirst().dropLast())
		}
		let parts = argument.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "/" })
		guard (3...4).contains(parts.count), !name.hasSuffix("a") || parts.count == 4 else { return nil }
		let alpha = parts.count == 4 ? channel(parts[3], maximum: 1) : 255
		guard let alpha else { return nil }
		if name.hasPrefix("rgb") {
			guard let red = channel(parts[0], maximum: 255), let green = channel(parts[1], maximum: 255),
				let blue = channel(parts[2], maximum: 255) else { return nil }
			return Self(red: red, green: green, blue: blue, alpha: alpha)
		}
		let hueText = parts[0].hasSuffix("deg") ? parts[0].dropLast(3) : parts[0]
		guard let hue = Double(hueText), hue.isFinite, let saturation = percent(parts[1]),
			let lightness = percent(parts[2]) else { return nil }
		let angle = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
		let chroma = (1 - abs(2 * lightness - 1)) * saturation
		let x = chroma * (1 - abs(angle.truncatingRemainder(dividingBy: 2) - 1))
		let components: (Double, Double, Double) = switch Int(angle) {
		case 0: (chroma, x, 0)
		case 1: (x, chroma, 0)
		case 2: (0, chroma, x)
		case 3: (0, x, chroma)
		case 4: (x, 0, chroma)
		default: (chroma, 0, x)
		}
		let adjustment = lightness - chroma / 2
		return Self(red: byte(components.0 + adjustment), green: byte(components.1 + adjustment),
			blue: byte(components.2 + adjustment), alpha: alpha)
	}

	var hex: String {
		String(format: "#%02X%02X%02X", red, green, blue) + (alpha == 255 ? "" : String(format: "%02X", alpha))
	}

	var rgb: String {
		let channels = "\(red), \(green), \(blue)"
		return alpha == 255 ? "rgb(\(channels))" : "rgba(\(channels), \(Self.number(Double(alpha) / 255)))"
	}

	var hsl: String {
		let r = Double(red) / 255
		let g = Double(green) / 255
		let b = Double(blue) / 255
		let high = max(r, g, b)
		let low = min(r, g, b)
		let chroma = high - low
		let lightness = (high + low) / 2
		let saturation = chroma == 0 ? 0 : chroma / (1 - abs(2 * lightness - 1))
		let h: Double
		if chroma == 0 { h = 0 }
		else if high == r { h = (g - b) / chroma }
		else if high == g { h = (b - r) / chroma + 2 }
		else { h = (r - g) / chroma + 4 }
		let hue = h < 0 ? (h + 6) * 60 : h * 60
		let channels = [Self.number(hue), Self.number(saturation * 100) + "%", Self.number(lightness * 100) + "%"].joined(separator: ", ")
		return alpha == 255 ? "hsl(\(channels))" : "hsla(\(channels), \(Self.number(Double(alpha) / 255)))"
	}

	private static func number(_ value: Double) -> String { String(format: "%.5g", value) }

	private static func percent(_ input: Substring) -> Double? {
		guard input.hasSuffix("%"), let value = Double(input.dropLast()), (0...100).contains(value) else { return nil }
		return value / 100
	}

	private static func channel(_ input: Substring, maximum: Double) -> UInt8? {
		if input.hasSuffix("%") { return percent(input).map(byte) }
		guard let value = Double(input), (0...maximum).contains(value) else { return nil }
		return byte(value / maximum)
	}

	private static func byte(_ value: Double) -> UInt8 {
		UInt8(max(0, min(255, Int((value * 255).rounded()))))
	}
}
