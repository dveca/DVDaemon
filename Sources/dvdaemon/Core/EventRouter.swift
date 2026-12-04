import ApplicationServices
import CoreGraphics
import Foundation

// Owns the single event tap and passes each event to the interested handlers.
final class EventRouter {
	private let handlers: [EventHandler]
	private var tap: CFMachPort?

	init(handlers: [EventHandler]) {
		self.handlers = handlers
	}

	func apply(_ config: AppConfig) {
		handlers.forEach { $0.apply(config) }
	}

	func start() -> Bool {
		var mask = CGEventMask(0)
		for type in handlers.flatMap({ $0.eventTypes }) {
			mask |= CGEventMask(1) << type.rawValue
		}
		// A C callback cannot capture context, so self travels in userInfo.
		let callback: CGEventTapCallBack = { _, type, event, refcon in
			let router = Unmanaged<EventRouter>.fromOpaque(refcon!).takeUnretainedValue()
			return router.dispatch(type: type, event: event)
		}
		guard let tap = CGEvent.tapCreate(
			tap: .cgSessionEventTap,
			place: .headInsertEventTap,
			options: .defaultTap,
			eventsOfInterest: mask,
			callback: callback,
			userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
			return false
		}
		self.tap = tap
		let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
		CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
		CGEvent.tapEnable(tap: tap, enable: true)
		return true
	}

	private func dispatch(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
		let pass = Unmanaged.passUnretained(event)
		// macOS can disable a tap. Re-enable it, unless permission was revoked.
		if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
			if !AXIsProcessTrusted() {
				log("Accessibility permission was revoked; exiting")
				exit(1)
			}
			handlers.forEach { $0.reset() }
			if let tap = tap {
				CGEvent.tapEnable(tap: tap, enable: true)
			}
			return pass
		}
		for handler in handlers where handler.eventTypes.contains(type) {
			if handler.handle(type: type, event: event) {
				return nil
			}
		}
		return pass
	}
}
