import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // Retained for the window's lifetime so its method-channel handler stays alive.
  private let workspaceBookmarkPlugin = WorkspaceBookmarkPlugin()
  // Retained so its handler stays alive (test-only window sizing channel).
  private var testWindowChannel: FlutterMethodChannel?

  // Opt in per launch. Explicit Quit still reaches the existing flush guard.
  override func performClose(_ sender: Any?) {
    if CommandLine.arguments.contains("--keep-running"),
      !NSEvent.modifierFlags.contains(.shift), attachedSheet == nil {
      miniaturize(sender)
      return
    }
    super.performClose(sender)
  }

  override func awakeFromNib() {
    let profile = ProcessInfo.processInfo.environment["GETMAN_PROFILE_STARTUP"] == "1"
    let start = DispatchTime.now().uptimeNanoseconds
    // Restore geometry before attaching Flutter so the engine starts at
    // the final viewport size, without a synchronous intermediate draw.
    self.animationBehavior = .none

    // Remember the window's size and position across launches. `setFrameUsingName`
    // restores the frame saved from a previous session (no-op on first run, so the
    // XIB default size above still applies), and `setFrameAutosaveName` makes AppKit
    // persist the frame to NSUserDefaults whenever the user resizes or moves it.
    // A synthetic desktop session must not replace the user's saved frame.
    let environment = ProcessInfo.processInfo.environment
    #if GETMAN_PERFORMANCE
      // Background soak runs own a disposable window. Never ask AppKit to
      // activate it or leave a pane in front of the user's current work.
      if environment["GETMAN_PERF_BACKGROUND"] == "1" {
        NSApp.setActivationPolicy(.accessory)
        self.ignoresMouseEvents = true
        self.alphaValue = 0
        self.isRestorable = false
        DispatchQueue.main.async { [weak self] in self?.orderOut(nil) }
      }
    #endif
    if environment["GETMAN_TEST_WINDOW"] != "1" && environment["GETMAN_PERF_MODE"] == nil {
      let autosaveName = NSWindow.FrameAutosaveName("GetmanMainWindow")
      _ = self.setFrameUsingName(autosaveName)
      _ = self.setFrameAutosaveName(autosaveName)
    }

    let windowFrame = self.frame
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: false)
    let ready = DispatchTime.now().uptimeNanoseconds
    RegisterGeneratedPlugins(registry: flutterViewController)
    if profile {
      let end = DispatchTime.now().uptimeNanoseconds
      NSLog("Getman startup window_us=%llu plugins_us=%llu", (ready-start)/1000, (end-ready)/1000)
    }
    workspaceBookmarkPlugin.register(
      registrar: flutterViewController.registrar(forPlugin: "WorkspaceBookmarkPlugin"))

    // Test-only channel: lets E2E integration tests set the real window size so
    // they run at a deterministic desktop size at NATIVE scale (real responsive
    // layout), instead of faking it via the device pixel ratio. No normal app
    // launch uses this channel — it's a no-op unless a test calls it.
    let channel = FlutterMethodChannel(
      name: "getman/test_window",
      binaryMessenger: flutterViewController.registrar(forPlugin: "TestWindow").messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      #if DEBUG
        if call.method == "activate" {
          // A hidden/occluded window stops live integration-test frame pumps.
          // Only the test harness requests activation during its own lifetime.
          self?.makeKeyAndOrderFront(nil)
          NSApp.activate(ignoringOtherApps: true)
          result(nil)
          return
        }
      #endif
      #if GETMAN_PERFORMANCE
        // Hide only this disposable benchmark process. This is the final
        // idle measurement. Neither the runner nor the app restores focus.
        if call.method == "hide", environment["GETMAN_PERF_MODE"] == "session" {
          NSApp.hide(nil)
          result(nil)
          return
        }
      #endif
      guard call.method == "setContentSize",
        let args = call.arguments as? [String: Any],
        let width = args["width"] as? Double,
        let height = args["height"] as? Double
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      // A direct Flutter integration test can bypass run_scripts_macos.sh.
      // Detach autosaving before applying its first synthetic window size.
      if let window = self, !window.frameAutosaveName.isEmpty {
        _ = window.setFrameAutosaveName(NSWindow.FrameAutosaveName(""))
      }
      self?.setContentSize(NSSize(width: width, height: height))
      self?.center()
      #if DEBUG
        // Integration tests need an active window for live frame callbacks.
        // Activation belongs to this test-only resize request, never launch.
        self?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
      #endif
      result(nil)
    }
    testWindowChannel = channel

    super.awakeFromNib()
  }
}

/// Bridges macOS security-scoped bookmark creation/resolution so the sandboxed
/// app can keep writing to a user-chosen workspace folder across launches.
///
/// The folder grant from `NSOpenPanel` is alive only for the picking session;
/// to write on a later launch the app must persist a security-scoped bookmark
/// (entitlement `com.apple.security.files.bookmarks.app-scope`) and re-acquire
/// access from it. Channel: `getman/workspace_bookmark`.
class WorkspaceBookmarkPlugin {
  static let channelName = "getman/workspace_bookmark"

  // URLs we hold security-scoped access to for the process lifetime. Released
  // implicitly on exit; never grows beyond the single active workspace.
  private var accessing: [URL] = []
  // Resolving a moved folder may involve disk or a network volume. Serialize
  // bookmark work here and deliver Flutter results on the platform thread.
  private let bookmarks = DispatchQueue(label: "getman.bookmarks", qos: .userInitiated)

  func register(registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: WorkspaceBookmarkPlugin.channelName, binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickDirectory":
      pickDirectory(result: result)
    case "resolveBookmark":
      guard let args = call.arguments as? [String: Any],
        let bookmark = args["bookmark"] as? String
      else {
        result(nil)
        return
      }
      resolveBookmark(base64: bookmark, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func pickDirectory(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    panel.prompt = "Choose"
    panel.message = "Choose workspace folder"

    guard panel.runModal() == .OK, let url = panel.url else {
      result(nil)
      return
    }
    bookmarks.async {
      let data = try? url.bookmarkData(
        options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
      DispatchQueue.main.async {
        var location = ["path": url.path]
        // The panel grant remains valid this session even if creation failed.
        location["bookmark"] = data?.base64EncodedString()
        result(location)
      }
    }
  }

  private func resolveBookmark(base64: String, result: @escaping FlutterResult) {
    bookmarks.async {
      var stale = false
      guard let data = Data(base64Encoded: base64),
        let url = try? URL(
          resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil,
          bookmarkDataIsStale: &stale),
        url.startAccessingSecurityScopedResource()
      else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      let refreshed = stale ? try? url.bookmarkData(
        options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil
      ) : nil
      DispatchQueue.main.async { [stale] in
        self.accessing.append(url)
        var location: [String: Any] = ["path": url.path, "stale": stale]
        location["bookmark"] = refreshed?.base64EncodedString()
        result(location)
      }
    }
  }
}
