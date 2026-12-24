import AuthenticationServices
import _AuthenticationServices_SwiftUI

@_silgen_name("encore_callback_scheme") private func scheme(_ callback: ASWebAuthenticationSession.Callback) -> NSString

extension WebAuthenticationSession {
    /// iOS 16 cannot send the extra header fields.
    @MainActor public func authenticate(using url: URL, callback: ASWebAuthenticationSession.Callback, preferredBrowserSession: BrowserSession? = nil,
                                        additionalHeaderFields: [String: String]) async throws -> URL {
        try await authenticate(using: url, callbackURLScheme: scheme(callback) as String, preferredBrowserSession: preferredBrowserSession)
    }
}
