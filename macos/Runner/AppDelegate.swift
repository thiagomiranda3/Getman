import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    #if GETMAN_PERFORMANCE
      // The background memory probe deliberately orders its only window out.
      // Its host owns the process and waits for the final checkpoint.
      if ProcessInfo.processInfo.environment["GETMAN_PERF_BACKGROUND"] == "1" {
        return false
      }
    #endif
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
