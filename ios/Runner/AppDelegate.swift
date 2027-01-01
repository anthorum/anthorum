import BackgroundTasks
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  static let vaultSyncTaskId = "org.anthorum.app.vault-sync"
  private var backgroundEngine: FlutterEngine?
  private var powerChannel: FlutterMethodChannel?
  private var deviceChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: Self.vaultSyncTaskId, using: nil
    ) { task in
      guard let processing = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self.runVaultSync(processing)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    scheduleVaultSync()
    super.applicationDidEnterBackground(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerPowerChannel(engineBridge.applicationRegistrar.messenger())
    registerDeviceChannel(engineBridge.applicationRegistrar.messenger())
    OpenedFiles.shared.register(engineBridge.applicationRegistrar.messenger())
  }

  // The name paired devices show for this one: the name the owner gave it
  // (iOS 15 and older) or, on iOS 16+ without Apple's device-name
  // entitlement, its kind ("iPhone", "iPad"). Same method as Android's.
  private func registerDeviceChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.anthorum.app/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "deviceName" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(UIDevice.current.name)
    }
    deviceChannel = channel
  }

  // Battery mode (LSP.16b): Low Power Mode and the battery level, so the Dart
  // side can drop Typst compiles. Same channel and keys as Android's PowerBridge.
  private func registerPowerChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.anthorum.app/power", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "powerState" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let device = UIDevice.current
      device.isBatteryMonitoringEnabled = true
      var state: [String: Any] = [
        "saver": ProcessInfo.processInfo.isLowPowerModeEnabled,
        "charging": device.batteryState == .charging || device.batteryState == .full,
      ]
      let level = device.batteryLevel  // -1 when unknown (simulator)
      if level >= 0 { state["level"] = Int((level * 100).rounded()) }
      result(state)
    }
    powerChannel = channel
  }

  private func scheduleVaultSync() {
    let request = BGProcessingTaskRequest(identifier: Self.vaultSyncTaskId)
    request.requiresNetworkConnectivity = true
    // Submitting again while one is pending just replaces it.
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      NSLog("Anthorum: could not schedule vault sync: \(error)")
    }
  }

  // Opportunistic catch-up, not a service: iOS runs this when it chooses
  // (typically charging + idle) and can expire it mid-run. The Dart side is a
  // single conservative pass (vaultServiceMain, shared with Android) whose
  // sync checkpoints make an expiration lose minutes of progress, not data.
  private func runVaultSync(_ task: BGProcessingTask) {
    scheduleVaultSync()  // keep a next run queued
    guard backgroundEngine == nil else {
      task.setTaskCompleted(success: false)
      return
    }
    let engine = FlutterEngine(name: "anthorum-vault-sync", project: nil, allowHeadlessExecution: true)
    guard
      engine.run(
        withEntrypoint: "vaultServiceMain",
        libraryURI: "package:anthorum/vault_service.dart"
      )
    else {
      task.setTaskCompleted(success: false)
      return
    }
    GeneratedPluginRegistrant.register(with: engine)
    backgroundEngine = engine

    var finished = false
    // expirationHandler arrives on a background queue; the engine must die on
    // the main thread, which also serializes the two finish paths.
    let finish: (Bool) -> Void = { success in
      DispatchQueue.main.async {
        guard !finished else { return }
        finished = true
        engine.destroyContext()
        self.backgroundEngine = nil
        task.setTaskCompleted(success: success)
      }
    }
    // Same completion signal the Android worker listens for, on the same
    // channel name the Dart entrypoint already invokes.
    let channel = FlutterMethodChannel(
      name: "org.anthorum.app/saf", binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "backgroundDone" {
        result(nil)
        finish(call.arguments as? Bool ?? false)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    task.expirationHandler = { finish(false) }
  }
}

/// Files other apps open with Anthorum, kept until Dart drains them over
/// `org.anthorum.app/open` (lib/open_requests.dart).
final class OpenedFiles {
  static let shared = OpenedFiles()
  private var pending: [String] = []
  private var channel: FlutterMethodChannel?

  func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.anthorum.app/open", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "pendingFiles", let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self.pending)
      self.pending.removeAll()
    }
    self.channel = channel
  }

  /// iOS puts a copy in Documents/Inbox; it moves to a temporary folder, so
  /// that nothing of it stays with the app's own files.
  func take(_ contexts: Set<UIOpenURLContext>) {
    for context in contexts where context.url.isFileURL {
      let url = context.url
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("open", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
      let copy = folder.appendingPathComponent(url.lastPathComponent)
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if url.path.contains("/Documents/Inbox/") {
          try FileManager.default.moveItem(at: url, to: copy)
        } else {
          try FileManager.default.copyItem(at: url, to: copy)
        }
        pending.append(copy.path)
      } catch {
        NSLog("Anthorum: could not take the opened file: \(error)")
        // Dart tries it where it is, and says so when that fails too.
        pending.append(url.path)
      }
    }
    if !pending.isEmpty {
      channel?.invokeMethod("filesAvailable", arguments: nil)
    }
  }
}
