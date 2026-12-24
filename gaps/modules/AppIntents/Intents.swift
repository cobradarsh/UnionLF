// What iOS 17 and 18 added to app intents, as far as an app builds or answers something with it.
import AppIntents
import Foundation

extension IntentParameter where Value.ValueType == String {
    // iOS 16's own needs a title. Its declaration in Apple's SDK takes only constants; this one says what it is in the library.
    @_silgen_name("$s10AppIntents15IntentParameterCAASS9ValueTypeRtzrlE5title11description7default12inputOptions07requestE6Dialog0J18ConnectionBehaviorACyxG10Foundation23LocalizedStringResourceV_AOSg09UnwrappedF0QzSgYtSSAAE0c5InputK0VSgAA0cM0VSgAA0unO0OYttcfC")
    private convenience init(titled title: LocalizedStringResource, description: LocalizedStringResource?, default value: Value.UnwrappedType?,
                             inputOptions: String.IntentInputOptions?, requestValueDialog: IntentDialog?, inputConnectionBehavior: InputConnectionBehavior)

    @_silgen_name("$s10AppIntents15IntentParameterCAASS9ValueTypeRtzrlE11description7default12inputOptions07requestE6Dialog0I18ConnectionBehaviorACyxG10Foundation23LocalizedStringResourceVSg_09UnwrappedF0QzSgYtSSAAE0c5InputJ0VSgAA0cL0VSgAA0tmN0OYttcfC")
    public convenience init(encoreDescription description: LocalizedStringResource?, default value: Value.UnwrappedType?,
                            inputOptions: String.IntentInputOptions?, requestValueDialog: IntentDialog?, inputConnectionBehavior: InputConnectionBehavior) {
        self.init(titled: "Text", description: description, default: value, inputOptions: inputOptions, requestValueDialog: requestValueDialog, inputConnectionBehavior: inputConnectionBehavior)
    }
}

/// An intent that says how far it is. iOS 16 shows that nowhere, so nothing is kept.
public protocol ProgressReportingIntent: AppIntent {}
extension ProgressReportingIntent { public var progress: Progress { Progress() } }

extension URLRepresentableEnum {
    /// Nothing in iOS 16 opens addresses for the cases of an enum.
    public var urlRepresentationParameter: String? { nil }
}
extension ControlConfigurationIntent {
    /// Never called, not even by iOS 18: it only says what a control shows.
    public func perform() async throws -> Never { fatalError("the settings of a control are not performed") }
}
