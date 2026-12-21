import Foundation

enum LinkRouting {
    struct RuleOpen: Equatable {
        let url: URL
        let rule: Rule
    }

    struct Route: Equatable {
        var ruleOpens: [RuleOpen] = []
        var pickerURLs: [URL] = []
    }

    static func route(_ urls: [URL], rules: [Rule], sourceBundleID: String?, windowTitle: () -> String?, bypassRules: Bool) -> Route {
        var route = Route()

        for url in urls.compactMap(unwrap) {
            let rule = bypassRules ? nil : rules.first {
                $0.matches(url.absoluteString, sourceBundleID: sourceBundleID, windowTitle: windowTitle)
            }

            if let rule {
                route.ruleOpens.append(RuleOpen(url: url, rule: rule))
            } else {
                route.pickerURLs.append(url)
            }
        }

        return route
    }

    private static func unwrap(_ url: URL) -> URL? {
        guard url.scheme == "linkyard" && url.host == "open" else {
            return url
        }

        guard let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let data = Data(base64Encoded: encoded),
              let string = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return URL(string: string)
    }
}

struct PickerLinks {
    private(set) var urls: [URL] = []
    private(set) var isPreview = false
    private(set) var openID = 0

    @discardableResult
    mutating func receive(_ newURLs: [URL], isPreview: Bool, pickerIsOpen: Bool) -> Bool {
        if pickerIsOpen && !isPreview && !self.isPreview {
            let added = newURLs.filter { !urls.contains($0) }
            urls += added
            return true
        }

        urls = newURLs
        self.isPreview = isPreview
        openID += 1
        return false
    }
}
