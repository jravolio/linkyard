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

        let text = link as NSString
        var result = ""
        var end: Int?
        for match in regex.matches(in: link, range: NSRange(location: 0, length: text.length))
        where !(match.range.length == 0 && match.range.location == end) {
            let start = end ?? 0
            result += text.substring(with: NSRange(location: start, length: match.range.location - start))
            result += regex.replacementString(for: match, in: link, offset: 0, template: replacement)
            end = NSMaxRange(match.range)
        }
        result += text.substring(from: end ?? 0)
        return result == link ? nil : result
    }

    func rewritten(_ link: String) -> URL? {
        guard let url = replacingMatches(in: link).flatMap(URL.init(rewrittenLink:)),
              url.isWebLink || url.scheme.map({ replacement.lowercased().hasPrefix($0.lowercased() + ":") }) == true
        else {
            return nil
        }
        return url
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
            rewrite.rewritten(url.absoluteString) ?? url
        }
    }

    func destination(of url: URL, hasApp: (URL) -> Bool) -> RewriteDestination {
        let rewritten = apply(to: url)
        guard rewritten != url && !rewritten.isWebLink else {
            return .link(rewritten)
        }
        return hasApp(rewritten) ? .app(rewritten) : .link(url)
    }
}

enum RewriteDestination: Equatable {
    case app(URL)
    case link(URL)
}
