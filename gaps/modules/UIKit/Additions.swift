import UIKit

// MARK: - Traits

/// EncoreApps16 answers UITraitCollection.sceneCaptureState.
public struct UITraitSceneCaptureState: UITraitDefinition {
    public static let defaultValue = UISceneCaptureState.unspecified
    public static let name = "SceneCaptureState"
    public static let identifier = "UITraitSceneCaptureState"
    public static let affectsColorAppearance = false
    public static let _defaultValueRepresentsUnspecified = true
    public static let _isPrivate = false
}

// MARK: - Scenes

public struct UISceneSessionActivationRequest: Hashable {
    public let role: UISceneSession.Role
    public let session: UISceneSession?
    public var userActivity: NSUserActivity?
    public var options: UIScene.ActivationRequestOptions?
    public init(role: UISceneSession.Role = .windowApplication, userActivity: NSUserActivity? = nil, options: UIScene.ActivationRequestOptions? = nil) {
        (self.role, session, self.userActivity, self.options) = (role, nil, userActivity, options)
    }
    public init(session: UISceneSession, userActivity: NSUserActivity? = nil, options: UIScene.ActivationRequestOptions? = nil) {
        (role, self.session, self.userActivity, self.options) = (session.role, session, userActivity, options)
    }
}
extension UIApplication {
    public func activateSceneSession(for request: UISceneSessionActivationRequest, errorHandler: ((any Error) -> Void)? = nil) {
        requestSceneSessionActivation(request.session, userActivity: request.userActivity, options: request.options, errorHandler: errorHandler)
    }
}

// MARK: - Transitions

extension UIViewController.Transition.ZoomOptions {
    /// Screens do not grow out of a view on iOS 16.
    public var alignmentRectProvider: ((_ context: AlignmentRectContext) -> CGRect?)? { get { nil } set {} }
}

// MARK: - "Nothing here"

/// Its text, in the middle.
public struct UIContentUnavailableConfiguration: UIContentConfiguration, Hashable {
    public var text: String?
    public static func empty() -> UIContentUnavailableConfiguration { UIContentUnavailableConfiguration() }
    public func makeContentView() -> any UIView & UIContentView { EncoreTextView(self) }
    public func updated(for state: any UIConfigurationState) -> UIContentUnavailableConfiguration { self }
}
private final class EncoreTextView: UILabel, UIContentView {
    var configuration: any UIContentConfiguration { didSet { show() } }
    init(_ configuration: UIContentUnavailableConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        (font, textColor, textAlignment, numberOfLines) = (.preferredFont(forTextStyle: .headline), .secondaryLabel, .center, 0)
        show()
    }
    required init?(coder: NSCoder) { nil }
    private func show() { text = (configuration as? UIContentUnavailableConfiguration)?.text }
}

private final class EncoreShown {
    let configuration: any UIContentConfiguration, view: UIView
    init(_ configuration: any UIContentConfiguration, _ view: UIView) { (self.configuration, self.view) = (configuration, view) }
}
@MainActor private var shownKey: UInt8 = 0
extension UIViewController {
    public var contentUnavailableConfiguration: (any UIContentConfiguration)? {
        get { (objc_getAssociatedObject(self, &shownKey) as? EncoreShown)?.configuration }
        set {
            (objc_getAssociatedObject(self, &shownKey) as? EncoreShown)?.view.removeFromSuperview()
            let shown = newValue.map { EncoreShown($0, $0.makeContentView()) }
            objc_setAssociatedObject(self, &shownKey, shown, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            guard let new = shown?.view, let view else { return }
            new.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(new)
            NSLayoutConstraint.activate([
                new.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor), new.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
                new.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            ])
        }
    }
}
