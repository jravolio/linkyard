import Foundation

enum LinkRouting {
    struct RuleOpen: Equatable {
        let rule: Rule
        var urls: [URL]
    }

    struct Route {
        var appURLs: [URL] = []
        var received: [URL] = []
        var ruleOpens: [RuleOpen] = []
        var pickerURLs: [URL] = []
    }

    static func route(
        _ urls: [URL],
        rewrites: [Rewrite] = [],
        hasApp: (URL) -> Bool = { _ in false },
        removingTrackingParameters: Bool = false,
        rules: [Rule],
        sourceBundleID: String?,
        windowTitle: () -> String?,
        bypassRules: Bool
    ) -> Route {
        var route = Route()

        for unwrapped in urls.compactMap(unwrap) {
            let url: URL
            switch bypassRules ? .link(unwrapped) : rewrites.destination(of: unwrapped, hasApp: hasApp) {
            case .app(let appURL):
                route.appURLs.append(appURL)
                continue
            case .link(let link):
                url = removingTrackingParameters ? TrackingParameters.removing(from: link) : link
            }
            route.received.append(url)

            let rule = bypassRules ? nil : rules.first {
                $0.matches(url.absoluteString, sourceBundleID: sourceBundleID, windowTitle: windowTitle)
            }

            if let rule {
                if let index = route.ruleOpens.firstIndex(where: { $0.rule == rule }) {
                    route.ruleOpens[index].urls.append(url)
                } else {
                    route.ruleOpens.append(RuleOpen(rule: rule, urls: [url]))
                }
            } else {
                route.pickerURLs.append(url)
            }
        }

        return route
    }

    private static func unwrap(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "linkyard", url.host?.lowercased() == "open" else {
            return url
        }

        guard let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let data = Data(base64Encoded: encoded),
              let string = String(data: data, encoding: .utf8),
              let decoded = URL(string: string),
              ["http", "https"].contains(decoded.scheme?.lowercased())
        else {
            return nil
        }

        return decoded
    }
}

struct PickerLinks {
    private(set) var urls: [URL] = []
    private(set) var isPreview = false
    private(set) var openID = 0

    @discardableResult
    mutating func receive(_ newURLs: [URL], isPreview: Bool, pickerIsOpen: Bool) -> Bool {
        let joins = pickerIsOpen && !isPreview && !self.isPreview
        if !joins {
            urls = []
            self.isPreview = isPreview
            openID += 1
        }

        for url in newURLs where !urls.contains(url) {
            urls.append(url)
        }
        return joins
    }
}
