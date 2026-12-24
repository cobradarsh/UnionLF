import Network
import WebKit

extension WKWebsiteDataStore {
    /// iOS 16's web views cannot be given a proxy: pages are loaded directly.
    public var proxyConfigurations: [ProxyConfiguration] { get { [] } set {} }
}
