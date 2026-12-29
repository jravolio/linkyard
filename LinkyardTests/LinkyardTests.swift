import SQLite3
import Metal
import SwiftUI
import XCTest
@testable import Linkyard

final class BrowserProfileStorageTests: XCTestCase {
    func testExistingKeysAndAdditionalBrowsersKeepIndependentSelections() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = ["chrome", "arc", "dia", "zen", "helium", "ardia"]
        let sources = ChromiumProfileUtil.profileSources
        for (key, source) in zip(legacy, sources) {
            let item = ChromeProfile(directoryName: "Default", displayName: source.displayName)
            defaults.set([item].rawValue, forKey: key + "Profiles")
            defaults.set(false, forKey: key + "ProfilesEnabled")
        }
        let stored = BrowserProfiles(store: defaults)
        for (key, source) in zip(legacy, sources) {
            let settings = try XCTUnwrap(stored.settings(for: source.bundleID))
            XCTAssertEqual(settings.profiles.first?.displayName, source.displayName)
            XCTAssertFalse(settings.enabled)
            stored.bindings(for: source.bundleID).enabled.wrappedValue = true
            XCTAssertTrue(defaults.bool(forKey: key + "ProfilesEnabled"))
        }
        for id in ["org.mozilla.firefox", "com.example.browser"] {
            stored.bindings(for: id).profiles.wrappedValue = [ChromeProfile(directoryName: "Default", displayName: id)]
        }
        let reloaded = BrowserProfiles(store: defaults)
        XCTAssertEqual(reloaded.byBundleID["org.mozilla.firefox"]?.first?.displayName, "org.mozilla.firefox")
        XCTAssertEqual(reloaded.settings(for: "com.example.browser")?.profiles.first?.displayName, "com.example.browser")
        XCTAssertNil(reloaded.settings(for: "com.apple.Safari"))
        XCTAssertNil(reloaded.settings(for: "com.example.unlisted"))
    }
}

final class ProfileMergeTests: XCTestCase {
    private let chrome = ChromiumProfileUtil.chromeSource
    private let arc = ChromiumProfileUtil.arcSource

    func testKeepsTheUsersNameVisibilityAndLogoForAProfileThatIsStillThere() {
        let stored = ChromeProfile(directoryName: "Profile 1", displayName: "Work", isHidden: true, iconPath: "/logos/work.png")
        let detected = ChromeProfile(directoryName: "Profile 1", displayName: "Person 2")

        let merged = ChromiumProfileUtil.mergeProfiles(existing: [stored], detected: [detected], source: chrome)

        XCTAssertEqual(merged, [ChromeProfile(directoryName: "Profile 1", displayName: "Work", isHidden: true, iconPath: "/logos/work.png")])
    }

    func testDropsProfilesThatAreGoneAndAddsNewOnes() {
        let stored = [ChromeProfile(directoryName: "Profile 9", displayName: "Old")]
        let detected = [ChromeProfile(directoryName: "Default", displayName: "Personal")]

        XCTAssertEqual(ChromiumProfileUtil.mergeProfiles(existing: stored, detected: detected, source: chrome), detected)
    }

    func testAnArcSpaceStoredUnderItsFolderTakesTheDetectedNameButKeepsItsSettings() {
        let stored = ChromeProfile(directoryName: "Profile 1", displayName: "Old name", isHidden: true, iconPath: "/logos/work.png")
        let detected = ChromeProfile(directoryName: "Profile 1", displayName: "Work", arcSpaceID: "SPACE-WORK")

        let merged = ChromiumProfileUtil.mergeProfiles(existing: [stored], detected: [detected], source: arc)

        XCTAssertEqual(merged, [ChromeProfile(directoryName: "Profile 1", displayName: "Work", isHidden: true, arcSpaceID: "SPACE-WORK", iconPath: "/logos/work.png")])
    }

    func testShortcutsSavedUnderAnArcFolderMoveToTheSpaceID() {
        let profiles = [ChromeProfile(directoryName: "Profile 1", displayName: "Work", arcSpaceID: "SPACE-WORK")]
        let bundle = ChromiumProfileUtil.arcBundleID

        let migrated = ChromiumProfileUtil.migrateShortcuts(["\(bundle)::Profile 1": "w"], for: arc, profiles: profiles)

        XCTAssertEqual(migrated, ["\(bundle)::SPACE-WORK": "w"])
    }

    func testAShortcutAlreadyOnTheSpaceIDIsNotOverwritten() {
        let profiles = [ChromeProfile(directoryName: "Profile 1", displayName: "Work", arcSpaceID: "SPACE-WORK")]
        let bundle = ChromiumProfileUtil.arcBundleID
        let shortcuts = ["\(bundle)::Profile 1": "w", "\(bundle)::SPACE-WORK": "k"]

        XCTAssertEqual(ChromiumProfileUtil.migrateShortcuts(shortcuts, for: arc, profiles: profiles), shortcuts)
    }
}

final class ArcSidebarTests: XCTestCase {
    func testReadsSpacesWithTheirProfileFolderInSidebarOrder() throws {
        let sidebar = """
        {"sidebar":{"containers":[{"global":{}},{"spaces":[
         {"id":"WORK","title":"Work","profile":{"custom":{"_0":{"directoryBasename":"Profile 1"}}},"containerIDs":[]},
         {"id":"HOME","title":"Personal","profile":{"default":true},"containerIDs":[]},
         "WORK"
        ],"orderedSpaceIDs":["HOME","WORK"]}]}}
        """
        let json = try JSONSerialization.jsonObject(with: Data(sidebar.utf8))

        XCTAssertEqual(ChromiumProfileUtil.arcSpaces(fromSidebar: json), [
            ChromeProfile(directoryName: "Default", displayName: "Personal", arcSpaceID: "HOME"),
            ChromeProfile(directoryName: "Profile 1", displayName: "Work", arcSpaceID: "WORK"),
        ])
    }
}

final class BrowserLinkTests: XCTestCase {
    func testZenContainerLinksDecodeBackToTheContainerAndURL() throws {
        let link = try XCTUnwrap(URL(string: "https://example.com/a+b?q=1&r=two%20words#top"))

        let url = try XCTUnwrap(BrowserUtil.zenContainerURL(for: link, container: "Side Project"))
        XCTAssertTrue(url.absoluteString.hasPrefix("ext+container:"))

        let query = String(url.absoluteString.dropFirst("ext+container:".count))
        let items = try XCTUnwrap(URLComponents(string: "?\(query)")?.queryItems)
        XCTAssertEqual(items.first { $0.name == "name" }?.value, "Side Project")
        XCTAssertEqual(items.first { $0.name == "url" }?.value, link.absoluteString)
    }

    func testSafariListsOnlyProfilesAndSearchPreservesSpaceOrder() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func detected(_ id: String) throws -> [ChromeProfile] {
            let source = try XCTUnwrap(ChromiumProfileUtil.source(for: id))
            let fixture = ChromiumProfileSource(bundleID: id, displayName: source.displayName,
                                                localStatePath: file.path, profileLabel: source.profileLabel, kind: source.kind)
            return ChromiumProfileUtil.detectProfiles(for: fixture)
        }

        try Data(#"[{"id":"a","name":"Work"},{"id":"b","name":"Personal"}]"#.utf8).write(to: file)
        XCTAssertEqual(try detected("com.officecommun.search").map(\.displayName), ["Work", "Personal"])
        try FileManager.default.removeItem(at: file)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE bookmarks(type INTEGER, subtype INTEGER, title TEXT, external_uuid TEXT);
        INSERT INTO bookmarks VALUES (1,2,'','DefaultProfile'), (1,2,'Work','work'), (1,0,'Other','other');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try detected("com.apple.Safari").map(\.displayName), ["Default", "Work"])
    }

    func testNativeProfileRoutingStaysWithSafariAndSearch() {
        for id in ["com.apple.Safari", "com.officecommun.search"] {
            XCTAssertEqual(ChromiumProfileUtil.source(for: id)?.kind, .native)
            XCTAssertFalse(ChromiumProfileUtil.profileSources.contains { $0.bundleID == id })
        }
        let ids = ChromiumProfileUtil.sources.map(\.bundleID)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testChromiumBrowsersReadTheirOwnLocalState() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"profile":{"info_cache":{"Profile 1":{"name":"Work"},"Default":{"name":"Personal"}}}}"#.utf8).write(to: file)
        for (id, folder) in [
            ("com.brave.Browser", "BraveSoftware/Brave-Browser"),
            ("com.vivaldi.Vivaldi", "Vivaldi"),
            ("com.microsoft.edgemac", "Microsoft Edge"),
            ("org.chromium.Chromium", "Chromium"),
            ("ai.perplexity.comet", "Comet"),
        ] {
            let source = try XCTUnwrap(ChromiumProfileUtil.source(for: id))
            XCTAssertEqual(source.kind, .chromium)
            XCTAssertEqual(ChromiumProfileUtil.profileArguments(for: "Profile 1", source: source), ["--profile-directory=Profile 1"])
            XCTAssertEqual(source.localStatePath, "~/Library/Application Support/\(folder)/Local State")
            let fixture = ChromiumProfileSource(bundleID: id, displayName: source.displayName,
                                                localStatePath: file.path, profileLabel: source.profileLabel, kind: source.kind)
            XCTAssertEqual(ChromiumProfileUtil.detectProfiles(for: fixture).map(\.displayName), ["Personal", "Work"])
        }
    }

    func testFirefoxCombinesLegacyAndSelectableProfilesWithoutDuplicatePaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["Profiles/a", "Profiles/b", "Profiles/c", "Profile Groups"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let source = try XCTUnwrap(ChromiumProfileUtil.source(for: "org.mozilla.firefox"))
        let fixture = ChromiumProfileSource(bundleID: source.bundleID, displayName: source.displayName,
                                            localStatePath: root.path, profileLabel: source.profileLabel, kind: source.kind)
        XCTAssertTrue(ChromiumProfileUtil.detectProfiles(for: fixture).isEmpty)
        let ini = """
        [Install123]
        Default=Profiles/a
        [Profile0]
        Name=default-release
        IsRelative=1
        Path=Profiles/a
        StoreID=group
        [Profile1]
        Name=Side Project
        IsRelative=1
        Path=Profiles/c
        [Profile2]
        Name=Removed
        Path=Profiles/removed
        """
        try ini.write(to: root.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("Profile Groups/group.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = "CREATE TABLE Profiles(path TEXT, name TEXT); INSERT INTO Profiles VALUES ('Profiles/a','Personal'),('Profiles/b','Work');"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let profiles = ChromiumProfileUtil.detectProfiles(for: fixture)
        XCTAssertNil(ChromiumProfileUtil.profileArguments(for: root.path, source: fixture))
        XCTAssertEqual(ChromiumProfileUtil.profileArguments(for: "Profiles/b", source: fixture), ["--profile", root.appendingPathComponent("Profiles/b").path])
        XCTAssertEqual(profiles.map(\.directoryName), ["Profiles/a", "Profiles/b", "Profiles/c"])
        XCTAssertEqual(profiles.map(\.displayName), ["Personal", "Work", "Side Project"])
    }

    func testArdiaProfilesUseSessionOrderAndStableIDs() throws {
        let source = try XCTUnwrap(ChromiumProfileUtil.source(for: "com.ardia.browser"))
        XCTAssertEqual(source.localStatePath, "~/Library/Application Support/com.ardia.browser/session.json")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"profiles":{"default":{"name":"Personal"},"p-work":{"name":"Work"}},"profileOrder":["p-work","gone","p-work","default"]}"#.utf8).write(to: file)
        let fixture = ChromiumProfileSource(bundleID: source.bundleID, displayName: source.displayName,
                                            localStatePath: file.path, profileLabel: source.profileLabel, kind: source.kind)
        XCTAssertEqual(ChromiumProfileUtil.detectProfiles(for: fixture), [
            ChromeProfile(directoryName: "p-work", displayName: "Work"),
            ChromeProfile(directoryName: "default", displayName: "Personal"),
        ])
    }

    func testHeliumIsAPlainChromiumSource() {
        XCTAssertEqual(ChromiumProfileUtil.source(for: ChromiumProfileUtil.heliumBundleID)?.kind, .chromium)
    }

    func testALinkWithoutASchemeNeverReachesTheBrowsersCommandLine() {
        let urls = [URL(string: "--renderer-cmd-prefix=/tmp/x")!, URL(string: "https://example.com")!]
        XCTAssertEqual(BrowserUtil.launchArguments(["--profile-directory=Default"], urls: urls), ["--profile-directory=Default", "https://example.com"])
    }

    func testAppleScriptStringsEscapeQuotesAndBackslashes() {
        XCTAssertEqual(BrowserUtil.escapeAppleScriptString(#"say "hi" \ bye"#), #"say \"hi\" \\ bye"#)
    }

    func testArcComesForwardOnlyWhenAsked() {
        let links = [URL(string: "https://example.com")!]
        for isIncognito in [false, true] {
            XCTAssertTrue(BrowserUtil.arcScript(links, isIncognito: isIncognito, spaceID: "DEMO-WORK", activates: true).contains("activate"))
            XCTAssertFalse(BrowserUtil.arcScript(links, isIncognito: isIncognito, spaceID: "DEMO-WORK", activates: false).contains("activate"))
        }
    }
}

final class BrowserScanTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func makeApp(_ path: String, bundleID: String, schemes: [String] = ["http", "https"], rank: String? = nil) throws -> URL {
        let app = folder.appendingPathComponent(path, isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)

        var urlType: [String: Any] = ["CFBundleURLSchemes": schemes]
        urlType["LSHandlerRank"] = rank
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundlePackageType": "APPL",
            "CFBundleURLTypes": [urlType],
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    func testUnlistedBrowsersNeedBothAFrameworkAndReadableChromiumProfiles() throws {
        let app = try makeApp("Northwind.app", bundleID: "com.example.northwind")
        let root = folder.appendingPathComponent("Northwind")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("Local State")
        try Data(#"{"profile":{"info_cache":{"Default":{"name":"Personal"}}}}"#.utf8).write(to: file)
        XCTAssertNil(ChromiumProfileUtil.additionalSource(for: app, support: folder))
        let framework = app.appendingPathComponent("Contents/Frameworks/Northwind Framework.framework")
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        let source = try XCTUnwrap(ChromiumProfileUtil.additionalSource(for: app, support: folder))
        XCTAssertEqual(source.kind, .chromium)
        XCTAssertEqual(source.bundleID, "com.example.northwind")
        try Data("{}".utf8).write(to: file)
        XCTAssertNil(ChromiumProfileUtil.additionalSource(for: app, support: folder))
    }

    func testFindsBrowsersAtTheTopOfAFolderAndOneSubfolderDownButNotDeeper() throws {
        try makeApp("Acme.app", bundleID: "com.example.acme")
        try makeApp("Web Browsers/Northwind.app", bundleID: "com.example.northwind")
        try makeApp("Web Browsers/Old/Side Project.app", bundleID: "com.example.side-project")

        let found = BrowserUtil.browsers(in: folder)

        XCTAssertEqual(Set(found.map { $0.pathComponents.suffix(2).joined(separator: "/") }), [
            "\(folder.lastPathComponent)/Acme.app",
            "Web Browsers/Northwind.app",
        ])
        XCTAssertTrue(found.allSatisfy(\.hasDirectoryPath))
    }

    func testARescanAddsBrowsersMacOSNeverRegisteredInAFolderOnceEach() throws {
        try makeApp("Acme.app", bundleID: "com.example.acme")
        try makeApp("Old Browsers/Acme.app", bundleID: "com.example.acme")
        try makeApp("Web Browsers/Northwind.app", bundleID: "com.example.northwind")

        let found = BrowserUtil.loadBrowsers(in: [folder.path])
        let foundIDs = found.compactMap { Bundle(url: $0)?.bundleIdentifier }

        XCTAssertEqual(foundIDs.sorted(), ["com.apple.Safari", "com.example.acme", "com.example.northwind"])
        let acme = try XCTUnwrap(found.first { Bundle(url: $0)?.bundleIdentifier == "com.example.acme" })
        XCTAssertEqual(acme.deletingLastPathComponent().lastPathComponent, folder.lastPathComponent)
    }

    func testAnAppInAHiddenFolderLikeTheTrashIsNotABrowser() throws {
        try makeApp(".Trash/Acme.app", bundleID: "com.example.acme")

        XCTAssertEqual(BrowserUtil.browsers(in: folder), [])
    }

    func testAnAppThatOpensNoWebLinksOrRanksItselfNoneForThemIsNotABrowser() throws {
        try makeApp("Notes.app", bundleID: "com.example.notes", schemes: ["acme-notes"])
        try makeApp("Player.app", bundleID: "com.example.player", rank: "None")

        XCTAssertEqual(BrowserUtil.browsers(in: folder), [])
    }

    func testTwoCopiesOfOneBrowserGiveOneEntryAtTheShortestPath() throws {
        let copy = try makeApp("Old Browsers/Northwind.app", bundleID: "com.example.northwind")
        let original = try makeApp("Northwind.app", bundleID: "com.example.northwind")

        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([copy, original], preferredPath: { _ in nil }), [original])
    }

    func testTheCopyLaunchServicesOpensWinsOverAShorterOne() throws {
        let short = try makeApp("Acme.app", bundleID: "com.example.acme")
        let preferred = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")

        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([short, preferred], preferredPath: { _ in preferred }), [preferred])
    }

    func testARescanKeepsTheStoredCopyOverTheOneLaunchServicesOpensAndTheShortestPath() throws {
        let short = try makeApp("Acme.app", bundleID: "com.example.acme")
        let stored = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")
        let gone = folder.appendingPathComponent("Old/Acme.app", isDirectory: true)

        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([short, stored], keeping: [stored], preferredPath: { _ in short }), [stored])
        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([short, stored], keeping: [gone], preferredPath: { _ in nil }), [short])
    }

    func testARescanOfAFolderKeepsTheStoredCopyItFindsThere() throws {
        try makeApp("Acme.app", bundleID: "com.example.acme")
        try makeApp("Old Browsers/Acme.app", bundleID: "com.example.acme")
        let stored = try XCTUnwrap(BrowserUtil.browsers(in: folder).first { $0.path.contains("Old Browsers") })

        XCTAssertTrue(BrowserUtil.loadBrowsers(in: [folder.path], keeping: [stored]).contains(stored))
    }

    func testAnAppInsideAnotherAppIsDropped() throws {
        let host = try makeApp("Northwind.app", bundleID: "com.example.northwind")
        let engine = try makeApp("Northwind.app/Contents/Support/Engine.app", bundleID: "com.example.northwind.engine")

        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([host, engine], preferredPath: { _ in nil }), [host])
    }

    func testLinkyardAndItsTestCopiesAreLeftOut() throws {
        let linkyard = try makeApp("Linkyard.app", bundleID: "io.github.jravolio.Linkyard")
        let testCopy = try makeApp("Copy/Linkyard.app", bundleID: "io.github.jravolio.Linkyard.lane-test")
        let acme = try makeApp("Acme.app", bundleID: "com.example.acme")

        XCTAssertEqual(BrowserUtil.preferredCopyOfEachBrowser([linkyard, testCopy, acme], preferredPath: { _ in nil }), [acme])
    }

    func testStoredDuplicatesShowOnlyTheFirstCopyAndNoAppInsideAnother() throws {
        let acme = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")
        let acmeCopy = try makeApp("Acme.app", bundleID: "com.example.acme")
        let northwind = try makeApp("Northwind.app", bundleID: "com.example.northwind")
        let engine = try makeApp("Northwind.app/Contents/Support/Engine.app", bundleID: "com.example.northwind.engine")
        let uninstalled = folder.appendingPathComponent("Gone.app", isDirectory: true)

        XCTAssertEqual(BrowserUtil.firstCopyOfEachBrowser([acme, uninstalled, northwind, acmeCopy, engine]), [acme, northwind])
    }

    func testAStoredDuplicateIsHiddenOnlyWhenEveryCopyIs() throws {
        let acme = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")
        let acmeCopy = try makeApp("Acme.app", bundleID: "com.example.acme")
        let northwind = try makeApp("Northwind.app", bundleID: "com.example.northwind")

        XCTAssertEqual(BrowserUtil.firstCopyOfEachBrowser([acme, northwind, acmeCopy], hidden: [acme]), [northwind, acmeCopy])
        XCTAssertEqual(BrowserUtil.firstCopyOfEachBrowser([acme, northwind, acmeCopy], hidden: [acme, acmeCopy]), [acme, northwind])
    }

    func testSettingsSearchFindsAStoredDuplicateOnce() throws {
        let acme = try makeApp("Acme.app", bundleID: "com.example.acme")
        let acmeCopy = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")

        let browserIDs = SettingsSearch.index(browsers: [acme, acmeCopy], profiles: [], rules: [], rewrites: [], apps: [])
            .filter { $0.pane == .browsers && $0.detail == "Browser" }
            .map(\.id)

        XCTAssertEqual(browserIDs, [SettingsItemID.browser(acme)])
    }

    func testSettingsSearchFindsTheStoredCopyThatIsShown() throws {
        let acme = try makeApp("Acme.app", bundleID: "com.example.acme")
        let acmeCopy = try makeApp("Browsers/Acme.app", bundleID: "com.example.acme")

        let browserIDs = SettingsSearch.index(browsers: [acme, acmeCopy], hiddenBrowsers: [acme], profiles: [], rules: [], rewrites: [], apps: [])
            .filter { $0.pane == .browsers && $0.detail == "Browser" }
            .map(\.id)

        XCTAssertEqual(browserIDs, [SettingsItemID.browser(acmeCopy)])
    }
}

