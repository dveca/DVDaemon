import AppKit
import DVDaemonShared

// One connection per request. launchd starts dvdaemon if it is not running.
func send(_ request: FinderRequest) {
	guard let data = try? JSONEncoder().encode(request) else { return }
	let connection = NSXPCConnection(machServiceName: finderServiceName, options: [])
	connection.remoteObjectInterface = NSXPCInterface(with: FinderBridge.self)
	connection.resume()
	let proxy = connection.remoteObjectProxyWithErrorHandler { error in
		logger.error("cannot reach dvdaemon: \(error.localizedDescription, privacy: .public)")
		NSSound.beep()
		connection.invalidate()
	} as? FinderBridge
	proxy?.perform(data) { reply in
		// dvdaemon beeps and logs its own failures.
		if let result = try? JSONDecoder().decode(FinderReply.self, from: reply), !result.ok {
			logger.error("request failed: \(result.message, privacy: .public)")
		}
		connection.invalidate()
	}
}
