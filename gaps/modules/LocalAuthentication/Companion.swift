import LocalAuthentication

extension LADomainStateCompanion {
    /// Only gaps/Methods.m makes these objects, and iOS 16 unlocks nothing with another device of the user's.
    public var availableCompanionTypes: Set<LACompanionType> { [] }
}