final class LinkyardSchemeTests: XCTestCase {
    private func wrapped(_ target: String) -> URL {
        URL(string: "linkyard://open?url=\(Data(target.utf8).base64EncodedString())")!
    }

    private func unwrapped(_ urls: [URL]) -> [URL] {
        LinkRouting.route(urls, rules: [], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false).pickerURLs
    }

    func testUnwrapsAWebLink() {
        for link in ["https://example.com/a?b=c", "HTTP://example.com"] {
            XCTAssertEqual(unwrapped([wrapped(link)]), [URL(string: link)!])
        }
    }

    func testDropsATargetThatIsNotAWebLink() {
        let links = ["--renderer-cmd-prefix=/tmp/x", "file:///etc/hosts", "javascript:alert(1)"].map(wrapped) +
            [URL(string: "linkyard://open?url=not-base64!")!, URL(string: "linkyard://open")!]
        for link in links {
            XCTAssertEqual(unwrapped([link]), [], link.absoluteString)
        }
    }

    func testUnwrapsEveryLinkyardLinkInABatchWhateverItsCase() {
        let upper = URL(string: wrapped("https://b.com").absoluteString.replacingOccurrences(of: "linkyard://open", with: "LINKYARD://OPEN"))!
        let batch = [wrapped("https://a.com"), upper, wrapped("--renderer-cmd-prefix=/tmp/x"), URL(string: "https://c.com")!]
        XCTAssertEqual(unwrapped(batch), ["https://a.com", "https://b.com", "https://c.com"].map { URL(string: $0)! })
    }

    func testLeavesOtherLinksAlone() {
        let links = [URL(string: "https://example.com")!, URL(string: "https://example.org")!]
        XCTAssertEqual(unwrapped(links), links)
        XCTAssertEqual(unwrapped([links[0]]), [links[0]])
    }
}

final class PickerLayoutTests: XCTestCase {
    private func item(_ id: String, app: String, group: String?, icon: String? = nil) -> PickerBrowserItem {
        PickerBrowserItem(id: id, appURL: URL(fileURLWithPath: "/Nonexistent/\(app).app"), displayName: id, profileDirectory: nil, shortcutKey: nil, iconPath: icon, group: group)
    }

    func testGroupsFollowTheConfiguredOrderThenFirstAppearanceWithUngroupedLast() {
        let items = [
            item("plain", app: "Safari", group: nil),
            item("dia-work", app: "Dia", group: "Work"),
            item("dia-home", app: "Dia", group: "Personal"),
            item("zen-side", app: "Zen", group: "Side Project"),
            item("zen-work", app: "Zen", group: "work"),
        ]

        let ordered = PickerLayout.grouped(items, order: ["Personal"]).map(\.id)

        XCTAssertEqual(ordered, ["dia-home", "dia-work", "zen-work", "zen-side", "plain"])
    }

    func testOneRowPerIdentityWithEachBrowserInItsColumn() {
        let items = [
            item("dia-work", app: "Dia", group: "Work"),
            item("zen-work", app: "Zen", group: "Work ", icon: "/logos/work.png"),
            item("zen-work-2", app: "Zen", group: "Work"),
        ]

        let rows = PickerLayout.identityRows(from: items, order: [])

        XCTAssertEqual(rows.count, 2, "a second Zen profile in the same group gets its own row")
        XCTAssertEqual(Set(rows[0].cells.values.map(\.id)), ["dia-work", "zen-work"])
        XCTAssertEqual(rows[0].iconPath, "/logos/work.png")
        XCTAssertEqual(rows[1].cells.values.map(\.id), ["zen-work-2"])
    }

    func testAnIdentityKeepsItsLogoAfterSwitchingBrowsers() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(NSImage(systemSymbolName: "house", accessibilityDescription: nil)?.tiffRepresentation).write(to: file)
        let old = ChromeProfile(directoryName: "Default", displayName: "Side Project", iconPath: file.path)
        let saved = [ChromiumProfileUtil.heliumBundleID: [old]]
        let current = item("ardia-work", app: "Ardia", group: "sideproject")
        let rows = PickerLayout.identityRows(from: [current], order: [], savedProfiles: saved)
        XCTAssertEqual(rows.map(\.iconPath), [file.path])
        XCTAssertEqual(rows.first?.cells.values.map(\.id), ["ardia-work"])

        let groups = [ChromiumProfileUtil.profileID(ChromiumProfileUtil.heliumBundleID, old.selectionID): "Work"]
        let work = item("ardia-other", app: "Ardia", group: "Work")
        let grouped = PickerLayout.identityRows(from: [current, work], order: [], savedProfiles: saved, groups: groups)
        XCTAssertEqual(grouped.map(\.iconPath), [nil, file.path])

        let visible = item("chrome-work", app: "Chrome", group: "Side Project", icon: "/logos/own.png")
        let both = PickerLayout.identityRows(from: [current, visible], order: [], savedProfiles: saved)
        XCTAssertEqual(both.first?.iconPath, visible.iconPath)
    }

    func testNoProfilesMeansNoRowsAndNoSelection() {
        let empty = PickerRow(id: "app::0", title: "Zoom", iconPath: nil, iconAppURL: URL(fileURLWithPath: "/Nonexistent/zoom.us.app"))

        XCTAssertTrue(PickerLayout.identityRows(from: [], order: ["Personal"]).isEmpty)
        XCTAssertNil(PickerLayout.resolvedColumn(in: empty, columns: [], preferring: "anything"))
    }

    func testShortcutsCoverAppRowsAndBrowserCells() {
        let dia = PickerBrowserItem(id: "dia-work", appURL: URL(fileURLWithPath: "/Nonexistent/Dia.app"), displayName: nil, profileDirectory: "Work", shortcutKey: "W")
        let zen = PickerBrowserItem(id: "zen-work", appURL: URL(fileURLWithPath: "/Nonexistent/Zen.app"), displayName: nil, profileDirectory: "Work", shortcutKey: nil)
        let columns = [dia, zen].map(PickerLayout.bundleID)
        let rows = [
            PickerRow(id: "app::0", title: "Zoom", iconPath: nil, iconAppURL: URL(fileURLWithPath: "/Nonexistent/zoom.us.app"), shortcutKey: "Z"),
            PickerRow(id: "work", title: "Work", iconPath: nil, iconAppURL: dia.appURL, cells: [columns[0]: dia, columns[1]: zen]),
        ]

        XCTAssertEqual(PickerLayout.shortcuts(for: rows, columns: columns), [
            PickerLayout.Shortcut(key: "z", row: 0, column: nil),
            PickerLayout.Shortcut(key: "w", row: 1, column: columns[0]),
        ])
    }

    func testTheSelectedColumnFallsBackToTheNearestBrowserTheRowHas() {
        let dia = item("dia", app: "Dia", group: "Work")
        let chrome = item("chrome", app: "Chrome", group: "Work")
        let columns = [dia, item("zen", app: "Zen", group: nil), item("arc", app: "Arc", group: nil), chrome].map(PickerLayout.bundleID)
        let row = PickerRow(id: "work", title: "Work", iconPath: nil, iconAppURL: dia.appURL, cells: [
            columns[0]: dia,
            columns[3]: chrome,
        ])

        XCTAssertEqual(PickerLayout.resolvedColumn(in: row, columns: columns, preferring: nil), columns[0])
        XCTAssertEqual(PickerLayout.resolvedColumn(in: row, columns: columns, preferring: columns[3]), columns[3])
        XCTAssertEqual(PickerLayout.resolvedColumn(in: row, columns: columns, preferring: columns[1]), columns[0])
        XCTAssertEqual(PickerLayout.resolvedColumn(in: row, columns: columns, preferring: columns[2]), columns[3])
    }

    func testAnAppIsOfferedOnceAndOnlyWhenEveryLinkIsForIt() {
        let zoom = App(host: "zoom.us", schemeOverride: "", app: URL(fileURLWithPath: "/Nonexistent/zoom.us.app"))
        let anyLink = App(host: "", schemeOverride: "", app: URL(fileURLWithPath: "/Nonexistent/Reader.app"))
        let meeting = URL(string: "https://acme.zoom.us/j/1")!
        let other = URL(string: "https://zoom.us/j/2")!
        let page = URL(string: "https://example.com/")!

        XCTAssertEqual(PickerLayout.apps(for: [meeting, other], apps: [zoom, anyLink], browsers: []).map(\.element), [zoom, anyLink])
        XCTAssertEqual(PickerLayout.apps(for: [meeting, page], apps: [zoom, anyLink], browsers: []).map(\.element), [anyLink])
        XCTAssertEqual(PickerLayout.apps(for: [], apps: [zoom, anyLink], browsers: []).map(\.element), [])
        XCTAssertEqual(PickerLayout.apps(for: [meeting], apps: [zoom, anyLink], browsers: [anyLink.app]).map(\.element), [zoom], "a browser is never an app row")
        XCTAssertEqual(PickerLayout.apps(for: [meeting, page], apps: [zoom, anyLink], browsers: []).map(\.offset), [1], "an app keeps its place in Settings as its row's identity")
    }
}

final class RuleMatchingTests: XCTestCase {
    private let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    private let browser = URL(fileURLWithPath: "/Applications/Safari.app")

    func testMatchesTheURLPatternIgnoringCase() {
        let rule = Rule(regex: "github\\.com/acme/", app: browser)

        XCTAssertTrue(rule.matches("https://GitHub.com/acme/site", sourceBundleID: nil, windowTitle: { nil }))
        XCTAssertFalse(rule.matches("https://github.com/other/site", sourceBundleID: nil, windowTitle: { nil }))
    }

    func testOnlyMatchesLinksFromTheRulesSourceApp() {
        let rule = Rule(regex: ".*", app: browser, sourceApp: textEdit)

        XCTAssertTrue(rule.matches("https://example.com", sourceBundleID: "com.apple.TextEdit", windowTitle: { nil }))
        XCTAssertFalse(rule.matches("https://example.com", sourceBundleID: "com.tinyspeck.slackmacgap", windowTitle: { nil }))
    }

    func testChecksTheWindowTitleOnlyWhenTheRuleHasATitlePattern() {
        var titleReads = 0
        let readTitle = { () -> String? in
            titleReads += 1
            return "Acme - Slack"
        }

        XCTAssertTrue(Rule(regex: ".*", app: browser).matches("https://example.com", sourceBundleID: nil, windowTitle: readTitle))
        XCTAssertEqual(titleReads, 0)

        XCTAssertTrue(Rule(regex: ".*", app: browser, sourceWindowTitleRegex: "acme").matches("https://example.com", sourceBundleID: nil, windowTitle: readTitle))
        XCTAssertFalse(Rule(regex: ".*", app: browser, sourceWindowTitleRegex: "Northwind").matches("https://example.com", sourceBundleID: nil, windowTitle: readTitle))
        XCTAssertEqual(titleReads, 2)
    }

    func testAnInvalidPatternNeverMatches() {
        XCTAssertFalse(Rule(regex: "(", app: browser).matches("https://example.com", sourceBundleID: nil, windowTitle: { nil }))
    }
}

