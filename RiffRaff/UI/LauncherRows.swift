import SwiftUI

/// Single result row in the launcher's left-hand results list.
struct LauncherResultRow: View {
	let item: LauncherItem
	let isSelected: Bool
	let isDimmed: Bool

	var body: some View {
		HStack(spacing: 10) {
			Image(nsImage: item.icon)
				.resizable()
				.frame(width: 28, height: 28)

			VStack(alignment: .leading, spacing: 2) {
				Text(item.title)
					.font(.system(size: 13.5, weight: .medium))
					.lineLimit(1)
				Text(item.subtitle)
					.font(.system(size: 11))
					.foregroundStyle(isSelected && !isDimmed ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(.secondary))
					.lineLimit(1)
					.truncationMode(.middle)
			}

			Spacer(minLength: 4)

			if item.kind == .directory {
				Image(systemName: "chevron.right")
					.font(.system(size: 10, weight: .semibold))
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(
					isSelected
						? Color.accentColor.opacity(isDimmed ? 0.14 : 0.25)
						: Color.clear
				)
		)
	}
}

/// Single action row in the launcher's micro-sidebar.
struct MicroSidebarRow: View {
	let action: MicroSidebarAction
	let isFocused: Bool

	var body: some View {
		HStack(spacing: 8) {
			Image(nsImage: action.icon)
				.resizable()
				.frame(width: 16, height: 16)

			VStack(alignment: .leading, spacing: 1) {
				Text(action.title)
					.font(.system(size: 12, weight: .medium))
					.lineLimit(1)
				if let subtitle = action.subtitle, !subtitle.isEmpty {
					Text(subtitle)
						.font(.system(size: 10, design: .monospaced))
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.tail)
				}
			}

			Spacer(minLength: 4)

			if let num = action.shortcutNumber {
				Text("⌘\(num)")
					.font(.system(size: 10.5, weight: .semibold, design: .monospaced))
					.padding(.horizontal, 5)
					.padding(.vertical, 2)
					.background(Color.primary.opacity(0.08))
					.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
			} else if let hint = action.shortcutHint {
				Text(hint)
					.font(.system(size: 10.5, weight: .medium))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 5)
		.background(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.fill(isFocused ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.03))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
		)
	}
}
