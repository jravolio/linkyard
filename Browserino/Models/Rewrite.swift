import Foundation

struct Rewrite: Codable, Hashable {
    var pattern: String
    var replacement: String
}

extension Rewrite {
    func replacingMatches(in link: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }

        let result = regex.stringByReplacingMatches(in: link, range: NSRange(link.startIndex..., in: link), withTemplate: replacement)
        return result == link ? nil : result
    }

    func rewritten(_ link: String) -> URL? {
        replacingMatches(in: link).flatMap(URL.init(rewrittenLink:))
    }
}

extension URL {
    init?(rewrittenLink: String) {
        guard let url = URL(string: rewrittenLink), url.scheme != nil, !url.isWebLink || url.host?.isEmpty == false else {
            return nil
        }
        self = url
    }

    var isWebLink: Bool {
        ["http", "https"].contains(scheme?.lowercased())
    }
}

extension Array where Element == Rewrite {
    func apply(to url: URL) -> URL {
        reduce(url) { url, rewrite in
            rewrite.rewritten(url.absoluteString) ?? url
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
