// What an app asks about its controls in Control Center (iOS 18): there are none. EncoreApps16 has the rest of ControlCenter.
import AppIntents
import WidgetKit

public struct ControlInfo: Identifiable, Hashable {
    public let kind: String
    public var id: String { kind }
    public func configurationIntent<Intent: ControlConfigurationIntent>(of intentType: Intent.Type = Intent.self) -> Intent? { nil }
}
/// ControlCenter.currentControls(), as it is called: apps look the method up in the class through this.
@_silgen_name("$s9WidgetKit13ControlCenterC15currentControlsSayAA0C4InfoVGyYaKFTj")
public func currentControls() async throws -> [ControlInfo] { [] }

extension WidgetInfo {
    /// iOS 16 does not keep the settings of a widget as an app intent.
    public func widgetConfigurationIntent<Intent: WidgetConfigurationIntent>(of intentType: Intent.Type = Intent.self) -> Intent? { nil }
}
extension WidgetLocation {
    /// One more number of EncoreApps16's; iOS 16 shows widgets nowhere else than on the Home and Lock Screen.
    public static var standBy: WidgetLocation { unsafeBitCast(3, to: WidgetLocation.self) }
}