final class UninstalledRuleAppTests: XCTestCase {
    private let browser = URL(fileURLWithPath: "/Applications/Safari.app")
    private let uninstalled = URL(fileURLWithPath: "/Applications/Not Installed.app")
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("linkyard-rules-\(UUID().uuidString)")

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func app(_ name: String, bundleID: String? = "com.example.browser") throws -> URL {
        let app = folder.appendingPathComponent("\(name).app")
        let executable = app.appendingPathComponent("Contents/MacOS/\(name)")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        var info = ["CFBundleExecutable": name]
        info["CFBundleIdentifier"] = bundleID
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        FileManager.default.createFile(atPath: executable.path, contents: Data())
        return app
    }

    private func ruleOpening(_ app: URL) -> Rule {
        Rule(regex: ".*", app: app)
    }

    private func matchesAnyLink(_ rule: Rule) -> Bool {
        rule.matches("https://example.com", sourceBundleID: nil, windowTitle: { nil })
    }

    func testARuleWhoseAppIsGoneHandsTheLinkToTheNextRuleWithoutReadingTheWindowTitle() {
        var titleReads = 0
        let readTitle = { () -> String? in
            titleReads += 1
            return "Acme - Slack"
        }
        let rules = [
            Rule(regex: ".*", app: uninstalled, sourceWindowTitleRegex: "Acme"),
            Rule(regex: ".*", app: browser),
        ]

        XCTAssertFalse(rules[0].matches("https://example.com", sourceBundleID: nil, windowTitle: readTitle))
        XCTAssertEqual(rules.first { $0.matches("https://example.com", sourceBundleID: nil, windowTitle: readTitle) }, rules[1])
        XCTAssertEqual(titleReads, 0)
    }

    func testARuleWhoseAppLeftAnEmptyFolderBehindNeverMatches() throws {
        let leftover = folder.appendingPathComponent("Leftover.app")
        try FileManager.default.createDirectory(at: leftover.appendingPathComponent("Contents"), withIntermediateDirectories: true)

        XCTAssertFalse(matchesAnyLink(ruleOpening(leftover)))
    }

    func testARuleWhoseAppIsDeletedWhileLinkyardRunsNeverMatches() throws {
        let rule = ruleOpening(try app("Browser"))
        XCTAssertTrue(matchesAnyLink(rule))

        try FileManager.default.removeItem(at: rule.app)

        XCTAssertFalse(matchesAnyLink(rule))
    }

    func testARuleWhoseAppContentsAreDeletedWhileLinkyardRunsNeverMatches() throws {
        let rule = ruleOpening(try app("Browser"))
        XCTAssertTrue(matchesAnyLink(rule))

        try FileManager.default.removeItem(at: rule.app.appendingPathComponent("Contents"))

        XCTAssertFalse(matchesAnyLink(rule))
    }

    func testARuleForAnAppWithoutABundleIdentifierStillMatches() throws {
        XCTAssertTrue(matchesAnyLink(ruleOpening(try app("Launcher", bundleID: nil))))
    }

    func testARuleForLinksFromAnAppThatIsGoneNeverMatches() {
        let rule = Rule(regex: ".*", app: browser, sourceApp: uninstalled)

        XCTAssertFalse(rule.matches("https://example.com", sourceBundleID: "com.apple.TextEdit", windowTitle: { nil }))
        XCTAssertFalse(rule.matches("https://example.com", sourceBundleID: nil, windowTitle: { nil }))
    }

    func testTheRulesPaneNamesAnAppThatIsGone() {
        let rule = Rule(regex: ".*", app: uninstalled, profileDirectory: "Profile 1", sourceApp: uninstalled)

        XCTAssertEqual(rule.summary(profiles: [:]), "Opens in Not Installed · Profile 1, from Not Installed")
    }

    func testSavingARuleWhoseBrowserIsGoneKeepsItsProfile() {
        XCTAssertEqual(RuleForm.profileDirectoryToSave("Work", app: uninstalled, appHasProfiles: false), "Work")
    }

    func testSavingARuleWhoseBrowserIsDeletedWhileLinkyardRunsKeepsItsProfile() throws {
        let deleted = try app("Browser")
        XCTAssertNotNil(Bundle(url: deleted))
        try FileManager.default.removeItem(at: deleted)

        XCTAssertEqual(RuleForm.profileDirectoryToSave("Work", app: deleted, appHasProfiles: false), "Work")
    }

    func testSavingARuleForAnInstalledBrowserKeepsTheProfileOnlyWhenItHasProfiles() {
        XCTAssertEqual(RuleForm.profileDirectoryToSave("Work", app: browser, appHasProfiles: true), "Work")
        XCTAssertNil(RuleForm.profileDirectoryToSave("Work", app: browser, appHasProfiles: false))
    }
}

final class LinkRoutingTests: XCTestCase {
    private let browser = URL(fileURLWithPath: "/Applications/Safari.app")
    private let first = URL(string: "https://example.com/a")!
    private let second = URL(string: "https://example.org/b")!
    private var acmeRule: Rule { Rule(regex: "example\\.org/", app: browser, profileDirectory: "Work") }

    private func wrapped(_ url: URL) -> URL {
        URL(string: "linkyard://open?url=\(Data(url.absoluteString.utf8).base64EncodedString())")!
    }

    func testOneLinkARuleMatchesOpensWithThatRule() {
        let route = LinkRouting.route([second], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [LinkRouting.RuleOpen(rule: acmeRule, urls: [second])])
        XCTAssertEqual(route.pickerURLs, [])
    }

    func testOneLinkNoRuleMatchesGoesToThePicker() {
        let route = LinkRouting.route([first], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [])
        XCTAssertEqual(route.pickerURLs, [first])
    }

    func testSeveralLinksWithoutRulesAllGoToThePickerInOrder() {
        let route = LinkRouting.route([first, second], rules: [], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.pickerURLs, [first, second])
    }

    func testEachLinkInOneEventIsCheckedAgainstTheRules() {
        let route = LinkRouting.route([first, second], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [LinkRouting.RuleOpen(rule: acmeRule, urls: [second])])
        XCTAssertEqual(route.pickerURLs, [first])
    }

    func testLinksForTheSameRuleOpenInOneGo() {
        let third = URL(string: "https://example.org/c")!

        let route = LinkRouting.route([second, first, third], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [LinkRouting.RuleOpen(rule: acmeRule, urls: [second, third])], "one browser launch or script for both example.org links")
        XCTAssertEqual(route.pickerURLs, [first])
    }

    func testHoldingCommandSendsEveryLinkToThePicker() {
        let route = LinkRouting.route([first, second], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: true)

        XCTAssertEqual(route.ruleOpens, [])
        XCTAssertEqual(route.pickerURLs, [first, second])
    }

    func testLinkyardOpenLinksAreUnwrappedEvenAmongSeveralLinks() {
        let route = LinkRouting.route([first, wrapped(second)], rules: [acmeRule], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [LinkRouting.RuleOpen(rule: acmeRule, urls: [second])])
        XCTAssertEqual(route.pickerURLs, [first])
    }

    func testALinkyardOpenLinkThatCannotBeReadIsDropped() {
        let broken = URL(string: "linkyard://open?url=%%%")!

        let route = LinkRouting.route([broken, first], rules: [], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.ruleOpens, [])
        XCTAssertEqual(route.pickerURLs, [first])
    }

    func testTheWindowTitleIsReadOnceForTheWholeEvent() {
        var titleReads = 0
        let source = SourceRuleContext(application: SourceApplicationSnapshot(application: .current), readTitle: { _ in
            titleReads += 1
            return "Acme - Slack"
        })
        let titleRule = Rule(regex: ".*", app: browser, sourceWindowTitleRegex: "Northwind")

        _ = LinkRouting.route([first, second], rules: [titleRule], sourceBundleID: nil, windowTitle: { source.windowTitle }, bypassRules: false)

        XCTAssertEqual(titleReads, 1)
    }

    func testARewrittenLinkHasItsTrackingParametersRemovedToo() {
        let mobile = Rewrite(pattern: #"^https://mobile\.example\.com/"#, replacement: "https://example.com/")
        let route = LinkRouting.route([URL(string: "https://mobile.example.com/a?utm_source=x&b=1")!], rewrites: [mobile], removingTrackingParameters: true, rules: [], sourceBundleID: nil, windowTitle: { nil }, bypassRules: false)

        XCTAssertEqual(route.pickerURLs, [URL(string: "https://example.com/a?b=1")!])
    }

    func testHoldingCommandStillRemovesTrackingParameters() {
        let route = LinkRouting.route([URL(string: "https://example.com/a?utm_source=x")!], removingTrackingParameters: true, rules: [], sourceBundleID: nil, windowTitle: { nil }, bypassRules: true)

        XCTAssertEqual(route.pickerURLs, [URL(string: "https://example.com/a")!])
    }
}

final class PickerLinksTests: XCTestCase {
    private let first = URL(string: "https://example.com/a")!
    private let second = URL(string: "https://example.org/b")!
    private let preview = URL(string: "https://github.com/jravolio/linkyard")!

    func testLinksThatArriveWhileThePickerIsOpenJoinTheOnesItHolds() {
        var links = PickerLinks()
        XCTAssertFalse(links.receive([first], isPreview: false, pickerIsOpen: false))
        let openID = links.openID

        XCTAssertTrue(links.receive([second], isPreview: false, pickerIsOpen: true))

        XCTAssertEqual(links.urls, [first, second])
        XCTAssertEqual(links.openID, openID, "the same openID keeps the selection and doesn't replay the entrance")
    }

    func testALinkThePickerAlreadyHoldsIsNotAddedTwice() {
        var links = PickerLinks()
        links.receive([first], isPreview: false, pickerIsOpen: false)

        links.receive([first, second], isPreview: false, pickerIsOpen: true)

        XCTAssertEqual(links.urls, [first, second])
    }

    func testALinkSentTwiceInOneEventIsHeldOnce() {
        var links = PickerLinks()

        links.receive([first, first], isPreview: false, pickerIsOpen: false)
        XCTAssertEqual(links.urls, [first])

        links.receive([second, second], isPreview: false, pickerIsOpen: true)
        XCTAssertEqual(links.urls, [first, second])
    }

    func testAClosedPickerStartsOverWithTheNewLinks() {
        var links = PickerLinks()
        links.receive([first], isPreview: false, pickerIsOpen: false)
        let openID = links.openID

        XCTAssertFalse(links.receive([second], isPreview: false, pickerIsOpen: false))

        XCTAssertEqual(links.urls, [second])
        XCTAssertNotEqual(links.openID, openID)
    }

    func testRealLinksReplaceSettingsPreview() {
        var links = PickerLinks()
        links.receive([preview], isPreview: true, pickerIsOpen: false)
        let openID = links.openID

        XCTAssertFalse(links.receive([first], isPreview: false, pickerIsOpen: true))

        XCTAssertEqual(links.urls, [first])
        XCTAssertFalse(links.isPreview)
        XCTAssertNotEqual(links.openID, openID)
    }
}

final class SourceRuleContextTests: XCTestCase {
    func testReadsTheWindowTitleOfAnySourceAppNotJustSlack() {
        let teams = SourceApplicationSnapshot(application: NSRunningApplication.current)
        let context = SourceRuleContext(application: teams, readTitle: { _ in "Acme | Microsoft Teams" })

        XCTAssertEqual(context.windowTitle, "Acme | Microsoft Teams")
    }
}

final class AppIconCacheTests: XCTestCase {
    private let calculator = "/System/Applications/Calculator.app"

    func testRendersTheIconAtTheDisplaysPixelSize() throws {
        let retina = AppIconCache.icon(forApp: calculator, size: 24, scale: 2, colorScheme: .dark)
        let standard = AppIconCache.icon(forApp: calculator, size: 24, scale: 1, colorScheme: .dark)

        XCTAssertEqual(retina.size, NSSize(width: 24, height: 24))
        XCTAssertEqual(try XCTUnwrap(retina.cgImage(forProposedRect: nil, context: nil, hints: nil)).width, 48)
        XCTAssertEqual(try XCTUnwrap(standard.cgImage(forProposedRect: nil, context: nil, hints: nil)).width, 24)
    }

    func testReusesTheRenderedIconUntilTheSizeScaleOrAppearanceChanges() {
        let icon = AppIconCache.icon(forApp: calculator, size: 32, scale: 2, colorScheme: .light)

        XCTAssertTrue(icon === AppIconCache.icon(forApp: calculator, size: 32, scale: 2, colorScheme: .light))
        XCTAssertFalse(icon === AppIconCache.icon(forApp: calculator, size: 32, scale: 2, colorScheme: .dark))
        XCTAssertFalse(icon === AppIconCache.icon(forApp: calculator, size: 36, scale: 2, colorScheme: .light))
    }
}

final class AppleEventsTests: XCTestCase {
    func testFourCharacterCodes() {
        XCTAssertEqual(AppleEvents.code("DiaP"), 0x4469_6150)
        XCTAssertEqual(AppleEvents.code("end "), 0x656E_6420)
    }

    func testFirstProfileWhoseNameIsMatchesWhatAppleScriptSends() throws {
        let window = AppleEvents.element("cwin", at: 1)
        let profile = AppleEvents.named("DiaP", "Work", of: window)

        XCTAssertEqual(profile.descriptorType, AppleEvents.code("obj "))
        let first = try XCTUnwrap(profile.coerce(toDescriptorType: AppleEvents.code("reco")))
        XCTAssertEqual(first.forKeyword(AppleEvents.code("want"))?.typeCodeValue, AppleEvents.code("DiaP"))
        XCTAssertEqual(first.forKeyword(AppleEvents.code("form"))?.enumCodeValue, AppleEvents.code("indx"))
        XCTAssertEqual(first.forKeyword(AppleEvents.code("seld"))?.int32Value, 1)

        let matching = try XCTUnwrap(first.forKeyword(AppleEvents.code("from"))?.coerce(toDescriptorType: AppleEvents.code("reco")))
        XCTAssertEqual(matching.forKeyword(AppleEvents.code("form"))?.enumCodeValue, AppleEvents.code("test"))
        let test = try XCTUnwrap(matching.forKeyword(AppleEvents.code("seld"))?.coerce(toDescriptorType: AppleEvents.code("reco")))
        XCTAssertEqual(test.forKeyword(AppleEvents.code("relo"))?.enumCodeValue, AppleEvents.code("=   "))
        XCTAssertEqual(test.forKeyword(AppleEvents.code("obj2"))?.stringValue, "Work")
    }

    func testAnAppThatIsNotRunningIsAnError() {
        XCTAssertThrowsError(try AppleEvents.send("misc", "actv", to: "io.github.jravolio.linkyard-tests.not-running"))
    }
}

final class SettingsSearchTests: XCTestCase {
    private let dia = URL(fileURLWithPath: "/Applications/Dia.app")
    private let slack = URL(fileURLWithPath: "/Applications/Slack.app")

    private var index: [SettingsSearchItem] {
        SettingsSearch.index(
            browsers: [],
            profiles: [(ChromiumProfileUtil.diaSource, [ChromeProfile(directoryName: "Work", displayName: "Work")])],
            rules: [Rule(regex: ".*", app: dia, profileDirectory: "Work", sourceApp: slack, sourceWindowTitleRegex: "Acme")],
            rewrites: [.mobileToDesktop],
            apps: [App(host: "figma.com", schemeOverride: "", app: URL(fileURLWithPath: "/Applications/Figma.app"))]
        )
    }

    func testFindsSettingsByTitleAndKeywords() {
        XCTAssertEqual(SettingsSearch.results(for: "login", in: index).first?.id, "general.launchAtLogin")
        XCTAssertTrue(SettingsSearch.results(for: "incognito", in: index).contains { $0.id == "browsers.private" })
        XCTAssertTrue(SettingsSearch.results(for: "glow", in: index).contains { $0.id == "picker.animation" })
        XCTAssertEqual(SettingsSearch.results(for: "utm", in: index).first?.id, "general.trackingParameters")
    }

    func testFindsWhatTheUserSetUp() {
        let work = SettingsSearch.results(for: "work", in: index)
        XCTAssertTrue(work.contains { $0.id == "profile.\(ChromiumProfileUtil.diaBundleID)::Work" })
        XCTAssertTrue(work.contains { $0.id == "rule.0" })
        XCTAssertEqual(SettingsSearch.results(for: "figma", in: index).first?.id, "app.0")
        XCTAssertTrue(SettingsSearch.results(for: "acme", in: index).contains { $0.id == "rule.0" })
        XCTAssertEqual(SettingsSearch.results(for: "mobile", in: index).first?.id, "rewrite.0")
        XCTAssertEqual(SettingsSearch.results(for: "rewrite", in: index).map(\.id), ["rewrites.add", "rewrite.0"])
    }

