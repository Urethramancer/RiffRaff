import SwiftUI

/// Compact directory size and media-type breakdown card shown in the micro-sidebar.
struct DirectorySummaryCard: View {
	let summary: DirectorySummary

	@Environment(\.uiScale) private var uiScale

	var body: some View {
		VStack(alignment: .leading, spacing: 6 * uiScale) {
			HStack(spacing: 6 * uiScale) {
				Text("DIRECTORY SUMMARY")
					.font(.system(size: 9.5 * uiScale, weight: .semibold))
					.foregroundStyle(.secondary)
				Spacer()
				if summary.isScanning {
					ProgressView()
						.controlSize(.mini)
				}
				if !summary.isScanning || summary.fileCount > 0 {
					Text(summary.formattedSize)
						.font(.system(size: 11 * uiScale, weight: .semibold, design: .monospaced))
				}
			}

			if !summary.isScanning || summary.fileCount > 0 {
				Text("\(summary.fileCount) files, \(summary.subdirectoryCount) folders\(summary.wasTruncated ? " (capped)" : "")")
					.font(.system(size: 10.5 * uiScale))
					.foregroundStyle(.secondary)

				if !summary.breakdown.isEmpty {
					GeometryReader { geo in
						HStack(spacing: 1) {
							ForEach(summary.breakdown) { entry in
								let width = max(2, geo.size.width * entry.fraction)
								Rectangle()
									.fill(entry.category.color)
									.frame(width: width)
							}
						}
					}
					.frame(height: 7 * uiScale)
					.clipShape(RoundedRectangle(cornerRadius: 3.5 * uiScale, style: .continuous))

					LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 3 * uiScale) {
						ForEach(summary.breakdown.prefix(6)) { entry in
							HStack(spacing: 4 * uiScale) {
								Circle()
									.fill(entry.category.color)
									.frame(width: 6 * uiScale, height: 6 * uiScale)
								Text(entry.category.rawValue)
									.font(.system(size: 10 * uiScale))
									.lineLimit(1)
								Spacer(minLength: 2)
								Text("\(Int((entry.fraction * 100).rounded()))%")
									.font(.system(size: 9.5 * uiScale, design: .monospaced))
									.foregroundStyle(.secondary)
							}
						}
					}
				}
			}
		}
		.padding(8 * uiScale)
		.background(Color.primary.opacity(0.04))
		.clipShape(RoundedRectangle(cornerRadius: 8 * uiScale, style: .continuous))
	}
}
