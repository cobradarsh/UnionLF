import Network

extension ProxyConfiguration {
    /// EncoreApps16 remembers what a proxy is and uses none, so it does not matter which kind it is.
    public init(socksv5Proxy endpoint: NWEndpoint) { self.init(httpCONNECTProxy: endpoint, tlsOptions: nil) }
}
