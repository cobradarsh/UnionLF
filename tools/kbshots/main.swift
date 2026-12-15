// kbshots: a one-screen app for the Simulator. It puts the cursor in a text box so the REAL iOS keyboard comes up,
// and writes down where iOS says the keyboard is (Documents/kb.json). .github/workflows/kbshots.yml photographs it;
// tools/make_test_chats.py pastes those keyboards into made-up chats for the chat reader's checks.
// Launch arguments: -text "words already typed"   -bar 0 (no suggestion bar)   -ret send (a Send key)
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        c.delegateClass = SceneDelegate.self
        return c
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = Screen()
        w.makeKeyAndVisible()
        window = w
    }
}

final class Screen: UIViewController {
    private let field = UITextField()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let d = UserDefaults.standard                      // launch arguments land here
        field.placeholder = "Message"
        field.borderStyle = .roundedRect
        field.text = d.string(forKey: "text") ?? ""
        if d.string(forKey: "bar") == "0" {
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            if #available(iOS 17.0, *) { field.inlinePredictionType = .no }
        }
        if d.string(forKey: "ret") == "send" { field.returnKeyType = .send }
        field.frame = CGRect(x: 16, y: 140, width: view.bounds.width - 32, height: 40)
        field.autoresizingMask = [.flexibleWidth]
        view.addSubview(field)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown(_:)),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        field.becomeFirstResponder()
    }

    @objc private func keyboardShown(_ n: Notification) {
        guard let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let s = UIScreen.main.bounds
        let line = "{\"screen\": [\(s.width), \(s.height)], \"scale\": \(UIScreen.main.scale), "
                 + "\"keyboard\": [\(f.minX), \(f.minY), \(f.width), \(f.height)], "
                 + "\"ios\": \"\(UIDevice.current.systemVersion)\"}"
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kb.json")
        try? line.write(to: url, atomically: true, encoding: .utf8)
        print(line)
    }
}
