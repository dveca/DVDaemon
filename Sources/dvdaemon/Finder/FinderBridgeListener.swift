import DVDaemonShared
import Foundation
import Security

private let maxRequestBytes = 8 * 1024

// Accepts only the installed extension. Its code hash is read on every
// connection, because each rebuild changes it.
private func extensionRequirement() -> String? {
	var code: SecStaticCode?
	let url = URL(fileURLWithPath: installedExtensionPath) as CFURL
	guard SecStaticCodeCreateWithPath(url, [], &code) == errSecSuccess, let staticCode = code else { return nil }
	var information: CFDictionary?
	guard SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
		let dictionary = information as? [String: Any],
		let hash = dictionary[kSecCodeInfoUnique as String] as? Data else { return nil }
	let hex = hash.map { String(format: "%02x", $0) }.joined()
	return "identifier \"\(finderExtensionID)\" and cdhash H\"\(hex)\""
}

private final class BridgeEndpoint: NSObject, FinderBridge {
	private let actions: FinderActions

	init(_ actions: FinderActions) {
		self.actions = actions
	}

	func perform(_ request: Data, reply: @escaping (Data) -> Void) {
		let answer = { (result: FinderReply) in
			reply((try? JSONEncoder().encode(result)) ?? Data())
		}
		guard request.count <= maxRequestBytes,
			let decoded = try? JSONDecoder().decode(FinderRequest.self, from: request) else {
			answer(FinderReply(ok: false, message: "bad request"))
			return
		}
		DispatchQueue.main.async {
			self.actions.handle(decoded, completion: answer)
		}
	}
}

final class FinderBridgeListener: NSObject, NSXPCListenerDelegate {
	private let listener = NSXPCListener(machServiceName: finderServiceName)
	private let actions: FinderActions

	init(actions: FinderActions) {
		self.actions = actions
	}

	func start() {
		listener.delegate = self
		listener.resume()
	}

	func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
		guard let requirement = extensionRequirement() else {
			log("warning: finder: cannot read the signature of \(installedExtensionPath); rejecting")
			return false
		}
		connection.setCodeSigningRequirement(requirement)
		connection.exportedInterface = NSXPCInterface(with: FinderBridge.self)
		connection.exportedObject = BridgeEndpoint(actions)
		connection.resume()
		return true
	}
}
