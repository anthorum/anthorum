import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // A PDF or e-book opened from another app (lib/open_requests.dart).
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    OpenedFiles.shared.take(connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    OpenedFiles.shared.take(URLContexts)
  }
}
