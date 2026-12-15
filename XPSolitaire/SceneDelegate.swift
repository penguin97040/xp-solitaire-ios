import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var gameController: GameViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        // The game is drawn in its original light colours whatever the system setting.
        window.overrideUserInterfaceStyle = .light
        let controller = GameViewController(launchOptions: LaunchOptions())
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        gameController = controller
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        gameController?.sceneDidBecomeActive()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        gameController?.sceneWillResignActive()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        gameController?.sceneDidEnterBackground()
    }
}
