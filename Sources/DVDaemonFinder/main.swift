import FinderSync
import Foundation

// The host app only carries the Finder extension and never needs to run.
// Opening it by hand shows the system's extension settings.
FIFinderSyncController.showExtensionManagementInterface()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
