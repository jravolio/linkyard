import Foundation

enum TrackingParameters {
    static let settingKey = "removeTrackingParameters"

    static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "igshid",
        "yclid", "twclid", "ttclid", "li_fat_id", "_hsenc", "_hsmsi", "mkt_tok", "oly_anon_id", "oly_enc_id",
        "vero_id", "wickedid",
    ]

    static func cleaned(_ urls: [URL], in defaults: UserDefaults = .standard) -> [URL] {
        defaults.bool(forKey: settingKey) ? urls.map(removing(from:)) : urls
    }

    static func removing(from url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems else {
            return url
        }

        let kept = items.filter { !isTracking($0.name) }
        guard kept.count < items.count else {
            return url
        }

        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url ?? url
    }

    private static func isTracking(_ percentEncodedName: String) -> Bool {
        let name = (percentEncodedName.removingPercentEncoding ?? percentEncodedName).lowercased()
        return name.hasPrefix("utm_") || names.contains(name)
    }
}