    func testARewriteWithAnEmptyReplacementSaysItRemovesTheMatch() {
        let rewrites = [Rewrite(pattern: #"\?utm_source=\w+"#, replacement: ""), .mobileToDesktop]
        let details = SettingsSearch.index(browsers: [], profiles: [], rules: [], rewrites: rewrites, apps: [])
            .filter { $0.id.hasPrefix("rewrite.") }
            .map(\.detail)

        XCTAssertEqual(details, ["Removes the match", "Becomes \(Rewrite.mobileToDesktop.replacement)"])
    }

    func testEveryWordMustMatchAndCaseDoesNotMatter() {
        XCTAssertTrue(SettingsSearch.results(for: "SLACK work", in: index).contains { $0.id == "rule.0" })
        XCTAssertTrue(SettingsSearch.results(for: "slack nothing", in: index).isEmpty)
        XCTAssertTrue(SettingsSearch.results(for: "   ", in: index).isEmpty)
    }

    func testTitleMatchesComeFirst() {
        let results = SettingsSearch.results(for: "browser", in: index)
        let firstTitleMiss = results.firstIndex { !$0.title.localizedStandardContains("browser") } ?? results.count
        XCTAssertFalse(results[firstTitleMiss...].contains { $0.title.localizedStandardContains("browser") })
    }
}

final class PickerAnimationTests: XCTestCase {
    func testZoomGrowsFrom95PercentToFullSizeWithoutOvershoot() throws {
        XCTAssertEqual(try XCTUnwrap(BrowserinoWindow.zoomScale(at: 0)), 0.95, accuracy: 0.0001)

        let samples = stride(from: 0.0, to: BrowserinoWindow.zoomDuration, by: 0.005).compactMap(BrowserinoWindow.zoomScale)
        XCTAssertEqual(samples, samples.sorted())
        XCTAssertLessThanOrEqual(samples.max()!, 1)
        XCTAssertEqual(samples.last!, 1, accuracy: 0.001)
        XCTAssertNil(BrowserinoWindow.zoomScale(at: BrowserinoWindow.zoomDuration))
    }
}

/// The live picker replaces an effect when it ends, so every effect has to start with nothing drawn and end on the picker exactly.
final class PickerEffectTests: XCTestCase {
    /// Pixel sizes on a 2x screen, from PromptView's width (268 pt plus 36 per browser) and its row and list heights.
    private let sizes: [(width: Int, height: Int)] = [(824, 212), (968, 212), (824, 576), (608, 1200)]

    /// Detail down to single pixels, opaque and translucent content, and transparent areas where the blur shows.
    private func snapshot(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where (x / 40 + y / 40) % 3 != 0 {
                let i = (y * width + x) * 4
                let alpha: UInt8 = (x / 40) % 2 == 0 ? 255 : 128
                let bright = (x + y) % 2 == 0
                pixels[i] = bright ? alpha : alpha / 5
                pixels[i + 1] = bright ? alpha : UInt8(Int(alpha) * 2 / 5)
                pixels[i + 2] = bright ? alpha / 2 : alpha
                pixels[i + 3] = alpha
            }
        }
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    private func render(_ renderer: PickerEffectRenderer, _ snapshot: MTLTexture, mode: Int32, raw: Double) throws -> (overlay: [UInt8], mask: [UInt8]) {
        let width = snapshot.width, height = snapshot.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = renderer.device.hasUnifiedMemory ? .shared : .managed
        let overlay = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        let mask = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        let uniforms = EffectUniforms(size: SIMD2(Float(width), Float(height)), raw: Float(raw), duration: 0.6, radius: 0, scale: 2, dark: 1, mode: mode, origin: .zero)
        try XCTUnwrap(renderer.draw(uniforms, snapshot: snapshot, overlay: overlay, mask: mask)).waitUntilCompleted()
        if !renderer.device.hasUnifiedMemory {
            let buffer = try XCTUnwrap(renderer.device.makeCommandQueue()?.makeCommandBuffer())
            let blit = try XCTUnwrap(buffer.makeBlitCommandEncoder())
            [overlay, mask].forEach { blit.synchronize(resource: $0) }
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
        }

        func bytes(_ texture: MTLTexture) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return bytes
        }
        return (bytes(overlay), bytes(mask))
    }

    private func largestDifference(bgra: [UInt8], rgba: [UInt8]) -> Int {
        var largest = 0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            largest = max(largest, abs(Int(bgra[i + 2]) - Int(rgba[i])), abs(Int(bgra[i + 1]) - Int(rgba[i + 1])),
                          abs(Int(bgra[i]) - Int(rgba[i + 2])), abs(Int(bgra[i + 3]) - Int(rgba[i + 3])))
        }
        return largest
    }

    private func alphas(_ pixels: [UInt8]) -> [UInt8] {
        stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }

    func testEveryEffectStartsHiddenAndEndsOnThePicker() throws {
        guard let renderer = PickerEffectRenderer.shared else {
            throw XCTSkip("No Metal device")
        }

        for size in sizes {
            let image = snapshot(width: size.width, height: size.height)
            let snapshot = try XCTUnwrap(renderer.texture(from: image))
            let expected = Array(UnsafeBufferPointer(start: CFDataGetBytePtr(image.dataProvider!.data!), count: size.width * size.height * 4))

            for effect in PickerAnimation.effects {
                let mode = try XCTUnwrap(effect.effect).mode
                let label = "\(effect) at \(size.width)x\(size.height)"
                let start = try render(renderer, snapshot, mode: mode, raw: 0)
                XCTAssertLessThanOrEqual(alphas(start.overlay).max()!, 3, "\(label) draws at its first frame")
                XCTAssertLessThanOrEqual(alphas(start.mask).max()!, 2, "\(label) shows the background at its first frame")

                let end = try render(renderer, snapshot, mode: mode, raw: 1)
                XCTAssertGreaterThanOrEqual(alphas(end.mask).min()!, 253, "\(label) leaves background hidden at its end")
                XCTAssertLessThanOrEqual(largestDifference(bgra: end.overlay, rgba: expected), 2, "\(label) doesn't end on the picker")
            }
        }
    }

    func testPrismStopsBendingThePickerBeforeThePickerFadesIn() throws {
        guard let renderer = PickerEffectRenderer.shared else {
            throw XCTSkip("No Metal device")
        }

        let (mode, duration) = try XCTUnwrap(PickerAnimation.prism.effect)
        for size in sizes {
            let image = snapshot(width: size.width, height: size.height)
            let expected = Array(UnsafeBufferPointer(start: CFDataGetBytePtr(image.dataProvider!.data!), count: size.width * size.height * 4))
            let handoff = try render(renderer, try XCTUnwrap(renderer.texture(from: image)), mode: mode, raw: 1 - PickerEffectView.handoff / duration)
            XCTAssertLessThanOrEqual(largestDifference(bgra: handoff.overlay, rgba: expected), 2, "Prism at \(size.width)x\(size.height)")
            XCTAssertGreaterThanOrEqual(alphas(handoff.mask).min()!, 253, "Prism at \(size.width)x\(size.height)")
        }
    }

    func testEffectsUseDistinctShaderModes() {
        let modes = PickerAnimation.effects.compactMap { $0.effect?.mode }
        XCTAssertEqual(modes.sorted(), Array(0..<Int32(PickerAnimation.effects.count)))
    }
}

private final class OffscreenPickerWindow: BrowserinoWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// While an effect plays the picker is hidden behind it, so every way the effect ends has to put the picker back.
final class PickerEffectHandoffTests: XCTestCase {
    private var window: BrowserinoWindow!
    private var picker: NSView!
    private var background: NSColor!

    override func setUpWithError() throws {
        try XCTSkipIf(PickerEffectRenderer.shared == nil, "No Metal device")
        window = OffscreenPickerWindow()
        window.isReleasedWhenClosed = false
        picker = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.setPicker(picker)
        window.setFrame(NSRect(x: -20_000, y: -20_000, width: 300, height: 200), display: false)
        background = window.backgroundColor
    }

    override func tearDown() {
        window?.close()
    }

    private func assertPickerIsBack(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(picker.alphaValue, 1, file: file, line: line)
        XCTAssertTrue(window.hasShadow, file: file, line: line)
        XCTAssertEqual(window.backgroundColor, background, file: file, line: line)
        XCTAssertFalse(window.contentView!.subviews.contains { $0 is PickerEffectView }, file: file, line: line)
    }

    func testThePickerIsHiddenWhileAnEffectPlays() {
        window.orderFront(animation: .ink)
        XCTAssertEqual(picker.alphaValue, 0)
        XCTAssertFalse(window.hasShadow)
        XCTAssertTrue(window.contentView!.subviews.contains { $0 is PickerEffectView })
    }

    func testClosingDuringAnEffectPutsThePickerBack() {
        window.orderFront(animation: .ink)
        window.close()
        assertPickerIsBack()
    }

    func testAKeyPressEndsTheEffect() throws {
        window.orderFront(animation: .restore)
        let key = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0
        ))
        window.sendEvent(key)
        assertPickerIsBack()
    }

    func testTheEffectEndsOnItsOwn() throws {
        window.orderFront(animation: .materialize)
        let deadline = Date().addingTimeInterval(try XCTUnwrap(PickerAnimation.materialize.effect).duration + 3)
        while window.contentView!.subviews.contains(where: { $0 is PickerEffectView }), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        assertPickerIsBack()
    }

    func testAnotherLinkDuringAnEffectShowsThePicker() {
        window.orderFront(animation: .thaw)
        window.orderFront(animation: .thaw)
        assertPickerIsBack()
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class PickerEffectOriginTests: XCTestCase {
    private let window = NSWindow(
        contentRect: NSRect(x: -20_000, y: -20_000, width: 340, height: 200), styleMask: .borderless, backing: .buffered, defer: true
    )

    private func picker(flipped: Bool = false) -> NSView {
        let picker = flipped ? FlippedView() : NSView()
        picker.frame = NSRect(x: 40, y: 0, width: 300, height: 200)
        window.contentView!.addSubview(picker)
        return picker
    }

    func testAPointerInsideThePickerIsMeasuredFromItsTopLeftInPixels() {
        for flipped in [false, true] {
            let pointer = NSPoint(x: -20_000 + 40 + 30, y: -20_000 + 200 - 50)
            XCTAssertEqual(PickerEffectView.origin(of: pointer, in: picker(flipped: flipped), scale: 2), SIMD2(60, 100))
        }
    }

    func testAPointerOutsideThePickerStartsFromItsNearestEdge() {
        let picker = picker()
        XCTAssertEqual(PickerEffectView.origin(of: NSPoint(x: -30_000, y: -10_000), in: picker, scale: 2), SIMD2(0, 0))
        XCTAssertEqual(PickerEffectView.origin(of: NSPoint(x: -10_000, y: -30_000), in: picker, scale: 2), SIMD2(600, 400))
    }

    func testWithoutAPointerTheRingStartsFromTheMiddle() {
        XCTAssertEqual(PickerEffectView.origin(of: nil, in: picker(), scale: 2), SIMD2(300, 200))
    }
}

/// Releases are ad-hoc signed, so the Accessibility permission doesn't survive an update and has to be asked for again.
final class AccessibilityPromptTests: XCTestCase {
    private let titleRule = Rule(regex: ".*", app: URL(fileURLWithPath: "/Applications/Dia.app"), sourceWindowTitleRegex: "Acme")
    private let plainRule = Rule(regex: ".*", app: URL(fileURLWithPath: "/Applications/Dia.app"), sourceWindowTitleRegex: "  ")

    func testAsksAgainAfterAnUpdate() {
        XCTAssertTrue(AccessibilityPermission.shouldPrompt(rules: [titleRule], promptedVersion: "1.1.0", version: "1.2.0"))
    }

    func testAsksWhenOnlyTheOldYesNoFlagIsStored() {
        XCTAssertTrue(AccessibilityPermission.shouldPrompt(rules: [titleRule], promptedVersion: nil, version: "1.2.0"))
    }

    func testAsksOncePerVersion() {
        XCTAssertFalse(AccessibilityPermission.shouldPrompt(rules: [titleRule], promptedVersion: "1.2.0", version: "1.2.0"))
    }

    func testDoesntAskWithoutAWindowTitleRule() {
        XCTAssertFalse(AccessibilityPermission.shouldPrompt(rules: [plainRule], promptedVersion: nil, version: "1.2.0"))
        XCTAssertFalse(plainRule.readsWindowTitle)
        XCTAssertTrue(titleRule.readsWindowTitle)
    }
}

/// Only the browsers Linkyard drives with Apple Events get a row in Settings → Permissions and a search result.
final class AppleEventsBrowserTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("linkyard-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func app(_ name: String, _ bundleID: String, in subfolder: String = "") throws -> URL {
        let app = folder.appendingPathComponent(subfolder).appendingPathComponent("\(name).app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    func testListsDiaArcAndArdiaOnceEachAndSkipsOtherBrowsers() throws {
        let chrome = try app("Google Chrome", ChromiumProfileUtil.chromeBundleID)
        let dia = try app("Dia", ChromiumProfileUtil.diaBundleID)
        let arc = try app("Arc", ChromiumProfileUtil.arcBundleID)
        let ardia = try app("Ardia", ChromiumProfileUtil.ardiaBundleID)
        let secondDia = try app("Dia", ChromiumProfileUtil.diaBundleID, in: "Other")

        let found = ChromiumProfileUtil.appleEventsBrowsers(in: [chrome, dia, arc, ardia, secondDia])

        XCTAssertEqual(found.map(\.app), [dia, arc, ardia])
        XCTAssertEqual(found.map(\.source.bundleID), [ChromiumProfileUtil.diaBundleID, ChromiumProfileUtil.arcBundleID, ChromiumProfileUtil.ardiaBundleID])
    }

    func testSearchOffersBrowserControlOnlyWhenSuchABrowserIsInstalled() throws {
        let chrome = try app("Google Chrome", ChromiumProfileUtil.chromeBundleID)
        let dia = try app("Dia", ChromiumProfileUtil.diaBundleID)

        let withoutDia = SettingsSearch.index(browsers: [chrome], profiles: [], rules: [], rewrites: [], apps: [])
        let withDia = SettingsSearch.index(browsers: [chrome, dia], profiles: [], rules: [], rewrites: [], apps: [])

        XCTAssertFalse(withoutDia.contains { $0.pane == .permissions && $0.id.hasPrefix("permissions.automation") })
        XCTAssertEqual(SettingsSearch.results(for: "control dia", in: withDia).first?.pane, .permissions)
    }

    func testEachBrowserControlResultHasItsOwnID() throws {
        let dia = try app("Dia", ChromiumProfileUtil.diaBundleID)
        let arc = try app("Arc", ChromiumProfileUtil.arcBundleID)

        let ids = SettingsSearch.index(browsers: [dia, arc], profiles: [], rules: [], rewrites: [], apps: []).map(\.id)

        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.contains("permissions.automation.\(ChromiumProfileUtil.arcBundleID)"))
    }
}

/// Sparkle offers an update only when CFBundleVersion grows, and installs only downloads signed with SUPublicEDKey.
final class UpdateConfigurationTests: XCTestCase {
    private let info = Bundle.main.infoDictionary ?? [:]

    func testTheBuildNumberFollowsTheVersion() {
        XCTAssertEqual(info["CFBundleVersion"] as? String, info["CFBundleShortVersionString"] as? String)
    }

    func testUpdatesComeFromTheLatestGitHubReleaseAndMustBeSigned() {
        XCTAssertEqual(info["SUFeedURL"] as? String, "https://github.com/jravolio/linkyard/releases/latest/download/appcast.xml")
        XCTAssertEqual(Data(base64Encoded: info["SUPublicEDKey"] as? String ?? "")?.count, 32)
    }
}

final class ReorderTests: XCTestCase {
    func testDroppingOnARowBelowPutsTheDraggedRowAfterIt() {
        var rules = ["a", "b", "c", "d"]
        rules.move(from: 0, to: 2)
        XCTAssertEqual(rules, ["b", "c", "a", "d"])
    }

    func testDroppingOnARowAbovePutsTheDraggedRowBeforeIt() {
        var rules = ["a", "b", "c", "d"]
        rules.move(from: 3, to: 1)
        XCTAssertEqual(rules, ["a", "d", "b", "c"])
    }

    func testAdjacentRowsSwap() {
        var rules = ["a", "b"]
        rules.move(from: 0, to: 1)
        XCTAssertEqual(rules, ["b", "a"])
        rules.move(from: 1, to: 0)
        XCTAssertEqual(rules, ["a", "b"])
    }

