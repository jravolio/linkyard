import AppKit

final class RecentLinks {
    static let limit = 5

    private(set) var urls: [URL] = []

    func record(_ newURLs: [URL]) {
        for url in newURLs {
            urls.removeAll { $0 == url }
            urls.insert(url, at: 0)
            if urls.count > Self.limit {
                urls.removeLast()
            }
        }
    }
}

final class RecentLinksMenu: NSObject, NSMenuDelegate {
    private static let maxTitleLength = 60

    private let links: RecentLinks
    private let open: (URL) -> Void

    init(links: RecentLinks, open: @escaping (URL) -> Void) {
        self.links = links
        self.open = open
    }

    func makeItem() -> NSMenuItem {
        let menu = NSMenu(title: "Recent Links")
        menu.autoenablesItems = false
        menu.delegate = self
        let item = NSMenuItem(title: "Recent Links", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        guard !links.urls.isEmpty else {
            let empty = NSMenuItem(title: "No Recent Links", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }

        for url in links.urls {
            let item = NSMenuItem(title: Self.title(for: url), action: #selector(openLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.absoluteString
            menu.addItem(item)
        }
    }

    @objc private func openLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL {
            open(url)
        }
    }

    static func title(for url: URL) -> String {
        let path = String(url.path(percentEncoded: false).unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let hostAndPath = (url.host(percentEncoded: false) ?? "") + (path == "/" ? "" : path)
        let title = hostAndPath.isEmpty ? url.absoluteString : hostAndPath
        guard title.count > maxTitleLength else {
            return title
        }

        let head = (maxTitleLength - 1) / 2
        return title.prefix(head) + "…" + title.suffix(maxTitleLength - 1 - head)
    }
}
