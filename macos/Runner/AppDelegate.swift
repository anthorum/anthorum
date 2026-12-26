import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var statusItem: NSStatusItem?
  /// Files Finder asked Anthorum to open (a double-clicked .anthorumshare), kept
  /// until Dart drains them over `org.anthorum.app/open` (lib/open_requests.dart).
  private var pendingOpenFiles: [String] = []
  private var openChannel: FlutterMethodChannel?
  /// Held while the app works, so App Nap leaves a hidden window at full speed
  /// (lib/stay_awake.dart, which counts the jobs).
  private var activity: NSObjectProtocol?

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    pendingOpenFiles.append(contentsOf: filenames)
    openChannel?.invokeMethod("filesAvailable", arguments: nil)
    sender.reply(toOpenOrPrint: .success)
  }

  // applicationShouldTerminate stays Flutter's own: it asks Dart first
  // (System.requestAppExit). Never answer .terminateLater here, its modal run
  // loop can block channel replies.

  // Closing the window keeps the process alive so the worker isolate and the
  // 25 s sync poll keep running; the status item is the way back in.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    // The Anthorum mark as a template image (owner, 2026-12-21): black + alpha,
    // so macOS tints it white or black like every other menu bar icon instead
    // of showing the coloured app tile. Rendered by design/figcraft/app_icon.py.
    if let mark = NSImage(named: "MenuBarIcon") {
      mark.size = NSSize(width: 18, height: 18)
      mark.isTemplate = true
      item.button?.image = mark
      item.button?.toolTip = "Anthorum"
    } else {
      item.button?.title = "A"
    }

    let menu = NSMenu()
    menu.addItem(
      NSMenuItem(title: "Open Anthorum", action: #selector(openMainWindow), keyEquivalent: "o"))
    menu.addItem(NSMenuItem.separator())
    menu.addItem(
      NSMenuItem(title: "Quit Anthorum", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    item.menu = menu
    statusItem = item
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "org.anthorum.app/open", binaryMessenger: controller.engine.binaryMessenger)
      channel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "pendingFiles", let self = self else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(self.pendingOpenFiles)
        self.pendingOpenFiles.removeAll()
      }
      openChannel = channel
      FlutterMethodChannel(
        name: "org.anthorum.app/awake", binaryMessenger: controller.engine.binaryMessenger
      ).setMethodCallHandler { [weak self] call, result in
        guard let self = self, call.method == "begin" || call.method == "end" else {
          result(FlutterMethodNotImplemented)
          return
        }
        if let held = self.activity {
          ProcessInfo.processInfo.endActivity(held)
          self.activity = nil
        }
        if call.method == "begin" {
          self.activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: call.arguments as? String ?? "Working")
        }
        result(nil)
      }
    }
    super.applicationDidFinishLaunching(notification)
    // Started at login (lib/login_start.dart): stay in the menu bar.
    if CommandLine.arguments.contains("--hidden") {
      DispatchQueue.main.async { [weak self] in
        self?.mainFlutterWindow?.orderOut(nil)
      }
    }
  }

  // Reopen via the Dock icon too, matching the status item.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag { openMainWindow() }
    return true
  }

  @objc private func openMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    for window in NSApp.windows where window is MainFlutterWindow {
      window.makeKeyAndOrderFront(nil)
      return
    }
    NSApp.windows.first?.makeKeyAndOrderFront(nil)
  }
}