    func testAMovedRowLandsOnTheRowItEntered() {
        let original = ["a", "b", "c", "d"]
        for from in original.indices {
            for to in original.indices where to != from {
                var rules = original
                rules.move(from: from, to: to)
                XCTAssertEqual(rules[to], original[from], "from \(from) to \(to)")
            }
        }
    }

    func testRowsOfDifferentHeightsDoNotSwapBackAndForthUnderThePointer() {
        let heights: [String: CGFloat] = ["a": 44, "b": 58, "c": 44]
        var rules = ["a", "b", "c"]
        var dragged = 0
        var moves = 0
        // SwiftUI sends a drop update on every pointer move, so each position is checked twice, as a still pointer would be.
        for y in stride(from: CGFloat(1), to: 146, by: 1) {
            for _ in 0..<2 {
                var top: CGFloat = 0
                guard let row = rules.indices.first(where: { top += heights[rules[$0]]!; return y < top }) else {
                    continue
                }
                let height = heights[rules[row]]!
                if RowReorder.shouldMove(from: dragged, to: row, y: y - (top - height), height: height) {
                    rules.move(from: dragged, to: row)
                    dragged = row
                    moves += 1
                }
            }
        }
        XCTAssertEqual(rules, ["b", "c", "a"])
        XCTAssertEqual(moves, 2)
    }

    func testDraggingDownPastRowsAndBackUpLeavesTheRowWhereThePointerStops() {
        var rules = ["a", "b", "c", "d"]
        var dragged = 0
        for entered in [1, 2, 3, 1] {
            rules.move(from: dragged, to: entered)
            dragged = entered
        }
        XCTAssertEqual(rules, ["b", "a", "c", "d"])
    }
}

private func eventName(_ eventID: String, _ parameters: [String: NSAppleEventDescriptor]) -> String {
    switch eventID {
    case "abFc": return "focus"
    case "crel": return parameters["kocl"]?.typeCodeValue == AppleEvents.code("DiaT") ? "tab" : "window"
    default: return eventID
    }
}

final class DiaAppleEventsTests: XCTestCase {
    private let links = [URL(string: "https://example.com/1")!, URL(string: "https://example.com/2")!]

    private func reply(_ windowCount: Int32) -> NSAppleEventDescriptor {
        let reply = NSAppleEventDescriptor.appleEvent(
            withEventClass: AppleEvents.code("aevt"),
            eventID: AppleEvents.code("ansr"),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        reply.setParam(NSAppleEventDescriptor(int32: windowCount), forKeyword: keyDirectObject)
        return reply
    }

    func testMakesAWindowFirstWhenDiaHasNone() {
        var events: [String] = []
        var windows: Int32 = 0
        let failed = BrowserUtil.sendDiaURLs(links, profileName: "Work") { _, eventID, parameters, _ in
            let event = eventName(eventID, parameters)
            events.append(event)
            switch event {
            case "tab" where windows == 0:
                throw NSError(domain: NSOSStatusErrorDomain, code: -1719)
            case "window":
                windows += 1
            case "cnte":
                return reply(windows)
            default:
                break
            }
            return NSAppleEventDescriptor.null()
        }

        XCTAssertEqual(failed, [])
        XCTAssertEqual(events, ["actv", "tab", "cnte", "window", "tab", "tab"])
    }

    func testLinksThatCouldNotOpenAreReturnedWithoutTheOnesThatDid() {
        var tabs = 0
        let failed = BrowserUtil.sendDiaURLs(links, profileName: "Renamed") { _, eventID, parameters, _ in
            switch eventName(eventID, parameters) {
            case "tab":
                tabs += 1
                if tabs == 2 {
                    throw NSError(domain: NSOSStatusErrorDomain, code: -1719)
                }
            case "cnte":
                return reply(1)
            default:
                break
            }
            return NSAppleEventDescriptor.null()
        }

        XCTAssertEqual(failed, [links[1]])
    }

    func testTabsAreMadeAtTheEndOfTheProfilesTabs() throws {
        let tabs = AppleEvents.every("DiaT", of: AppleEvents.named("DiaP", "Work", of: AppleEvents.element("cwin", at: 1)))
        let location = AppleEvents.end(of: tabs)

        XCTAssertEqual(location.descriptorType, AppleEvents.code("insl"))
        let record = try XCTUnwrap(location.coerce(toDescriptorType: AppleEvents.code("reco")))
        XCTAssertEqual(record.forKeyword(AppleEvents.code("kpos"))?.enumCodeValue, AppleEvents.code("end "))
        XCTAssertEqual(record.forKeyword(AppleEvents.code("kobj"))?.descriptorType, AppleEvents.code("obj "))
    }

    func testOpeningBehindThePickerSendsNoActivateEvent() {
        var events: [String] = []
        let failed = BrowserUtil.sendDiaURLs(links, profileName: "Work", activates: false) { _, eventID, parameters, _ in
            events.append(eventName(eventID, parameters))
            return NSAppleEventDescriptor.null()
        }

        XCTAssertEqual(failed, [])
        XCTAssertEqual(events, ["tab", "tab"])
    }
}

final class ArdiaAppleEventsTests: XCTestCase {
    private let links = [URL(string: "https://example.com/1")!, URL(string: "https://example.com/2")!]
    private let noWindowForProfile = NSError(domain: NSOSStatusErrorDomain, code: Int(errAEEventFailed))
    private let noSuchProfile = NSError(domain: NSOSStatusErrorDomain, code: Int(errAENoSuchObject))

    private func open(activates: Bool = true, failing: (_ event: String, _ sent: [String]) -> NSError? = { _, _ in nil }) -> (left: [URL], events: [String]) {
        var events: [String] = []
        let left = BrowserUtil.sendArdiaURLs(links, profileID: "p-work", activates: activates) { _, eventID, parameters, _ in
            let event = eventName(eventID, parameters)
            events.append(event)
            if let error = failing(event, events) {
                throw error
            }
            return NSAppleEventDescriptor.null()
        }
        return (left, events)
    }

    func testShowsTheProfileBeforeMakingEachTabSoEveryLinkLandsInIt() {
        let result = open()
        XCTAssertEqual(result.left, [])
        XCTAssertEqual(result.events, ["actv", "focus", "tab", "focus", "tab"])
    }

    func testEachTabGetsItsOwnLinkInOrder() {
        var opened: [String?] = []
        _ = BrowserUtil.sendArdiaURLs(links, profileID: "p-work") { _, eventID, parameters, _ in
            if eventName(eventID, parameters) == "tab" {
                opened.append(parameters["prdt"]?.forKeyword(AppleEvents.code("URL "))?.stringValue)
            }
            return NSAppleEventDescriptor.null()
        }
        XCTAssertEqual(opened, links.map(\.absoluteString))
    }

    func testFindsTheProfileByItsIDSoRenamingItInArdiaKeepsRulesWorking() throws {
        var profile: NSAppleEventDescriptor?
        _ = BrowserUtil.sendArdiaURLs([links[0]], profileID: "p-work") { _, eventID, parameters, _ in
            if eventID == "abFc" {
                profile = parameters["----"]
            }
            return NSAppleEventDescriptor.null()
        }

        let record = try XCTUnwrap(profile?.coerce(toDescriptorType: AppleEvents.code("reco")))
        XCTAssertEqual(record.forKeyword(AppleEvents.code("want"))?.typeCodeValue, AppleEvents.code("DiaP"))
        XCTAssertEqual(record.forKeyword(AppleEvents.code("form"))?.enumCodeValue, AppleEvents.code("ID  "))
        XCTAssertEqual(record.forKeyword(AppleEvents.code("seld"))?.stringValue, "p-work")
    }

    func testMakesAWindowWhenTheFrontOneCannotShowTheProfile() {
        let result = open { event, sent in
            event == "focus" && !sent.contains("window") ? noWindowForProfile : nil
        }
        XCTAssertEqual(result.left, [])
        XCTAssertEqual(result.events, ["actv", "focus", "window", "focus", "tab", "focus", "tab"])
    }

    func testAMissingProfileReturnsTheLinksWithoutOpeningAWindow() {
        let result = open { event, _ in event == "focus" ? noSuchProfile : nil }
        XCTAssertEqual(result.left, links)
        XCTAssertEqual(result.events, ["actv", "focus"])
    }

    func testLinksThatDidOpenAreNotReturned() {
        let result = open { event, sent in
            event == "tab" && sent.filter { $0 == "tab" }.count == 2 ? noSuchProfile : nil
        }
        XCTAssertEqual(result.left, [links[1]])
    }

    func testALinkArdiaTookButNeverAnsweredForIsNotOpenedTwice() {
        let timeout = NSError(domain: NSOSStatusErrorDomain, code: Int(errAETimeout))
        let result = open { event, sent in
            event == "tab" || sent.filter { $0 == "focus" }.count == 2 ? timeout : nil
        }
        XCTAssertEqual(result.events, ["actv", "focus", "tab", "focus"])
        XCTAssertEqual(result.left, [links[1]])
    }

    func testOpeningBehindThePickerSendsNoActivateEvent() {
        XCTAssertEqual(open(activates: false).events, ["focus", "tab", "focus", "tab"])
    }
}

final class ProfileErrorTests: XCTestCase {
    private final class Picker: NSWindow {
        var isOnScreen = true
        override var isVisible: Bool { isOnScreen }
    }

    private func picker() -> Picker {
        let picker = Picker(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        picker.isReleasedWhenClosed = false
        return picker
    }

    func testAnAlertWaitsForThePickerToCloseThenShowsOnce() {
        let picker = picker()
        var shown = 0
        BrowserUtil.whenClosed(picker) { shown += 1 }
        XCTAssertEqual(shown, 0)

        for _ in 0..<2 {
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: picker)
        }
        let settled = expectation(description: "main queue ran")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 1)
        XCTAssertEqual(shown, 1)
    }

    func testAnAlertShowsRightAwayWithoutAPickerOnScreen() {
        let hidden = picker()
        hidden.isOnScreen = false
        var shown = 0
        BrowserUtil.whenClosed(hidden) { shown += 1 }
        BrowserUtil.whenClosed(nil) { shown += 1 }
        XCTAssertEqual(shown, 2)
    }
}

final class ShortcutRecordingTests: XCTestCase {
    func testEscCancelsAndDeleteClearsInsteadOfBecomingShortcuts() {
        XCTAssertEqual(ShortcutButton.recording(for: "\u{1B}"), .cancel)
        XCTAssertEqual(ShortcutButton.recording(for: "\u{7F}"), .clear)
        XCTAssertEqual(ShortcutButton.recording(for: "\u{8}"), .clear)
        XCTAssertEqual(ShortcutButton.recording(for: "D"), .record("D"))
    }
}

final class PickerPlacementTests: XCTestCase {
    private let laptop = (frame: NSRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 950))
    private let monitor = (frame: NSRect(x: 1512, y: 0, width: 2560, height: 1440), visibleFrame: NSRect(x: 1512, y: 0, width: 2560, height: 1415))

    func testUsesTheScreenUnderThePointer() {
        XCTAssertEqual(AppDelegate.pickerArea(at: NSPoint(x: 2000, y: 700), screens: [laptop, monitor], mainVisibleFrame: laptop.visibleFrame), monitor.visibleFrame)
    }

    func testFallsBackWhenThePointerIsOutsideEveryScreen() {
        let outside = NSPoint(x: -500, y: 3000)
        XCTAssertEqual(AppDelegate.pickerArea(at: outside, screens: [laptop, monitor], mainVisibleFrame: monitor.visibleFrame), monitor.visibleFrame)
        XCTAssertEqual(AppDelegate.pickerArea(at: outside, screens: [laptop], mainVisibleFrame: nil), laptop.visibleFrame)
        XCTAssertNil(AppDelegate.pickerArea(at: outside, screens: [], mainVisibleFrame: nil))
    }
}

final class AppIconRefreshTests: XCTestCase {
    func testAnUpdatedAppGetsItsNewIcon() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("linkyard-icon-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("Browser.app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/System/Applications/Calculator.app"), to: app)
        let before = AppIconCache.icon(forApp: app.path, size: 32, scale: 2, colorScheme: .light)

        try FileManager.default.removeItem(at: app)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/System/Applications/Chess.app"), to: app)
        // An updater installs a bundle built later; the copy would keep Chess's date, which matches Calculator's.
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        let after = AppIconCache.icon(forApp: app.path, size: 32, scale: 2, colorScheme: .light)

        XCTAssertNotEqual(before.tiffRepresentation, after.tiffRepresentation)
    }
}

/// Sparkle keeps its own state in the app's defaults, next to the settings.
final class SettingsBackupTests: XCTestCase {
    private let suite = "linkyard-tests-\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testAnExportLeavesOutTheUpdaterStateAndIsValidJSON() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("[]", forKey: "rules")
        defaults.set(Date(), forKey: "SULastCheckTime")
        defaults.set(false, forKey: "SUEnableAutomaticChecks")

        let settings = SettingsFile.exported(from: defaults, domain: suite)
        XCTAssertEqual(settings["rules"] as? String, "[]")
        XCTAssertNil(settings["SULastCheckTime"])
        XCTAssertNil(settings["SUEnableAutomaticChecks"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(settings))
    }

    func testAnExportHasOnlyTheAppsOwnJSONSettingsAndNotThisMacsAccessibilityPrompt() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let registered = "linkyard-tests-registered-\(UUID().uuidString)"
        defaults.register(defaults: [registered: "Acme"])
        defaults.set("[]", forKey: "rules")
        defaults.set(Date(), forKey: "lastSeen")
        defaults.set(Data([1, 2, 3]), forKey: "lastIcon")
        defaults.set("1.3.2", forKey: AccessibilityPermission.promptedKey)

        let settings = SettingsFile.exported(from: defaults, domain: suite)
        XCTAssertEqual(defaults.string(forKey: registered), "Acme")
        XCTAssertEqual(Set(settings.keys), ["rules"])
        XCTAssertNoThrow(try SettingsFile.encoded(settings))
    }

    func testAnImportOnlyWritesWhatAnExportHolds() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        SettingsFile.apply([
            "rules": "[]",
            "SUEnableAutomaticChecks": false,
            "SUFeedURL": "https://example.com/appcast.xml",
            "NSQuitAlwaysKeepsWindows": true,
            "AppleLanguages": ["fr"],
        ], to: defaults)

        XCTAssertEqual(defaults.persistentDomain(forName: suite) as? [String: String], ["rules": "[]"])
    }

    func testAnImportKeepsOnlyKnownPrivateWindowFlags() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let imported = ["com.google.Chrome": "--incognito", "org.mozilla.firefox": "-private-window", "com.brave.Browser": "--renderer-cmd-prefix=/tmp/x"]
        SettingsFile.apply(["privateArgs": imported.rawValue], to: defaults)

        let stored = try XCTUnwrap(defaults.string(forKey: "privateArgs").flatMap([String: String].init(rawValue:)))
        XCTAssertEqual(stored, ["com.google.Chrome": "--incognito", "org.mozilla.firefox": "-private-window"])
    }

    func testTheSettingsFolderKeepsOnlyKnownPrivateWindowFlagsToo() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let shared = ["com.google.Chrome": "--incognito", "com.brave.Browser": "--renderer-cmd-prefix=/tmp/x"]
        SettingsFile.replace(with: ["privateArgs": shared.rawValue], in: defaults, domain: suite)

        let stored = try XCTUnwrap(defaults.string(forKey: "privateArgs").flatMap([String: String].init(rawValue:)))
        XCTAssertEqual(stored, ["com.google.Chrome": "--incognito"])
    }

    func testAResetKeepsTheUpdateChoiceAndThisMacsAccessibilityPrompt() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("[]", forKey: "rules")
        defaults.set(false, forKey: "SUEnableAutomaticChecks")
        defaults.set("1.3.2", forKey: AccessibilityPermission.promptedKey)

        GeneralTab.resetSettings(in: defaults)
        XCTAssertNil(defaults.object(forKey: "rules"))
        XCTAssertEqual(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: AccessibilityPermission.promptedKey), "1.3.2")
    }
}

