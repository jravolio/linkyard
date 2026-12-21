import Foundation

struct Rewrite: Codable, Hashable {
    var pattern: String
    var replacement: String
}

extension Rewrite {
    var regex: NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    func replacingMatches(in link: String) -> String? {
        guard let regex else {
            return nil
        }

        let result = regex.stringByReplacingMatches(in: link, range: NSRange(link.startIndex..., in: link), withTemplate: replacement)
        return result == link ? nil : result
    }
}

extension URL {
    init?(rewrittenLink: String) {
        guard let url = URL(string: rewrittenLink), url.scheme != nil, !url.isWebLink || url.host?.isEmpty == false else {
            return nil
        }
        self = url
    }
}

extension Array where Element == Rewrite {
    func apply(to url: URL) -> URL {
        reduce(url) { url, rewrite in
            rewrite.replacingMatches(in: url.absoluteString).flatMap(URL.init(rewrittenLink:)) ?? url
        }
    }

    func route(_ urls: [URL]) -> (apps: [URL], links: [URL]) {
        var apps: [URL] = []
        var links: [URL] = []
        for url in urls {
            let rewritten = apply(to: url)
            if rewritten != url && !rewritten.isWebLink {
                apps.append(rewritten)
            } else {
                links.append(rewritten)
            }
        }
        return (apps, links)
    }
}
