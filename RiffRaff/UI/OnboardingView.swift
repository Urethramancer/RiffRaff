import AppKit
import SwiftUI

/// First-run dialog allowing the user to confirm or customise the global hotkey.
struct OnboardingView: View {
	@Bindable var configStore: ConfigStore
	let initialHotKeyRegistered: Bool
	let onComplete: () -> Void

	@State private var statusMessage: String?

	var body: some View {
		VStack(spacing: 16) {
			Image(nsImage: NSApp.applicationIconImage)
				.resizable()
				.interpolation(.high)
				.frame(width: 64, height: 64)

			VStack(spacing: 6) {
				Text("Welcome to Riff-Raff")
					.font(.title2.bold())
				Text("Press your global hotkey from any app to open Riff-Raff. Keep the default shortcut or click it to record a new one.")
					.font(.callout)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.fixedSize(horizontal: false, vertical: true)
			}

			VStack(spacing: 8) {
				HStack(spacing: 12) {
					Text("Global Hotkey")
						.font(.body.weight(.medium))
					HotKeyRecorderButton(shortcut: configStore.config.hotKey) { updated in
						statusMessage = configStore.updateHotKey(updated)
							? nil
							: "That shortcut is unavailable. Please try another."
					}
				}

				if let statusMessage {
					Text(statusMessage)
						.font(.caption)
						.foregroundStyle(.orange)
						.multilineTextAlignment(.center)
				}
			}
			.padding(.vertical, 10)
			.padding(.horizontal, 16)
			.frame(maxWidth: .infinity)
			.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

			Text("You can change this anytime in Settings from the menu bar, or type @help in the launcher.")
				.font(.caption)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)

			HStack {
				Spacer()
				Button("Get Started") {
					onComplete()
				}
				.buttonStyle(.borderedProminent)
				.keyboardShortcut(.defaultAction)
			}
		}
		.padding(24)
		.frame(width: 420)
		.onAppear {
			if !initialHotKeyRegistered {
				statusMessage = "\(configStore.config.hotKey.displayString) is already in use by another app. Please record a different shortcut."
			}
		}
	}
}
