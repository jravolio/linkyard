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

/// Apps launched to open links behind the picker. An app that has to launch comes forward on its own, even when it was
/// asked not to (Safari does), so the picker stays open through that and takes focus back. Times are system uptime,
/// the clock `DispatchQueue.asyncAfter` uses.
struct PickerLaunchHold {
    /// How long a launching app has to come forward.
    static let launchTimeout: TimeInterval = 10
    /// After coming forward, an app can do it again as its first window opens.
    static let grace: TimeInterval = 1

    private var deadlines: [String: TimeInterval] = [:]

    mutating func start(_ bundleIDs: Set<String>, at now: TimeInterval) {
        for bundleID in bundleIDs {
            deadlines[bundleID] = now + Self.launchTimeout
        }
    }

    func isHolding(at now: TimeInterval) -> Bool {
        deadlines.values.contains { now < $0 }
    }

    /// Whether the picker takes focus back from an app that just came forward: only from one it's waiting on.
    mutating func takesFocusBack(from bundleID: String?, at now: TimeInterval) -> Bool {
        guard let bundleID, let deadline = deadlines[bundleID], now < deadline else {
            return false
        }

        deadlines[bundleID] = min(deadline, now + Self.grace)
        return true
    }

    /// Ends the hold once every launch is over, telling whether it just did.
    mutating func end(at now: TimeInterval) -> Bool {
        guard !deadlines.isEmpty, !isHolding(at: now) else {
            return false
        }

        deadlines = [:]
        return true
    }
}
