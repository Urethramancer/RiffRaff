import AppKit
import SwiftUI

/// Borderless non-activating floating panel suitable for an Alfred-style launcher.
final class LauncherPanel: NSPanel {
	override var canBecomeKey: Bool { true }
	override var canBecomeMain: Bool { false }
}

/// Manages presentation, positioning, sizing, and focus restoration for the launcher panel.
final class LauncherPanelController: NSObject, NSWindowDelegate {
	let panel: LauncherPanel
	private let hostingView: NSHostingView<AnyView>
	private let commandRunner: CommandRunnerService
	private let configStore: ConfigStore
	private let feedback: LauncherFeedback
	private let onShow: () -> Void
	private let onHide: () -> Void

	private var previousApp: NSRunningApplication?
	private var currentWidth: CGFloat = 620
	private var currentHeight: CGFloat = 64
	private var lastHasResults: Bool = false
	private var lastDrawerVisible: Bool = false
	private var lastFeedbackVisible: Bool = false

	var isVisible: Bool {
		panel.isVisible
	}

	init<Content: View>(
		rootView: Content,
		commandRunner: CommandRunnerService,
		configStore: ConfigStore,
		feedback: LauncherFeedback,
		onShow: @escaping () -> Void,
		onHide: @escaping () -> Void
	) {
		self.commandRunner = commandRunner
		self.configStore = configStore
		self.feedback = feedback
		self.onShow = onShow
		self.onHide = onHide

		let appScale = configStore.config.uiScaleFactor
		let fieldScale = configStore.config.searchFieldScaleFactor
		currentWidth = 620 * appScale
		currentHeight = (30 * fieldScale) + (34 * appScale)

		let initialRect = NSRect(x: 0, y: 0, width: currentWidth, height: currentHeight)
		let panel = LauncherPanel(
			contentRect: initialRect,
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		panel.level = .floating
		panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = true
		panel.hidesOnDeactivate = false
		panel.isMovableByWindowBackground = true

		let hostingView = NSHostingView(rootView: AnyView(rootView))
		hostingView.frame = initialRect
		hostingView.autoresizingMask = [.width, .height]
		panel.contentView = hostingView

		self.panel = panel
		self.hostingView = hostingView

		super.init()
		panel.delegate = self
	}

	func toggle() {
		if panel.isVisible {
			hide(restorePreviousApp: true)
		} else {
			show()
		}
	}

	func show() {
		if let front = NSWorkspace.shared.frontmostApplication,
		   front.bundleIdentifier != Bundle.main.bundleIdentifier {
			previousApp = front
		}

		onShow()
		positionOnActiveScreen()
		panel.makeKeyAndOrderFront(nil)
		NotificationCenter.default.post(name: .riffRaffDidShowLauncher, object: nil)
	}

	func hide(restorePreviousApp: Bool) {
		QuickLookController.shared.close()
		panel.orderOut(nil)
		onHide()
		if restorePreviousApp, let previousApp, !previousApp.isTerminated {
			previousApp.activate()
		}
		previousApp = nil
	}

	func refreshSize() {
		updateSize(hasResults: lastHasResults, drawerVisible: lastDrawerVisible, feedbackVisible: lastFeedbackVisible)
	}

	func updateSize(hasResults: Bool, drawerVisible: Bool, feedbackVisible: Bool) {
		lastHasResults = hasResults
		lastDrawerVisible = drawerVisible
		lastFeedbackVisible = feedbackVisible

		let appScale = configStore.config.uiScaleFactor
		let fieldScale = configStore.config.searchFieldScaleFactor
		let searchBarHeight = (30 * fieldScale) + (34 * appScale)
		var targetWidth: CGFloat = (hasResults ? 720 : 620) * appScale
		var targetHeight: CGFloat = searchBarHeight
		if hasResults {
			targetHeight = (356 * appScale) + searchBarHeight
		}
		if feedbackVisible && !hasResults { targetHeight += 100 * appScale }
		if drawerVisible {
			targetHeight = max(targetHeight, (176 * appScale) + searchBarHeight) + (180 * appScale)
		}

		if let visible = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
			targetWidth = min(targetWidth, visible.width * 0.94)
			targetHeight = min(targetHeight, visible.height * 0.90)
		}

		guard abs(currentWidth - targetWidth) > 0.5 || abs(currentHeight - targetHeight) > 0.5 else {
			return
		}

		let oldFrame = panel.frame
		let newX = oldFrame.midX - (targetWidth / 2.0)
		let newY = oldFrame.maxY - targetHeight
		let newFrame = NSRect(x: newX, y: newY, width: targetWidth, height: targetHeight)

		currentWidth = targetWidth
		currentHeight = targetHeight

		NSAnimationContext.runAnimationGroup { context in
			context.duration = 0.12
			context.timingFunction = CAMediaTimingFunction(name: .easeOut)
			panel.animator().setFrame(newFrame, display: true)
		}
	}

	func windowDidResignKey(_ notification: Notification) {
		if feedback.isTrackingExit {
			// The previous frontmost app may be one of the targets. Keep the result visible
			// when macOS transfers focus to another app as the target exits.
			return
		}
		guard !feedback.isTargetingFinder && feedback.shortcutOperation == nil &&
			!commandRunner.isRunning && !QuickLookController.shared.isVisible else { return }
		hide(restorePreviousApp: false)
	}

	private func positionOnActiveScreen() {
		let mouseLocation = NSEvent.mouseLocation
		let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
			?? NSScreen.main
			?? NSScreen.screens.first

		guard let screen = activeScreen else { return }
		let visible = screen.visibleFrame
		let x = visible.midX - (currentWidth / 2.0)
		let topOffset = visible.height * 0.22
		let y = visible.maxY - topOffset - currentHeight
		panel.setFrame(NSRect(x: x, y: y, width: currentWidth, height: currentHeight), display: true)
	}
}

extension Notification.Name {
	static let riffRaffDidShowLauncher = Notification.Name("RiffRaffDidShowLauncher")
}
