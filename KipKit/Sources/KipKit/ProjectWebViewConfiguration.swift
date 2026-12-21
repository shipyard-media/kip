import WebKit

/// The web view the viewer and the Mac's page checker share: files from the project, nothing
/// kept between visits, and no way to reach devices on your own network.
@MainActor
public enum ProjectWebViewConfiguration {
    public static let unavailable = String(localized: "Kip couldn't protect your local network, so it didn't open this preview.")

    public static func make(handler: any WKURLSchemeHandler) async -> WKWebViewConfiguration? {
        make(handler: handler, rules: await localNetworkRules())
    }

    static func make(handler: any WKURLSchemeHandler, rules: WKContentRuleList?) -> WKWebViewConfiguration? {
        guard let rules else { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(handler, forURLScheme: PreviewURL.scheme)
        config.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        config.userContentController.add(rules)
        return config
    }

    /// Pages run code the agent wrote. They may load things from the internet, as any page
    /// does, but not from your Mac itself or other devices on your network.
    private static var compiled: WKContentRuleList?

    private static func localNetworkRules() async -> WKContentRuleList? {
        if let compiled { return compiled }
        // WebKit's patterns have no "or", so one rule per kind of address.
        let hosts = [
            #"localhost[:/?#]"#, #"localhost$"#, #"[^/]*\.localhost[:/?#]"#, #"[^/]*\.localhost$"#,
            #"127\."#, #"0\."#, #"10\."#, #"192\.168\."#,
            #"172\.1[6-9]\."#, #"172\.2[0-9]\."#, #"172\.3[01]\."#, #"169\.254\."#,
            #"100\.6[4-9]\."#, #"100\.[7-9][0-9]\."#, #"100\.1[01][0-9]\."#, #"100\.12[0-7]\."#,
            #"\["#, #"[^/]*\.local[:/?#]"#, #"[^/]*\.local$"#, #"[^/]*\.ts\.net[:/?#]"#, #"[^/]*\.ts\.net$"#,
            #"[^/]*\.internal[:/?#]"#, #"[^/]*\.internal$"#, #"[^/]*\.lan[:/?#]"#, #"[^/]*\.lan$"#,
            #"[^/]*\.home\.arpa[:/?#]"#, #"[^/]*\.home\.arpa$"#,
        ]
        let rules = hosts.map { host in
            ["trigger": ["url-filter": "^[a-z]+://" + host], "action": ["type": "block"]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else { return nil }
        let list = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "kip-preview-local-network-2", encodedContentRuleList: json)
        compiled = list
        return list
    }
}
