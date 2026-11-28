import Foundation

nonisolated enum UnitConversions {
	private struct Entry {
		let symbol: String
		let scale: Double
		let addedBeforeScaling: Double
		let aliases: [String]

		init(_ symbol: String, _ scale: Double, _ aliases: String, offset: Double = 0) {
			self.symbol = symbol
			self.scale = scale
			self.addedBeforeScaling = offset
			self.aliases = aliases.split(separator: "|").map(String.init) + [symbol.lowercased()]
		}
	}

	private static let units: [[Entry]] = [
		// Each group uses a common base: Celsius, metres, kilograms, litres, metres per second.
		[
			.init("°C", 1, "c|celsius|degrees celsius"),
			.init("°F", 5.0 / 9.0, "f|fahrenheit|degrees fahrenheit", offset: -32),
			.init("K", 1, "kelvin|kelvins", offset: -273.15),
		],
		[
			.init("mm", 0.001, "millimetre|millimetres|millimeter|millimeters"),
			.init("cm", 0.01, "centimetre|centimetres|centimeter|centimeters"),
			.init("m", 1, "metre|metres|meter|meters"),
			.init("km", 1000, "kilometre|kilometres|kilometer|kilometers"),
			.init("in", 0.0254, "inch|inches"),
			.init("ft", 0.3048, "foot|feet"),
			.init("yd", 0.9144, "yard|yards"),
			.init("mi", 1609.344, "mile|miles"),
		],
		[
			.init("mg", 0.000001, "milligram|milligrams"),
			.init("g", 0.001, "gram|grams"),
			.init("kg", 1, "kilogram|kilograms"),
			.init("t", 1000, "tonne|tonnes"),
			.init("oz", 0.45359237 / 16, "ounce|ounces"),
			.init("lb", 0.45359237, "lbs|pound|pounds"),
		],
		[
			.init("mL", 0.001, "millilitre|millilitres|milliliter|milliliters"),
			.init("L", 1, "litre|litres|liter|liters"),
			.init("US gal", 3.785411784, "gal|us gallon|us gallons"),
			.init("imp gal", 4.54609, "imperial gal|imperial gallon|imperial gallons|uk gal"),
			.init("US fl oz", 3.785411784 / 128, "fl oz|us fluid ounce|us fluid ounces"),
			.init("imp fl oz", 4.54609 / 160, "imperial fl oz|imperial fluid ounce|imperial fluid ounces"),
		],
		[
			.init("m/s", 1, "metres per second|meters per second"),
			.init("km/h", 1000.0 / 3600.0, "kph|kilometres per hour|kilometers per hour"),
			.init("mph", 1609.344 / 3600, "mi/h|miles per hour"),
			.init("kn", 1852.0 / 3600.0, "kt|kts|knot|knots"),
		],
	]

	static func convert(_ input: String) -> String? {
		let pieces = input.lowercased().split(whereSeparator: \.isWhitespace)
		guard let number = pieces.first.flatMap({ Double($0) }), number.isFinite,
			let separator = pieces.firstIndex(of: "to"), separator > 1, separator + 1 < pieces.count else { return nil }
		let source = pieces[1..<separator].joined(separator: " ")
		let target = pieces[(separator + 1)...].joined(separator: " ")
		for group in units {
			guard let from = group.first(where: { $0.aliases.contains(source) }),
				let to = group.first(where: { $0.aliases.contains(target) }) else { continue }
			let result = from.symbol == to.symbol ? number :
				(number + from.addedBeforeScaling) * (from.scale / to.scale) - to.addedBeforeScaling
			guard result.isFinite else { return nil }
			return "\(String(format: "%.12g", result == 0 ? 0 : result)) \(to.symbol)"
		}
		return nil
	}
}
