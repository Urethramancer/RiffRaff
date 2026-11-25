import SwiftUI

private struct UIScaleEnvironmentKey: EnvironmentKey {
	static let defaultValue: CGFloat = 1.0
}

extension EnvironmentValues {
	var uiScale: CGFloat {
		get { self[UIScaleEnvironmentKey.self] }
		set { self[UIScaleEnvironmentKey.self] = newValue }
	}
}
