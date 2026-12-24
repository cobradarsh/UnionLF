// The PRF extension of passkeys (iOS 18): an app gets a secret that belongs to a passkey. iOS 16 cannot ask a passkey for it, so what the app
// asks for is not passed on, and the answer is as from a passkey that does not have it.
import AuthenticationServices
import CryptoKit

public struct ASAuthorizationPublicKeyCredentialPRFAssertionInput {
    public struct InputValues {
        public let saltInput1: Data
        public let saltInput2: Data?
        public init(saltInput1: Data, saltInput2: Data? = nil) { (self.saltInput1, self.saltInput2) = (saltInput1, saltInput2) }
        public static func saltInput1(_ saltInput1: Data, saltInput2: Data? = nil) -> InputValues { InputValues(saltInput1: saltInput1, saltInput2: saltInput2) }
    }
    public let inputValues: InputValues?
    public let perCredentialInputValues: [Data: InputValues]?
    public static func inputValues(_ inputValues: InputValues, perCredentialInputValues: [Data: InputValues]? = nil) -> ASAuthorizationPublicKeyCredentialPRFAssertionInput {
        .init(inputValues: inputValues, perCredentialInputValues: perCredentialInputValues)
    }
    public static func perCredentialInputValues(_ perCredentialInputValues: [Data: InputValues]) -> ASAuthorizationPublicKeyCredentialPRFAssertionInput {
        .init(inputValues: nil, perCredentialInputValues: perCredentialInputValues)
    }
}
public struct ASAuthorizationPublicKeyCredentialPRFAssertionOutput {
    public let first: SymmetricKey
    public let second: SymmetricKey?
    public init(first: SymmetricKey, second: SymmetricKey?) { (self.first, self.second) = (first, second) }
}
public struct ASAuthorizationPublicKeyCredentialPRFRegistrationInput {
    public typealias InputValues = ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues
    public let inputValues: InputValues?
    public var shouldCheckForSupport: Bool { inputValues == nil }
    public static var checkForSupport: ASAuthorizationPublicKeyCredentialPRFRegistrationInput { .init(inputValues: nil) }
    public static func inputValues(_ inputValues: InputValues) -> ASAuthorizationPublicKeyCredentialPRFRegistrationInput { .init(inputValues: inputValues) }
}
public struct ASAuthorizationPublicKeyCredentialPRFRegistrationOutput {
    public let isSupported: Bool
    public let first: SymmetricKey?
    public let second: SymmetricKey?
    init(isSupported: Bool) { (self.isSupported, first, second) = (isSupported, nil, nil) }
    public init(first: SymmetricKey, second: SymmetricKey?) { (isSupported, self.first, self.second) = (true, first, second) }
    public static var supported: ASAuthorizationPublicKeyCredentialPRFRegistrationOutput { .init(isSupported: true) }
    public static var unsupported: ASAuthorizationPublicKeyCredentialPRFRegistrationOutput { .init(isSupported: false) }
}

extension ASAuthorizationPlatformPublicKeyCredentialAssertionRequest { public var prf: ASAuthorizationPublicKeyCredentialPRFAssertionInput? { get { nil } set {} } }
extension ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest { public var prf: ASAuthorizationPublicKeyCredentialPRFRegistrationInput? { get { nil } set {} } }
extension ASAuthorizationPlatformPublicKeyCredentialAssertion { public var prf: ASAuthorizationPublicKeyCredentialPRFAssertionOutput? { nil } }
extension ASAuthorizationPlatformPublicKeyCredentialRegistration { public var prf: ASAuthorizationPublicKeyCredentialPRFRegistrationOutput? { nil } }
