import SwiftUI

/// Single result row in the launcher's left-hand results list.
struct LauncherResultRow: View {
	let item: LauncherItem
	let isSelected: Bool
	let isDimmed: Bool
	var isRunning: Bool = false
	var launchedByRiffRaff: Bool = false

	@Environment(\.uiScale) private var uiScale

	var body: some View {
		HStack(spacing: 10 * uiScale) {
			Image(nsImage: item.icon)
				.resizable()
				.frame(width: 28 * uiScale, height: 28 * uiScale)

			VStack(alignment: .leading, spacing: 2 * uiScale) {
				HStack(spacing: 6 * uiScale) {
					Text(item.title)
						.font(.system(size: 13.5 * uiScale, weight: .medium))
						.lineLimit(1)

					if isRunning {
						Circle()
							.fill(Color.green)
							.frame(width: 6 * uiScale, height: 6 * uiScale)
							.help(launchedByRiffRaff ? "Running (launched by Riff-Raff)" : "Running")
					}

					if item.isExcluded {
						Text("Excluded")
							.font(.system(size: 9.5 * uiScale, weight: .semibold))
							.padding(.horizontal, 5 * uiScale)
							.padding(.vertical, 1 * uiScale)
							.background(Color.orange.opacity(0.18))
							.foregroundStyle(.orange)
							.clipShape(RoundedRectangle(cornerRadius: 4 * uiScale, style: .continuous))
					}
				}
				Text(item.subtitle)
					.font(.system(size: 11 * uiScale))
					.foregroundStyle(isSelected && !isDimmed ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(.secondary))
					.lineLimit(1)
					.truncationMode(.middle)
			}

			Spacer(minLength: 4)

			if item.kind == .directory {
				Image(systemName: "chevron.right")
					.font(.system(size: 10 * uiScale, weight: .semibold))
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.horizontal, 10 * uiScale)
		.padding(.vertical, 6 * uiScale)
		.background(
			RoundedRectangle(cornerRadius: 8 * uiScale, style: .continuous)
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

	@Environment(\.uiScale) private var uiScale

	var body: some View {
		HStack(spacing: 8 * uiScale) {
			Image(nsImage: action.icon)
				.resizable()
				.frame(width: 16 * uiScale, height: 16 * uiScale)

			VStack(alignment: .leading, spacing: 1 * uiScale) {
				Text(action.title)
					.font(.system(size: 12 * uiScale, weight: .medium))
					.lineLimit(1)
				if let subtitle = action.subtitle, !subtitle.isEmpty {
					Text(subtitle)
						.font(.system(size: 10 * uiScale, design: .monospaced))
						.foregroundStyle(.secondary)
						.lineLimit(action.section == .directoryCommands ? nil : 1)
						.fixedSize(horizontal: false, vertical: action.section == .directoryCommands)
						.truncationMode(.tail)
				}
			}

			Spacer(minLength: 4)

			if let num = action.shortcutNumber {
				Text("⌘\(num)")
					.font(.system(size: 10.5 * uiScale, weight: .semibold, design: .monospaced))
					.padding(.horizontal, 5 * uiScale)
					.padding(.vertical, 2 * uiScale)
					.background(Color.primary.opacity(0.08))
					.clipShape(RoundedRectangle(cornerRadius: 4 * uiScale, style: .continuous))
			} else if let hint = action.shortcutHint {
				Text(hint)
					.font(.system(size: 10.5 * uiScale, weight: .medium))
					.foregroundStyle(.secondary)
			}
		}
		.padding(.horizontal, 8 * uiScale)
		.padding(.vertical, 5 * uiScale)
		.background(
			RoundedRectangle(cornerRadius: 7 * uiScale, style: .continuous)
				.fill(isFocused ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.03))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 7 * uiScale, style: .continuous)
				.strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
		)
	}
}