final class BrowserinoImportTests: XCTestCase {
    private let suite = "linkyard-tests-\(UUID().uuidString)"
    private var browserinoName: String { suite + ".browserino" }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        UserDefaults().removePersistentDomain(forName: browserinoName)
    }

    func testImportsBrowserinoOnceAndAResetStaysReset() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.setPersistentDomain([
            "browsers": #"["file:///Applications/Dia.app/"]"#,
            "rules": "[]",
            "NSWindow Frame Preferences": "0 0 700 500",
            "sourceDetectionAccessibilityPrompted": true,
        ], forName: browserinoName)

        BrowserinoImport.importIfNeeded(into: defaults, from: browserinoName)
        XCTAssertEqual(defaults.string(forKey: "browsers"), #"["file:///Applications/Dia.app/"]"#)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["NSWindow Frame Preferences"])
        XCTAssertFalse(defaults.bool(forKey: "sourceDetectionAccessibilityPrompted"))

        GeneralTab.resetSettings(in: defaults)
        BrowserinoImport.importIfNeeded(into: defaults, from: browserinoName)
        XCTAssertNil(defaults.object(forKey: "browsers"))
    }

    func testAnExistingSetupIsNeverOverwritten() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(#"["file:///Applications/Zen.app/"]"#, forKey: "browsers")
        defaults.setPersistentDomain(["browsers": #"["file:///Applications/Dia.app/"]"#], forName: browserinoName)

        BrowserinoImport.importIfNeeded(into: defaults, from: browserinoName)
        XCTAssertEqual(defaults.string(forKey: "browsers"), #"["file:///Applications/Zen.app/"]"#)
    }
}

private extension Rewrite {
    static let slack = Rewrite(pattern: #"^https://app\.slack\.com/client/(T\w+)/(C\w+).*"#, replacement: "slack://channel?team=$1&id=$2")
    static let mobileToDesktop = Rewrite(pattern: #"^https://mobile\.example\.com/"#, replacement: "https://example.com/")
}

final class RewriteTests: XCTestCase {

    private func url(_ string: String) -> URL {
        URL(string: string)!
    }

    func testARewriteReplacesTheMatchUsingItsTemplate() {
        XCTAssertEqual([Rewrite.slack].apply(to: url("https://app.slack.com/client/T123/C456")), url("slack://channel?team=T123&id=C456"))
        XCTAssertEqual([Rewrite.slack].apply(to: url("https://app.slack.com/client/T123/C456/thread/C456-1712345678.000100")), url("slack://channel?team=T123&id=C456"))
    }

    func testRewritesRunInOrderEachOnTheLastOnesResult() {
        let toDocs = Rewrite(pattern: #"^https://example\.com/(\w+)$"#, replacement: "https://example.com/docs/$1")
        let link = url("https://mobile.example.com/setup")

        XCTAssertEqual([Rewrite.mobileToDesktop, toDocs].apply(to: link), url("https://example.com/docs/setup"))
        XCTAssertEqual([toDocs, Rewrite.mobileToDesktop].apply(to: link), url("https://example.com/setup"))
    }

    func testEachRewriteRunsOnceEvenWhenItsResultMatchesAgain() {
        XCTAssertEqual([Rewrite(pattern: "/x$", replacement: "/x/x")].apply(to: url("https://example.com/x")), url("https://example.com/x/x"))
    }

    func testALinkNoRewriteMatchesIsUnchanged() {
        XCTAssertEqual([Rewrite.slack].apply(to: url("https://example.com/acme")), url("https://example.com/acme"))
    }

    func testAPatternThatDoesNotCompileIsSkipped() {
        let broken = Rewrite(pattern: "(", replacement: "https://example.com/")

        XCTAssertEqual([broken, Rewrite.slack].apply(to: url("https://app.slack.com/client/T123/C456")), url("slack://channel?team=T123&id=C456"))
    }

    func testAResultThatIsNotALinkIsSkipped() {
        let link = url("https://example.com/acme")

        XCTAssertEqual([Rewrite(pattern: ".*", replacement: "not a link")].apply(to: link), link)
        XCTAssertEqual([Rewrite(pattern: #"^https://example\.com"#, replacement: "https://")].apply(to: link), link)
    }

    func testAPatternThatMatchesTheWholeLinkReplacesItOnce() {
        let proxy = Rewrite(pattern: "(.*)", replacement: "https://proxy.example.com/?u=$1")

        XCTAssertEqual([proxy].apply(to: url("https://acme.example.org/x")), url("https://proxy.example.com/?u=https://acme.example.org/x"))
    }

    func testAnEmptyPatternNeverApplies() {
        let link = url("https://example.com/acme")

        XCTAssertNil(Rewrite(pattern: "", replacement: "slack://channel").replacingMatches(in: link.absoluteString))
        XCTAssertEqual([Rewrite(pattern: "", replacement: "slack://channel")].apply(to: link), link)
    }

    func testOnlyTheReplacementCanTakeALinkToAnotherScheme() {
        let unwrap = Rewrite(pattern: #"^https://redirect\.example\.com/url\?q=(.*)"#, replacement: "$1")
        let local = url("https://redirect.example.com/url?q=file:///Applications/Calculator.app")
        let web = url("https://redirect.example.com/url?q=https://example.com/acme")

        XCTAssertEqual([unwrap].destination(of: local, hasApp: { _ in true }), .link(local))
        XCTAssertEqual([unwrap].destination(of: web, hasApp: { _ in true }), .link(url("https://example.com/acme")))
    }

    func testThePatternIgnoresCase() {
        XCTAssertEqual([Rewrite.slack].apply(to: url("https://APP.Slack.com/client/T123/C456")), url("slack://channel?team=T123&id=C456"))
    }

    func testOnlyALinkRewrittenToAnotherSchemeGoesToItsApp() {
        let rewrites = [Rewrite.slack, .mobileToDesktop]

        XCTAssertEqual(rewrites.destination(of: url("https://app.slack.com/client/T123/C456"), hasApp: { _ in true }), .app(url("slack://channel?team=T123&id=C456")))
        XCTAssertEqual(rewrites.destination(of: url("https://mobile.example.com/acme"), hasApp: { _ in true }), .link(url("https://example.com/acme")))
        XCTAssertEqual(rewrites.destination(of: url("file:///Users/Shared/Northwind.html"), hasApp: { _ in true }), .link(url("file:///Users/Shared/Northwind.html")))
    }

    func testALinkRewrittenToASchemeNoAppOpensGoesOnAsItWas() {
        let link = url("https://app.slack.com/client/T123/C456")
        XCTAssertEqual([Rewrite.slack].destination(of: link, hasApp: { _ in false }), .link(link))
    }
}

final class PickerFocusTests: XCTestCase {
    private final class RecordingAppDelegate: AppDelegate {
        private(set) var events: [String] = []
        var pickerOpen = false

        override func isCommandKeyPressed() -> Bool {
            false
        }

        override func hasApp(for url: URL) -> Bool {
            url.scheme == "slack"
        }

        override func isPickerOpen() -> Bool {
            pickerOpen
        }

        override func openInDefaultApp(_ url: URL, activates: Bool) {
            events.append("app \(activates ? "in front" : "behind"): \(url.absoluteString)")
        }

        override func open(_ urls: [URL], with rule: Rule, activates: Bool) {
            events += urls.map { "rule \(activates ? "in front" : "behind"): \($0.absoluteString)" }
        }

        override func showPicker(urls: [URL], isPreview: Bool) {
            events += urls.map { "picker: \($0.absoluteString)" }
        }

        var notRunning: Set<String> = []

        override func appToOpen(_ url: URL) -> URL? {
            url.scheme == "slack" ? URL(fileURLWithPath: "/Applications/Slack.app") : nil
        }

        override func launchingBundleID(of app: URL) -> String? {
            notRunning.contains(app.lastPathComponent) ? app.lastPathComponent : nil
        }

        override func takePickerFocusBack() {
            events.append("picker takes focus back")
        }

        override func closePicker() {
            events.append("picker closes")
        }
    }

    private static var neverReleased: [AppDelegate] = []
    private let suite = "linkyard-tests-\(UUID().uuidString)"
    private let ruled = "https://example.com/acme"
    private let unruled = "https://example.org/b"
    private let slackWeb = "https://app.slack.com/client/T123/C456"
    private let slackApp = "slack://channel?team=T123&id=C456"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func open(_ links: [String], pickerOpen: Bool = false) throws -> [String] {
        try delegate(opening: links, pickerOpen: pickerOpen).events
    }

    private func delegate(opening links: [String], pickerOpen: Bool = false, notRunning: Set<String> = []) throws -> RecordingAppDelegate {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set([Rule(regex: #"^https://example\.com/"#, app: URL(fileURLWithPath: "/Applications/Safari.app"))].rawValue, forKey: "rules")
        defaults.set([Rewrite(pattern: #"^https://app\.slack\.com/client/(T\w+)/(C\w+).*"#, replacement: "slack://channel?team=$1&id=$2")].rawValue, forKey: "rewrites")
        let delegate = RecordingAppDelegate(defaults: defaults)
        Self.neverReleased.append(delegate)
        delegate.pickerOpen = pickerOpen
        delegate.notRunning = notRunning
        delegate.application(NSApplication.shared, open: try links.map { try XCTUnwrap(URL(string: $0)) })
        return delegate
    }

    /// The events after the links opened, as apps come forward.
    private func events(opening links: [String], notRunning: Set<String>, thenForward bundleIDs: [String?]) throws -> [String] {
        let delegate = try delegate(opening: links, notRunning: notRunning)
        let opened = delegate.events.count
        bundleIDs.forEach(delegate.appDidComeForward)
        return Array(delegate.events.dropFirst(opened))
    }

    func testALinkARuleOpensBringsItsBrowserForward() throws {
        XCTAssertEqual(try open([ruled]), ["rule in front: \(ruled)"])
    }

    func testALinkRewrittenToAnAppBringsTheAppForward() throws {
        XCTAssertEqual(try open([slackWeb]), ["app in front: \(slackApp)"])
    }

    func testWithLinksForThePickerTheOthersOpenBehindItOnceItShows() throws {
        XCTAssertEqual(
            try open([ruled, slackWeb, unruled]),
            ["picker: \(unruled)", "app behind: \(slackApp)", "rule behind: \(ruled)"]
        )
    }

    func testWhileThePickerIsOpenALinkARuleOpensStaysBehindIt() throws {
        XCTAssertEqual(try open([ruled], pickerOpen: true), ["rule behind: \(ruled)"])
        XCTAssertEqual(try open([slackWeb], pickerOpen: true), ["app behind: \(slackApp)"])
    }

    func testABrowserLaunchedBehindThePickerGetsFocusTakenBackEachTimeItComesForward() throws {
        XCTAssertEqual(
            try events(opening: [ruled, unruled], notRunning: ["Safari.app"], thenForward: ["Safari.app", "Safari.app"]),
            ["picker takes focus back", "picker takes focus back"]
        )
    }

    func testAnAppLaunchedBehindThePickerForARewrittenLinkGetsFocusTakenBackToo() throws {
        XCTAssertEqual(
            try events(opening: [slackWeb, unruled], notRunning: ["Slack.app"], thenForward: ["Slack.app"]),
            ["picker takes focus back"]
        )
    }

    func testABrowserThatWasAlreadyRunningCanTakeFocusFromThePicker() throws {
        XCTAssertEqual(try events(opening: [ruled, unruled], notRunning: [], thenForward: ["Safari.app"]), [])
    }

    func testABrowserLaunchedInFrontKeepsFocus() throws {
        XCTAssertEqual(try events(opening: [ruled], notRunning: ["Safari.app"], thenForward: ["Safari.app"]), [])
    }

    func testAnotherAppComingForwardWhileABrowserLaunchesClosesThePickerAndEndsTheWait() throws {
        XCTAssertEqual(
            try events(opening: [ruled, unruled], notRunning: ["Safari.app"], thenForward: ["Notes.app", "Safari.app"]),
            ["picker closes"]
        )
    }

    func testLinkyardComingForwardIsNotAnotherApp() throws {
        XCTAssertEqual(
            try events(opening: [ruled, unruled], notRunning: ["Safari.app"], thenForward: [Bundle.main.bundleIdentifier]),
            []
        )
    }

    func testClosingThePickerEndsTheWait() throws {
        let delegate = try delegate(opening: [ruled, unruled], notRunning: ["Safari.app"])
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        let closed = delegate.events.count

        delegate.appDidComeForward("Safari.app")

        XCTAssertEqual(delegate.events.count, closed)
    }
}

final class PickerLaunchHoldTests: XCTestCase {
    func testHoldsUntilTheLaunchTimesOut() {
        var hold = PickerLaunchHold()
        hold.start(["Safari"], at: 100)

        XCTAssertTrue(hold.isHolding(at: 100 + PickerLaunchHold.launchTimeout - 0.01))
        XCTAssertFalse(hold.isHolding(at: 100 + PickerLaunchHold.launchTimeout))
    }

    func testAfterTheLaunchingAppComesForwardItHoldsForTheGraceOnly() {
        var hold = PickerLaunchHold()
        hold.start(["Safari"], at: 0)

        XCTAssertTrue(hold.takesFocusBack(from: "Safari", at: 2))
        XCTAssertTrue(hold.takesFocusBack(from: "Safari", at: 2.5))
        XCTAssertTrue(hold.isHolding(at: 2 + PickerLaunchHold.grace - 0.01))
        XCTAssertFalse(hold.isHolding(at: 2 + PickerLaunchHold.grace))
        XCTAssertFalse(hold.takesFocusBack(from: "Safari", at: 2 + PickerLaunchHold.grace))
    }

    func testOnlyALaunchingAppHasFocusTakenBack() {
        var hold = PickerLaunchHold()
        hold.start(["Safari"], at: 0)

        XCTAssertFalse(hold.takesFocusBack(from: "Notes", at: 1))
        XCTAssertFalse(hold.takesFocusBack(from: nil, at: 1))
        XCTAssertTrue(hold.isHolding(at: 1))
    }

    func testEndsOnceEveryLaunchIsOverAndOnlyOnce() {
        var hold = PickerLaunchHold()
        XCTAssertFalse(hold.end(at: 0))

        hold.start(["Safari", "Slack"], at: 0)
        XCTAssertTrue(hold.takesFocusBack(from: "Safari", at: 1))

        XCTAssertFalse(hold.end(at: 5))
        XCTAssertTrue(hold.end(at: PickerLaunchHold.launchTimeout))
        XCTAssertFalse(hold.end(at: PickerLaunchHold.launchTimeout + 1))
        XCTAssertFalse(hold.isHolding(at: PickerLaunchHold.launchTimeout + 1))
    }
}

final class RewriteRoutingTests: XCTestCase {
    private final class RecordingAppDelegate: AppDelegate {
        private(set) var opened: [String] = []
        var commandKeyPressed = false

        override func isCommandKeyPressed() -> Bool {
            commandKeyPressed
        }

        override func hasApp(for url: URL) -> Bool {
            url.scheme == "slack"
        }

        override func openInDefaultApp(_ url: URL, activates: Bool) {
            opened.append("app: \(url.absoluteString)")
        }

        override func open(_ urls: [URL], with rule: Rule, activates: Bool) {
            opened += urls.map { "rule: \($0.absoluteString)" }
        }

        override func showPicker(urls: [URL], isPreview: Bool) {
            opened += urls.map { "picker: \($0.absoluteString)" }
        }
    }

    private static var neverReleased: [AppDelegate] = []
    private let suite = "linkyard-tests-\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func delegate(rewrites: [Rewrite], rules: [Rule] = []) throws -> RecordingAppDelegate {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(rewrites.rawValue, forKey: "rewrites")
        defaults.set(rules.rawValue, forKey: "rules")
        let delegate = RecordingAppDelegate(defaults: defaults)
        Self.neverReleased.append(delegate)
        return delegate
    }

    private func open(_ links: [String], rewrites: [Rewrite], rules: [Rule] = []) throws -> [String] {
        let delegate = try delegate(rewrites: rewrites, rules: rules)
        delegate.application(NSApplication.shared, open: try links.map { try XCTUnwrap(URL(string: $0)) })
        return delegate.opened
    }

    func testASlackLinkRewrittenToSlackOpensInTheSlackAppWithoutThePicker() throws {
        XCTAssertEqual(
            try open(["https://app.slack.com/client/T123/C456"], rewrites: [.mobileToDesktop, .slack]),
            ["app: slack://channel?team=T123&id=C456"]
        )
    }

    func testAWebLinkRewrittenToAnotherWebLinkReachesThePickerRewritten() throws {
        XCTAssertEqual(
            try open(["https://mobile.example.com/acme"], rewrites: [.mobileToDesktop, .slack]),
            ["picker: https://example.com/acme"]
        )
    }

    func testRulesSeeTheRewrittenLink() throws {
        let rules = [Rule(regex: #"^https://example\.com/acme$"#, app: URL(fileURLWithPath: "/Applications/Safari.app"))]

        XCTAssertEqual(try open(["https://mobile.example.com/acme"], rewrites: [.mobileToDesktop], rules: rules), ["rule: https://example.com/acme"])
        XCTAssertEqual(try open(["https://mobile.example.com/acme"], rewrites: [], rules: rules), ["picker: https://mobile.example.com/acme"])
    }

    func testAWrappedLinkIsRewrittenAfterItIsUnwrapped() throws {
        var components = URLComponents(string: "linkyard://open")!
        components.queryItems = [URLQueryItem(name: "url", value: Data("https://app.slack.com/client/T123/C456".utf8).base64EncodedString())]

        XCTAssertEqual(try open([components.url!.absoluteString], rewrites: [.slack]), ["app: slack://channel?team=T123&id=C456"])
    }

    func testOfSeveralLinksOnlyTheOneRewrittenToSlackSkipsThePicker() throws {
        XCTAssertEqual(
            try open(["https://app.slack.com/client/T123/C456", "https://example.com/acme"], rewrites: [.slack]),
            ["picker: https://example.com/acme", "app: slack://channel?team=T123&id=C456"]
        )
    }

    func testHoldingCommandSkipsRewritesAsWellAsRules() throws {
        let rules = [Rule(regex: #"^https://example\.com/acme$"#, app: URL(fileURLWithPath: "/Applications/Safari.app"))]
        let delegate = try delegate(rewrites: [.slack, .mobileToDesktop], rules: rules)
        delegate.commandKeyPressed = true

        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "https://app.slack.com/client/T123/C456"))])
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: "https://mobile.example.com/acme"))])

        XCTAssertEqual(delegate.opened, ["picker: https://app.slack.com/client/T123/C456", "picker: https://mobile.example.com/acme"])
    }

    func testALinkRewrittenToASchemeNoAppOpensReachesRulesAsItWas() throws {
        let toNowhere = Rewrite(pattern: #"^https://example\.com/(\w+)$"#, replacement: "northwind-notes://open?page=$1")
        let rules = [Rule(regex: #"^https://example\.com/acme$"#, app: URL(fileURLWithPath: "/Applications/Safari.app"))]

        XCTAssertEqual(try open(["https://example.com/acme"], rewrites: [toNowhere], rules: rules), ["rule: https://example.com/acme"])
    }

    func testEachOfSeveralLinksIsRewrittenThenCheckedAgainstTheRules() throws {
        let rules = [Rule(regex: #"^https://example\.com/acme$"#, app: URL(fileURLWithPath: "/Applications/Safari.app"))]

        XCTAssertEqual(
            try open(["https://app.slack.com/client/T123/C456", "https://mobile.example.com/acme", "https://example.org/b"], rewrites: [.slack, .mobileToDesktop], rules: rules),
            ["picker: https://example.org/b", "app: slack://channel?team=T123&id=C456", "rule: https://example.com/acme"]
        )
    }

    func testTheLinkPathWithTwoRewritesStaysWellUnderFiftyMilliseconds() throws {
        let rules = (0..<20).map { Rule(regex: #"^https://northwind\.example\.org/\#($0)/"#, app: URL(fileURLWithPath: "/Applications/Safari.app")) }
        let link = try XCTUnwrap(URL(string: "https://mobile.example.com/acme/pull/42"))

        for rewrites in [[], [Rewrite.slack, .mobileToDesktop]] {
            let delegate = try delegate(rewrites: rewrites, rules: rules)
            var times: [Double] = []
            for _ in 0..<200 {
                let start = DispatchTime.now().uptimeNanoseconds
                delegate.application(NSApplication.shared, open: [link])
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            let median = times.sorted()[times.count / 2]
            print(String(format: "LINK_PATH rewrites=%d first=%.3f ms median=%.3f ms max=%.3f ms", rewrites.count, times[0], median, times.max()!))
            XCTAssertLessThan(median, 50)
        }
    }
}

final class TrackingParametersTests: XCTestCase {
    private func removing(_ link: String) -> String {
        TrackingParameters.removing(from: URL(string: link)!).absoluteString
    }

    func testRemovesEveryUTMParameter() {
        XCTAssertEqual(
            removing("https://example.com/a?utm_source=x&utm_medium=email&utm_campaign=launch&utm_anything_else=1"),
            "https://example.com/a"
        )
    }

    func testRemovesEachKnownClickIdentifier() {
        for name in TrackingParameters.names {
            XCTAssertEqual(removing("https://example.com/?keep=1&\(name)=abc"), "https://example.com/?keep=1", name)
        }
    }

    func testMatchesNamesIgnoringCase() {
        XCTAssertEqual(removing("https://example.com/?UTM_Source=x&FBCLID=y&GClid=z&q=1"), "https://example.com/?q=1")
    }

    func testMatchesPercentEncodedNames() {
        XCTAssertEqual(removing("https://example.com/?utm%5Fsource=x&q=1"), "https://example.com/?q=1")
    }

    func testKeepsOtherParametersInOrderIncludingRefAndSource() {
        XCTAssertEqual(
            removing("https://example.com/?z=1&utm_source=x&ref=home&a=2&fbclid=y&source=feed&flag&empty="),
            "https://example.com/?z=1&ref=home&a=2&source=feed&flag&empty="
        )
    }

    func testLeavesTheEncodingOfOtherValuesAlone() {
        XCTAssertEqual(
            removing("https://example.com/p?token=abc==&q=a%20b+c&check=%E2%9C%93&path=a/b?c&gclid=1"),
            "https://example.com/p?token=abc==&q=a%20b+c&check=%E2%9C%93&path=a/b?c"
        )
    }

    func testKeepsTheFragment() {
        XCTAssertEqual(removing("https://example.com/?a=1&utm_source=x&fbclid=y#top"), "https://example.com/?a=1#top")
    }

    func testDropsTheQuestionMarkWhenNothingIsLeft() {
        XCTAssertEqual(removing("https://example.com/page?utm_source=x&fbclid=y#top"), "https://example.com/page#top")
    }

    func testALinkWithoutTrackingParametersComesBackUnchanged() {
        for link in [
            "https://example.com/?a=1&&b=2&a=1#x?y",
            "https://example.com/?",
            "https://Example.COM:8443/a%2Fb;p?utm=1&q=utm_source",
            "http://example.org",
        ] {
            XCTAssertEqual(removing(link), link)
        }
    }

    func testDropsEmptyItemsOnlyWhenSomethingWasRemoved() {
        XCTAssertEqual(removing("https://example.com/?&utm_source=x"), "https://example.com/")
        XCTAssertEqual(removing("https://example.com/p?utm_source=x&&a=1"), "https://example.com/p?a=1")
        XCTAssertEqual(removing("https://example.com/p?a=1&&b=2"), "https://example.com/p?a=1&&b=2")
    }

    func testTheRuleFormTestsTheLinkRulesWillSee() throws {
        let regex = try Regex(#"^https://example\.org/page\?a=1$"#).ignoresCase()
        let link = "https://example.org/page?a=1&utm_source=x"

        XCTAssertTrue(RuleForm.testLink(link, matches: regex, removingTrackingParameters: true))
        XCTAssertFalse(RuleForm.testLink(link, matches: regex, removingTrackingParameters: false))
        XCTAssertFalse(RuleForm.testLink(link, matches: try Regex("utm_source").ignoresCase(), removingTrackingParameters: true))
        XCTAssertTrue(RuleForm.testLink("not a link utm_source", matches: try Regex("utm_source").ignoresCase(), removingTrackingParameters: true))
    }

    func testLeavesLinksThatAreNotHTTPAlone() {
        for link in ["mailto:a@example.com?utm_source=x", "ftp://example.com/?utm_source=x", "linkyard://open?utm_source=x"] {
            XCTAssertEqual(removing(link), link)
        }
    }
}

final class TrackingParametersRoutingTests: XCTestCase {
    private final class RecordingAppDelegate: AppDelegate {
        private(set) var opened: [String] = []

        override func open(_ urls: [URL], with rule: Rule, activates: Bool) {
            opened += urls.map { "rule: \($0.absoluteString)" }
        }

        override func showPicker(urls: [URL], isPreview: Bool) {
            opened += urls.map { "picker: \($0.absoluteString)" }
        }
    }

    private static var neverReleased: [AppDelegate] = []
    private let suite = "linkyard-tests-\(UUID().uuidString)"
    private let safari = URL(fileURLWithPath: "/Applications/Safari.app")

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func open(_ link: String, removingTrackingParameters: Bool, rules: [Rule] = []) throws -> [String] {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(removingTrackingParameters, forKey: "removeTrackingParameters")
        defaults.set(rules.rawValue, forKey: "rules")
        let delegate = RecordingAppDelegate(defaults: defaults)
        Self.neverReleased.append(delegate)
        delegate.application(NSApplication.shared, open: [try XCTUnwrap(URL(string: link))])
        return delegate.opened
    }

    func testThePickerGetsTheCleanLinkWhenTheSettingIsOn() throws {
        XCTAssertEqual(
            try open("https://example.com/?a=1&utm_source=x&fbclid=y#top", removingTrackingParameters: true),
            ["picker: https://example.com/?a=1#top"]
        )
    }

    func testLinksPassThroughUnchangedWhenTheSettingIsOff() throws {
        XCTAssertEqual(
            try open("https://example.com/?a=1&utm_source=x&fbclid=y#top", removingTrackingParameters: false),
            ["picker: https://example.com/?a=1&utm_source=x&fbclid=y#top"]
        )
    }

    func testRulesSeeTheCleanLink() throws {
        let rules = [Rule(regex: #"^https://example\.org/clean-rule\?a=1$"#, app: safari)]
        let link = "https://example.org/clean-rule?a=1&utm_source=x&gclid=z"

        XCTAssertEqual(try open(link, removingTrackingParameters: true, rules: rules), ["rule: https://example.org/clean-rule?a=1"])
        XCTAssertEqual(try open(link, removingTrackingParameters: false, rules: rules), ["picker: \(link)"])
    }

    func testAWrappedLinkIsCleanedAfterItIsUnwrapped() throws {
        let wrapped = Data("https://example.com/?utm_medium=email&a=1".utf8).base64EncodedString()
        var components = URLComponents(string: "linkyard://open")!
        components.queryItems = [URLQueryItem(name: "url", value: wrapped)]

        XCTAssertEqual(
            try open(components.url!.absoluteString, removingTrackingParameters: true),
            ["picker: https://example.com/?a=1"]
        )
    }
}

final class RecentLinksTests: XCTestCase {
    private func link(_ path: String) -> URL {
        URL(string: "https://example.com/\(path)")!
    }

    func testKeepsLinksNewestFirst() {
        let recent = RecentLinks()
        recent.record([link("a")])
        recent.record([link("b")])

        XCTAssertEqual(recent.urls, [link("b"), link("a")])
    }

    func testKeepsOnlyTheLastFiveLinks() {
        let recent = RecentLinks()
        for number in 1...7 {
            recent.record([link("\(number)")])
        }

        XCTAssertEqual(recent.urls, [link("7"), link("6"), link("5"), link("4"), link("3")])
    }

    func testALinkThatArrivesAgainMovesToTheTopInsteadOfAppearingTwice() {
        let recent = RecentLinks()
        recent.record([link("a")])
        recent.record([link("b")])
        recent.record([link("c")])
        recent.record([link("a")])

        XCTAssertEqual(recent.urls, [link("a"), link("c"), link("b")])
    }

    func testLinksThatArriveTogetherAreAllKeptWithTheLastOnTop() {
        let recent = RecentLinks()
        recent.record([link("a"), link("b")])

        XCTAssertEqual(recent.urls, [link("b"), link("a")])
    }

    func testMenuTitlesAreTheHostAndPath() {
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://github.com/acme/site?tab=readme#install")!), "github.com/acme/site")
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://example.com/")!), "example.com")
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://example.com/a%20b")!), "example.com/a b")
        XCTAssertEqual(RecentLinksMenu.title(for: URL(fileURLWithPath: "/tmp/page.html")), "/tmp/page.html")
    }

    func testMenuTitlesDecodeTheHostLikeThePath() {
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://%E4%BE%8B%E3%81%88.jp/page")!), "例え.jp/page")
    }

    func testMenuTitlesLeaveOutControlAndTextDirectionCharacters() {
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://evil.example/%E2%80%AEmoc.elgoog/")!), "evil.example/moc.elgoog/")
        XCTAssertEqual(RecentLinksMenu.title(for: URL(string: "https://example.com/one%0Atwo")!), "example.com/onetwo")
    }

    func testLongMenuTitlesAreShortenedInTheMiddle() {
        let token = String(repeating: "x", count: 200)
        let title = RecentLinksMenu.title(for: URL(string: "https://auth.northwind.example/magic/\(token)/done")!)

        XCTAssertEqual(title.count, 60)
        XCTAssertTrue(title.hasPrefix("auth.northwind.example/magic/"))
        XCTAssertTrue(title.hasSuffix("xxx/done"))
        XCTAssertTrue(title.contains("…"))
    }
}

private final class PickerRecordingAppDelegate: AppDelegate {
    var pickerRequests: [(urls: [URL], isPreview: Bool)] = []
    var ruleOpens: [[URL]] = []

    override func open(_ urls: [URL], with rule: Rule, activates: Bool) {
        ruleOpens.append(urls)
    }

    override func showPicker(urls: [URL], isPreview: Bool) {
        pickerRequests.append((urls, isPreview))
    }

    override func isCommandKeyPressed() -> Bool {
        false
    }
}

final class RecentLinksMenuTests: XCTestCase {
    private static var delegatesNeverReleased: [AppDelegate] = []

    private let suite = "linkyard-tests-\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var delegate: PickerRecordingAppDelegate!
    private var pickerRequests: [(urls: [URL], isPreview: Bool)] { delegate.pickerRequests }

    private let ruled = URL(string: "https://northwind.example/sign-in?token=abc")!
    private let docs = URL(string: "https://example.com/docs")!
    private let callback = URL(string: "https://acme.example/login/callback?code=123")!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set([Rule(regex: "northwind\\.example", app: URL(fileURLWithPath: "/Applications/Safari.app"))].rawValue, forKey: "rules")
        delegate = PickerRecordingAppDelegate(defaults: defaults)
        Self.delegatesNeverReleased.append(delegate)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func wrapped(_ url: URL) -> URL {
        URL(string: "linkyard://open?url=\(Data(url.absoluteString.utf8).base64EncodedString())")!
    }

    private func recentLinksMenu() throws -> NSMenu {
        let item = delegate.recentLinksMenu.makeItem()
        XCTAssertEqual(item.title, "Recent Links")
        let menu = try XCTUnwrap(item.submenu)
        try XCTUnwrap(menu.delegate).menuNeedsUpdate?(menu)
        return menu
    }

    func testLinksFromTheLinkPathCanBeOpenedAgainFromTheMenuWithoutRules() throws {
        delegate.application(NSApp, open: [ruled])
        delegate.application(NSApp, open: [docs])
        delegate.application(NSApp, open: [wrapped(callback)])
        XCTAssertEqual(pickerRequests.map(\.urls), [[docs], [callback]])
        XCTAssertEqual(delegate.ruleOpens, [[ruled]])

        let menu = try recentLinksMenu()
        XCTAssertEqual(menu.items.map(\.title), ["acme.example/login/callback", "example.com/docs", "northwind.example/sign-in"])
        XCTAssertEqual(menu.items.map(\.toolTip), [callback, docs, ruled].map(\.absoluteString))
        XCTAssertTrue(menu.items.allSatisfy(\.isEnabled))

        menu.performActionForItem(at: 2)
        XCTAssertEqual(pickerRequests.last?.urls, [ruled])
        XCTAssertEqual(pickerRequests.last?.isPreview, false)
        XCTAssertEqual(delegate.recentLinks.urls, [callback, docs, ruled])
    }

    func testTheMenuSaysSoBeforeAnyLinkArrives() throws {
        let menu = try recentLinksMenu()

        XCTAssertEqual(menu.items.map(\.title), ["No Recent Links"])
        XCTAssertFalse(menu.items[0].isEnabled)
    }

    func testTheMenuIsRebuiltWhenItOpens() throws {
        let menu = try recentLinksMenu()
        delegate.application(NSApp, open: [docs])
        menu.delegate?.menuNeedsUpdate?(menu)

        XCTAssertEqual(menu.items.map(\.title), ["example.com/docs"])
    }

    func testAWrappedLinkThatCannotBeDecodedIsNotRecorded() {
        delegate.application(NSApp, open: [URL(string: "linkyard://open?url=not-base64")!])

        XCTAssertEqual(delegate.recentLinks.urls, [])
        XCTAssertEqual(pickerRequests.count, 0)
    }

    func testALinkIsRememberedAsTheRulesSawItWithoutTrackingParameters() throws {
        defaults.set(true, forKey: TrackingParameters.settingKey)
        delegate.application(NSApp, open: [try XCTUnwrap(URL(string: "https://example.com/docs?utm_source=mail"))])

        XCTAssertEqual(delegate.recentLinks.urls, [docs])
    }

    func testThePickerPreviewInSettingsIsNotRecorded() {
        delegate.previewPicker()

        XCTAssertEqual(pickerRequests.map(\.isPreview), [true])
        XCTAssertEqual(delegate.recentLinks.urls, [])
    }

    func testTheLinkPathStaysFast() {
        let rules = (1...20).map { Rule(regex: "client\($0)\\.example", app: URL(fileURLWithPath: "/nonexistent/Browser.app")) }
        defaults.set(rules.rawValue, forKey: "rules")
        let links = (1...500).map { URL(string: "https://example.com/page/\($0)")! }

        let start = DispatchTime.now().uptimeNanoseconds
        for link in links {
            delegate.application(NSApp, open: [link])
        }
        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(links.count) / 1_000_000

        print("Link path: \(String(format: "%.4f", milliseconds)) ms per link: unwrap, recording and 20 rules, with the picker stubbed")
        XCTAssertEqual(pickerRequests.count, links.count)
        XCTAssertLessThan(milliseconds, 50)
    }
}

final class SettingsFolderSyncTests: XCTestCase {
    private typealias Mac = (defaults: UserDefaults, domain: String)

    private var folder: URL!
    private var macs: [Mac] = []
    private var syncs: [SettingsFolderSync] = []

    private var file: URL { folder.appendingPathComponent(SettingsFile.name) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("linkyard-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Linkyard", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        syncs.forEach { $0.stop() }
        macs.forEach { $0.defaults.removePersistentDomain(forName: $0.domain) }
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func makeMac(rules: String? = nil) throws -> Mac {
        let domain = "linkyard-tests-\(UUID().uuidString)"
        let mac: Mac = (try XCTUnwrap(UserDefaults(suiteName: domain)), domain)
        mac.defaults.set(rules, forKey: "rules")
        macs.append(mac)
        return mac
    }

    private func makeSync(_ mac: Mac) -> SettingsFolderSync {
        let sync = SettingsFolderSync(defaults: mac.defaults, domain: mac.domain, writeDelay: 0.2)
        syncs.append(sync)
        return sync
    }

    private func syncWithEmptyFolder(rules: String = "[]") throws -> (UserDefaults, SettingsFolderSync) {
        let mac = try makeMac(rules: rules)
        let sync = makeSync(mac)
        sync.choose(folder)
        waitUntil { sync.writeCount == 1 }
        return (mac.defaults, sync)
    }

    private func fileSettings() -> [String: Any]? {
        try? SettingsFile.read(from: file)
    }

    private func writeFile(_ settings: [String: Any], atomically: Bool = true) throws {
        try SettingsFile.encoded(settings).write(to: file, options: atomically ? .atomic : [])
    }

    private func writeFile(from mac: Mac) throws {
        try writeFile(SettingsFile.exported(from: mac.defaults, domain: mac.domain))
    }

    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    }

    func testChoosingAnEmptyFolderWritesTheSettingsThere() throws {
        let (defaults, sync) = try syncWithEmptyFolder(rules: #"[{"regex":"acme.com"}]"#)

        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
        XCTAssertEqual(sync.folder, folder)
        XCTAssertEqual(defaults.string(forKey: SettingsFolderSync.folderKey), folder.path)
        settle()
        XCTAssertEqual(sync.writeCount, 1)
    }

    func testEachMacKeepsItsOwnArcSpaces() throws {
        let otherMac = try makeMac(rules: #"[{"regex":"northwind.com"}]"#)
        otherMac.defaults.set(#"[{"directoryName":"Northwind"}]"#, forKey: "arcProfiles")
        try writeFile(from: otherMac)
        let mac = try makeMac(rules: #"[{"regex":"acme.com"}]"#)
        mac.defaults.set(#"[{"directoryName":"Acme"}]"#, forKey: "arcProfiles")
        let sync = makeSync(mac)

        sync.choose(folder)
        waitUntil { mac.defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        XCTAssertEqual(mac.defaults.string(forKey: "arcProfiles"), #"[{"directoryName":"Acme"}]"#)

        mac.defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        waitUntil { fileSettings()?["rules"] as? String == #"[{"regex":"acme.com"}]"# }
        XCTAssertNil(fileSettings()?["arcProfiles"])
    }

    func testChoosingAFolderThatHasTheFileLoadsIt() throws {
        let otherMac = try makeMac(rules: #"[{"regex":"northwind.com"}]"#)
        otherMac.defaults.set(false, forKey: "apps_atTop")
        try writeFile(from: otherMac)
        let mac = try makeMac(rules: #"[{"regex":"acme.com"}]"#)
        mac.defaults.set("glow", forKey: "prompt_animation")
        let sync = makeSync(mac)

        sync.choose(folder)
        waitUntil { mac.defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        XCTAssertEqual(mac.defaults.object(forKey: "apps_atTop") as? Bool, false)
        XCTAssertNil(mac.defaults.object(forKey: "prompt_animation"))
        settle()
        XCTAssertEqual(sync.writeCount, 0)
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"northwind.com"}]"#)
    }

    func testSettingsChangesAreWrittenOnceTheyStopComing() throws {
        let (defaults, sync) = try syncWithEmptyFolder()

        defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        defaults.set(true, forKey: "copy_closeAfterCopy")
        defaults.set("fade", forKey: "prompt_animation")
        XCTAssertEqual(sync.writeCount, 1)
        waitUntil { sync.writeCount == 2 }
        settle()
        XCTAssertEqual(sync.writeCount, 2)
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
        XCTAssertEqual(fileSettings()?["copy_closeAfterCopy"] as? Bool, true)
        XCTAssertEqual(fileSettings()?["prompt_animation"] as? String, "fade")
    }

    func testAFileSwappedInThenRewrittenInPlaceIsAppliedWithoutBeingWrittenBack() throws {
        let (defaults, sync) = try syncWithEmptyFolder()

        var settings = try XCTUnwrap(fileSettings())
        settings["rules"] = #"[{"regex":"northwind.com"}]"#
        try writeFile(settings)
        waitUntil { defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        settle()

        let swappedIn = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        settings["rules"] = #"[{"regex":"acme.com"}]"#
        try writeFile(settings, atomically: false)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int, swappedIn)
        waitUntil { defaults.string(forKey: "rules") == #"[{"regex":"acme.com"}]"# }
        settle()
        XCTAssertEqual(sync.writeCount, 1)
    }

    func testTheFolderStaysOnThisMac() throws {
        let (defaults, _) = try syncWithEmptyFolder()
        XCTAssertNil(fileSettings()?[SettingsFolderSync.folderKey])

        defaults.set("1.3.2", forKey: AccessibilityPermission.promptedKey)
        try writeFile([
            SettingsFolderSync.folderKey: "/Volumes/Northwind",
            AccessibilityPermission.promptedKey: "1.4.0",
            "rules": #"[{"regex":"northwind.com"}]"#,
        ])
        waitUntil { defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        XCTAssertEqual(defaults.string(forKey: SettingsFolderSync.folderKey), folder.path)
        XCTAssertEqual(defaults.string(forKey: AccessibilityPermission.promptedKey), "1.3.2")

        GeneralTab.resetSettings(in: defaults)
        XCTAssertEqual(defaults.string(forKey: SettingsFolderSync.folderKey), folder.path)
    }

    func testStopEndsTheSyncBothWays() throws {
        let (defaults, sync) = try syncWithEmptyFolder()

        sync.stop()
        XCTAssertNil(sync.folder)
        XCTAssertNil(defaults.object(forKey: SettingsFolderSync.folderKey))
        try writeFile(["rules": #"[{"regex":"northwind.com"}]"#])
        defaults.set(true, forKey: "apps_atTop")
        settle()
        XCTAssertEqual(defaults.string(forKey: "rules"), "[]")
        XCTAssertNil(fileSettings()?["apps_atTop"])
        XCTAssertEqual(sync.writeCount, 1)
    }

    func testAtLaunchTheFileWins() throws {
        try writeFile(from: try makeMac(rules: #"[{"regex":"northwind.com"}]"#))
        let mac = try makeMac(rules: #"[{"regex":"acme.com"}]"#)
        mac.defaults.set(folder.path, forKey: SettingsFolderSync.folderKey)
        let sync = makeSync(mac)

        sync.resume()
        XCTAssertEqual(sync.folder?.path, folder.path)
        waitUntil { mac.defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        settle()
        XCTAssertEqual(sync.writeCount, 0)
    }

    func testARuleAddedOnOneMacReachesTheOtherThroughTheFile() throws {
        let personal = try makeMac(rules: #"[{"regex":"acme.com"}]"#)
        personal.defaults.set(false, forKey: "apps_atTop")
        let work = try makeMac(rules: "[]")
        let personalSync = makeSync(personal)
        let workSync = makeSync(work)

        personalSync.choose(folder)
        waitUntil { personalSync.writeCount == 1 }
        workSync.choose(folder)
        waitUntil { work.defaults.string(forKey: "rules") == #"[{"regex":"acme.com"}]"# }

        personal.defaults.set(#"[{"regex":"acme.com"},{"regex":"northwind.com"}]"#, forKey: "rules")
        waitUntil { work.defaults.string(forKey: "rules") == #"[{"regex":"acme.com"},{"regex":"northwind.com"}]"# }
        settle()
        XCTAssertEqual(work.defaults.object(forKey: "apps_atTop") as? Bool, false)
        XCTAssertEqual(personalSync.writeCount, 2)
        XCTAssertEqual(workSync.writeCount, 0)
        XCTAssertEqual(work.defaults.string(forKey: SettingsFolderSync.folderKey), folder.path)
    }

    func testAChangeWaitingToBeWrittenSurvivesAnotherFileChangingInTheFolder() throws {
        let (defaults, sync) = try syncWithEmptyFolder()

        defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        try Data("Northwind".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        waitUntil { sync.writeCount == 2 }
        settle()
        XCTAssertEqual(defaults.string(forKey: "rules"), #"[{"regex":"acme.com"}]"#)
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
    }

    func testAChangeMadeJustBeforeQuittingSurvivesTheNextLaunch() throws {
        let mac = try makeMac(rules: "[]")
        var sync: SettingsFolderSync? = SettingsFolderSync(defaults: mac.defaults, domain: mac.domain, writeDelay: 0.2)
        sync?.choose(folder)
        waitUntil { sync?.writeCount == 1 }

        mac.defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        sync?.writePendingChanges()
        sync = nil
        let relaunched = makeSync(mac)
        relaunched.resume()
        settle()
        XCTAssertEqual(mac.defaults.string(forKey: "rules"), #"[{"regex":"acme.com"}]"#)
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
    }

    func testMacOSSettingsInAnOldExportStayOutOfLinkyard() throws {
        let mac = try makeMac(rules: "[]")
        try writeFile(["rules": #"[{"regex":"northwind.com"}]"#, "KeyRepeat": 2, "InitialKeyRepeat": 15, "NavPanelFileListModeForOpenMode": 1])
        let sync = makeSync(mac)

        sync.choose(folder)
        waitUntil { mac.defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }
        settle()
        let domain = mac.defaults.persistentDomain(forName: mac.domain) ?? [:]
        XCTAssertNil(domain["KeyRepeat"])
        XCTAssertNil(domain["InitialKeyRepeat"])
        XCTAssertNil(domain["NavPanelFileListModeForOpenMode"])
        XCTAssertNil(fileSettings()?["KeyRepeat"])
    }

    func testAFolderThatAppearsAfterLaunchIsPickedUp() throws {
        let later = folder.deletingLastPathComponent().appendingPathComponent("Later", isDirectory: true)
        let mac = try makeMac(rules: #"[{"regex":"acme.com"}]"#)
        mac.defaults.set(later.path, forKey: SettingsFolderSync.folderKey)
        let sync = makeSync(mac)
        sync.resume()
        settle()

        try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)
        let otherMac = try makeMac(rules: #"[{"regex":"northwind.com"}]"#)
        try SettingsFile.encoded(SettingsFile.exported(from: otherMac.defaults, domain: otherMac.domain))
            .write(to: later.appendingPathComponent(SettingsFile.name), options: .atomic)
        mac.defaults.set(true, forKey: "apps_atTop")
        waitUntil { mac.defaults.string(forKey: "rules") == #"[{"regex":"northwind.com"}]"# }

        try SettingsFile.encoded(["rules": "[]"]).write(to: later.appendingPathComponent(SettingsFile.name), options: .atomic)
        waitUntil { mac.defaults.string(forKey: "rules") == "[]" }
    }

    func testAFileThatIsNotJSONIsLeftAloneUntilTheSettingsChange() throws {
        try Data("Northwind".utf8).write(to: file)
        let mac = try makeMac(rules: "[]")
        let sync = makeSync(mac)

        sync.choose(folder)
        settle()
        XCTAssertEqual(mac.defaults.string(forKey: "rules"), "[]")
        XCTAssertEqual(try String(contentsOf: file), "Northwind")

        mac.defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        waitUntil { sync.writeCount == 1 }
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
    }

    func testADeletedFileIsWrittenAgainOnTheNextChange() throws {
        let (defaults, sync) = try syncWithEmptyFolder()

        try FileManager.default.removeItem(at: file)
        settle()
        XCTAssertEqual(defaults.string(forKey: "rules"), "[]")
        defaults.set(#"[{"regex":"acme.com"}]"#, forKey: "rules")
        waitUntil { sync.writeCount == 2 }
        XCTAssertEqual(fileSettings()?["rules"] as? String, #"[{"regex":"acme.com"}]"#)
    }

    func testTheGeneralRowRendersWithAndWithoutAFolder() throws {
        let sync = makeSync(try makeMac())
        let output = ProcessInfo.processInfo.environment["LINKYARD_SCREENSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        }

        for state in ["no-folder", "folder"] {
            if state == "folder" {
                sync.choose(folder)
                waitUntil { sync.writeCount == 1 }
            }
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: Form { Section { SettingsFolderRow(sync: sync) } }.formStyle(.grouped))
                host.frame = NSRect(x: 0, y: 0, width: 620, height: 120)
                host.appearance = NSAppearance(named: appearance)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)

                let colors = Set((0..<bitmap.pixelsHigh).lazy.flatMap { y in
                    stride(from: 0, to: bitmap.pixelsWide, by: 4).map { x in bitmap.colorAt(x: x, y: y)?.description ?? "" }
                })
                XCTAssertGreaterThan(colors.count, 8, "\(state) \(name) rendered blank")
                if let output {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: output.appendingPathComponent("settings-folder-\(state)-\(name).png"))
                }
            }
        }
    }

    func testLaunchWorkOnTheMainThreadIsSmall() throws {
        let otherMac = try makeMac(rules: "[" + Array(repeating: #"{"regex":"northwind.com","app":"file:///Applications/Zen.app/"}"#, count: 40).joined(separator: ",") + "]")
        try writeFile(from: otherMac)
        let mac = try makeMac()
        mac.defaults.set(folder.path, forKey: SettingsFolderSync.folderKey)
        let sync = makeSync(mac)

        let resumeStart = CFAbsoluteTimeGetCurrent()
        sync.resume()
        let resumeTime = (CFAbsoluteTimeGetCurrent() - resumeStart) * 1000
        waitUntil { mac.defaults.string(forKey: "rules") != nil }

        let settings = try SettingsFile.read(from: file)
        mac.defaults.removeObject(forKey: "rules")
        let applyStart = CFAbsoluteTimeGetCurrent()
        SettingsFile.replace(with: settings, in: mac.defaults, domain: mac.domain)
        let applyTime = (CFAbsoluteTimeGetCurrent() - applyStart) * 1000
        print(String(format: "Settings folder at launch: resume %.2f ms, apply %.2f ms", resumeTime, applyTime))
        XCTAssertLessThan(resumeTime, 5)
        XCTAssertLessThan(applyTime, 20)
    }
}
