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
	private let hostingView: NSHostingView<LauncherView>
	private let commandRunner: CommandRunnerService
	private let onShow: () -> Void
	private let onHide: () -> Void

	private var previousApp: NSRunningApplication?
	private var currentWidth: CGFloat = 620
	private var currentHeight: CGFloat = 64

	var isVisible: Bool {
		panel.isVisible
	}

	init(
		rootView: LauncherView,
		commandRunner: CommandRunnerService,
		onShow: @escaping () -> Void,
		onHide: @escaping () -> Void
	) {
		self.commandRunner = commandRunner
		self.onShow = onShow
		self.onHide = onHide

		let initialRect = NSRect(x: 0, y: 0, width: 620, height: 64)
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

		let hostingView = NSHostingView(rootView: rootView)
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

		positionOnActiveScreen()
		panel.makeKeyAndOrderFront(nil)
		onShow()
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

	func updateSize(hasResults: Bool, drawerVisible: Bool) {
		let targetWidth: CGFloat = hasResults ? 720 : 620
		var targetHeight: CGFloat = 64
		if hasResults {
			targetHeight = 420
		}
		if drawerVisible {
			targetHeight = max(targetHeight, 240) + 180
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
		guard !commandRunner.isRunning && !QuickLookController.shared.isVisible else { return }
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
