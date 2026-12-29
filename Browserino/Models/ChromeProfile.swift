//
//  ChromeProfile.swift
//  Browserino
//

import AppKit
import Foundation
import SwiftUI
import SQLite3

struct ChromeProfile: Codable, Hashable {
    var directoryName: String
    var displayName: String
    var isHidden: Bool = false
    var arcSpaceID: String? = nil
    var iconPath: String? = nil

    var selectionID: String {
        arcSpaceID ?? directoryName
    }

    /// Rules saved before Arc spaces were keyed by ID still name the profile folder.
    func matches(_ selection: String) -> Bool {
        selectionID == selection || directoryName == selection
    }
}

enum ProfileSourceKind {
    case firefox
    case native
    case ardia
    case chromium
    case arc
    /// Dia refuses `--profile-directory`, so its profiles are opened by name with AppleScript.
    case dia
    case zenContainers
}

struct ChromiumProfileSource: Hashable {
    let bundleID: String
    let displayName: String
    let localStatePath: String
    let profileLabel: String
    let kind: ProfileSourceKind

    var detectsArcSpaces: Bool { kind == .arc }
    var usesAppleEvents: Bool { kind == .arc || kind == .dia || kind == .ardia }
    var profileNoun: String { String(profileLabel.dropLast()) }
}

class ChromiumProfileUtil {
    static let chromeBundleID = "com.google.Chrome"
    static let arcBundleID = "company.thebrowser.Browser"
    static let diaBundleID = "company.thebrowser.dia"
    static let zenBundleID = "app.zen-browser.zen"
    static let ardiaBundleID = "com.ardia.browser"
    static let heliumBundleID = "net.imput.helium"

    static let chromeSource = ChromiumProfileSource(
        bundleID: chromeBundleID,
        displayName: "Google Chrome",
        localStatePath: "~/Library/Application Support/Google/Chrome/Local State",
        profileLabel: "profiles",
        kind: .chromium
    )

    static let arcSource = ChromiumProfileSource(
        bundleID: arcBundleID,
        displayName: "Arc",
        localStatePath: "~/Library/Application Support/Arc/User Data/Local State",
        profileLabel: "spaces",
        kind: .arc
    )

    static let diaSource = ChromiumProfileSource(
        bundleID: diaBundleID,
        displayName: "Dia",
        localStatePath: "~/Library/Application Support/Dia/User Data/Local State",
        profileLabel: "profiles",
        kind: .dia
    )

    static let zenSource = ChromiumProfileSource(
        bundleID: zenBundleID,
        displayName: "Zen",
        localStatePath: "~/Library/Application Support/zen",
        profileLabel: "containers",
        kind: .zenContainers
    )

    static let heliumSource = ChromiumProfileSource(
        bundleID: heliumBundleID,
        displayName: "Helium",
        localStatePath: "~/Library/Application Support/net.imput.helium/Local State",
        profileLabel: "profiles",
        kind: .chromium
    )

    static let ardiaSource = ChromiumProfileSource(
        bundleID: ardiaBundleID,
        displayName: "Ardia",
        localStatePath: "~/Library/Application Support/com.ardia.browser/session.json",
        profileLabel: "profiles",
        kind: .ardia
    )

    static let firefoxSource = ChromiumProfileSource(
        bundleID: "org.mozilla.firefox", displayName: "Firefox",
        localStatePath: "~/Library/Application Support/Firefox", profileLabel: "profiles", kind: .firefox
    )

    static let nativeSources = [
        ChromiumProfileSource(bundleID: "com.apple.Safari", displayName: "Safari",
                              localStatePath: "~/Library/Containers/com.apple.Safari/Data/Library/Safari/SafariTabs.db",
                              profileLabel: "profiles", kind: .native),
        ChromiumProfileSource(bundleID: "com.officecommun.search", displayName: "Search",
                              localStatePath: "~/Library/Application Support/Search/spaces.json",
                              profileLabel: "spaces", kind: .native),
    ]

    private static func chromium(_ id: String, _ name: String, _ folder: String) -> ChromiumProfileSource {
        ChromiumProfileSource(bundleID: id, displayName: name,
                              localStatePath: "~/Library/Application Support/\(folder)/Local State",
                              profileLabel: "profiles", kind: .chromium)
    }

    private static let additionalSources = [
        firefoxSource,
        chromium("com.brave.Browser", "Brave", "BraveSoftware/Brave-Browser"),
        chromium("com.brave.Browser.beta", "Brave Beta", "BraveSoftware/Brave-Browser-Beta"),
        chromium("com.brave.Browser.nightly", "Brave Nightly", "BraveSoftware/Brave-Browser-Nightly"),
        chromium("com.vivaldi.Vivaldi", "Vivaldi", "Vivaldi"),
        chromium("com.microsoft.edgemac", "Microsoft Edge", "Microsoft Edge"),
        chromium("com.microsoft.edgemac.Beta", "Microsoft Edge Beta", "Microsoft Edge Beta"),
        chromium("com.microsoft.edgemac.Dev", "Microsoft Edge Dev", "Microsoft Edge Dev"),
        chromium("com.microsoft.edgemac.Canary", "Microsoft Edge Canary", "Microsoft Edge Canary"),
        chromium("com.google.Chrome.beta", "Google Chrome Beta", "Google/Chrome Beta"),
        chromium("com.google.Chrome.dev", "Google Chrome Dev", "Google/Chrome Dev"),
        chromium("com.google.Chrome.canary", "Google Chrome Canary", "Google/Chrome Canary"),
        chromium("org.chromium.Chromium", "Chromium", "Chromium"),
        chromium("ai.perplexity.comet", "Comet", "Comet"),
    ]

    static let profileSources = [chromeSource, arcSource, diaSource, zenSource, heliumSource, ardiaSource] + additionalSources
    static let sources = profileSources + nativeSources

    /// Only probe conventional Chromium layouts for browsers that ship a browser framework.
    static func additionalSource(
        for app: URL,
        support: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    ) -> ChromiumProfileSource? {
        guard let id = Bundle(url: app)?.bundleIdentifier, !id.isEmpty, !id.contains("/"), source(for: id) == nil,
              let frameworks = try? FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent("Contents/Frameworks").path),
              frameworks.contains(where: { $0.hasSuffix(" Framework.framework") && $0 != "Electron Framework.framework" })
        else { return nil }

        let name = app.deletingPathExtension().lastPathComponent
        guard !name.isEmpty, name != "..", id != ".." else { return nil }
        for folder in [name, id, "\(name)/User Data", "\(id)/User Data"] {
            let candidate = ChromiumProfileSource(bundleID: id, displayName: name,
                                                  localStatePath: support.appendingPathComponent(folder + "/Local State").path,
                                                  profileLabel: "profiles", kind: .chromium)
            if !localStateProfiles(for: candidate).isEmpty { return candidate }
        }
        return nil
    }

    /// Each browser in `browsers` that Linkyard opens links in through Apple Events, once.
    static func appleEventsBrowsers(in browsers: [URL]) -> [(app: URL, source: ChromiumProfileSource)] {
        var seen: Set<String> = []
        return browsers.compactMap { app in
            guard let source = source(for: Bundle(url: app)?.bundleIdentifier), source.usesAppleEvents, seen.insert(source.bundleID).inserted else {
                return nil
            }
            return (app, source)
        }
    }

    static func source(for bundleID: String?) -> ChromiumProfileSource? {
        guard let bundleID else {
            return nil
        }

        return sources.first { $0.bundleID == bundleID }
    }

    static func appURL(for source: ChromiumProfileSource) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID)
    }

    static func detectProfiles(for source: ChromiumProfileSource) -> [ChromeProfile] {
        switch source.kind {
        case .native:
            return nativeProfiles(for: source)
        case .firefox:
            return firefoxProfiles(for: source)
        case .ardia:
            return detectArdiaProfiles(source: source)
        case .arc:
            let spaces = detectArcSpaces()
            if !spaces.isEmpty {
                return spaces
            }
        case .dia:
            return detectDiaProfiles(source: source)
        case .zenContainers:
            return detectZenContainers(source: source)
        case .chromium:
            break
        }

        return localStateProfiles(for: source)
    }

    private static func detectArdiaProfiles(source: ChromiumProfileSource) -> [ChromeProfile] {
        struct Session: Decodable {
            struct Profile: Decodable { let name: String }
            let profiles: [String: Profile]
            let profileOrder: [String]
        }
        let path = (source.localStatePath as NSString).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: path),
              let session = try? JSONDecoder().decode(Session.self, from: data) else { return [] }
        var seen: Set<String> = []
        return session.profileOrder.compactMap { id in
            guard !id.isEmpty, seen.insert(id).inserted, let profile = session.profiles[id], !profile.name.isEmpty else { return nil }
            return ChromeProfile(directoryName: id, displayName: profile.name)
        }
    }

    private static func nativeProfiles(for source: ChromiumProfileSource) -> [ChromeProfile] {
        let file = URL(fileURLWithPath: (source.localStatePath as NSString).expandingTildeInPath)
        if source.bundleID == "com.apple.Safari" {
            return databaseProfiles(file, query: """
                SELECT external_uuid, CASE WHEN title = '' AND external_uuid = 'DefaultProfile' THEN 'Default' ELSE title END
                FROM bookmarks WHERE type = 1 AND subtype = 2
                """)
        }
        struct Space: Decodable { let id: String, name: String }
        guard let data = try? Data(contentsOf: file),
              let spaces = try? JSONDecoder().decode([Space].self, from: data) else { return [] }
        return spaces.map { ChromeProfile(directoryName: $0.id, displayName: $0.name) }
    }

    private static func databaseProfiles(_ file: URL, query: String) -> [ChromeProfile] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        var profiles: [ChromeProfile] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0), let name = sqlite3_column_text(statement, 1) else { continue }
            profiles.append(ChromeProfile(directoryName: String(cString: id), displayName: String(cString: name)))
        }
        return profiles
    }

    static func profileArguments(for selection: String, source: ChromiumProfileSource) -> [String]? {
        if source.kind == .chromium {
            return ["--profile-directory=\(selection)"]
        }
        guard source.kind == .firefox else { return nil }
        // A rule imported from a settings file must not supply an arbitrary profile folder.
        guard firefoxProfiles(for: source).contains(where: { $0.selectionID == selection }) else { return nil }
        let root = URL(fileURLWithPath: (source.localStatePath as NSString).expandingTildeInPath)
        return ["--profile", URL(fileURLWithPath: selection, relativeTo: root).path]
    }

    private static func firefoxProfiles(for source: ChromiumProfileSource) -> [ChromeProfile] {
        let root = URL(fileURLWithPath: (source.localStatePath as NSString).expandingTildeInPath)
        guard let ini = try? String(contentsOf: root.appendingPathComponent("profiles.ini"), encoding: .utf8) else { return [] }
        var profiles: [String: String] = [:]
        var groups: Set<String> = []
        var section: [String: String] = [:]
        var isProfile = false
        for line in ini.components(separatedBy: .newlines) + ["[End]"] {
            if line.hasPrefix("[") {
                if isProfile, let path = section["Path"], let name = section["Name"] {
                    profiles[path] = name
                    if let group = section["StoreID"], !group.contains("/") { groups.insert(group) }
                }
                isProfile = line.hasPrefix("[Profile")
                section = [:]
            } else if isProfile, let split = line.firstIndex(of: "=") {
                section[String(line[..<split])] = String(line[line.index(after: split)...])
            }
        }

        // A selectable profile group has one entry in profiles.ini, with all its names in SQLite.
        for group in groups {
            let file = root.appendingPathComponent("Profile Groups/\(group).sqlite")
            for profile in databaseProfiles(file, query: "SELECT path, name FROM Profiles") {
                profiles[profile.directoryName] = profile.displayName
            }
        }

        return profiles.keys.sorted().compactMap { path in
            var directory: ObjCBool = false
            guard !path.isEmpty, let name = profiles[path], !name.isEmpty,
                  FileManager.default.fileExists(atPath: URL(fileURLWithPath: path, relativeTo: root).path, isDirectory: &directory),
                  directory.boolValue else { return nil }
            return ChromeProfile(directoryName: path, displayName: name)
        }
    }

    private static func localStateProfiles(for source: ChromiumProfileSource) -> [ChromeProfile] {
        let localStatePath = NSString(string: source.localStatePath)
            .expandingTildeInPath

        guard let data = FileManager.default.contents(atPath: localStatePath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profileInfo = json["profile"] as? [String: Any],
              let infoCache = profileInfo["info_cache"] as? [String: Any]
        else {
            return []
        }

        return infoCache.compactMap { (dirName, value) in
            guard let profileDict = value as? [String: Any],
                  let name = profileDict["name"] as? String
            else {
                return nil
            }

            return ChromeProfile(
                directoryName: dirName,
                displayName: name
            )
        }
        .sorted { $0.directoryName < $1.directoryName }
    }

    private static func detectDiaProfiles(source: ChromiumProfileSource) -> [ChromeProfile] {
        // `name of every profile of front window`; it fails when Dia has no window.
        if !NSRunningApplication.runningApplications(withBundleIdentifier: diaBundleID).isEmpty,
           let reply = try? AppleEvents.send("core", "getd", to: diaBundleID, [
               "----": AppleEvents.property("pnam", of: AppleEvents.every("DiaP", of: AppleEvents.element("cwin", at: 1))),
           ]),
           let list = reply.paramDescriptor(forKeyword: keyDirectObject) {
            let names = (0..<list.numberOfItems).compactMap { list.atIndex($0 + 1)?.stringValue }
            if !names.isEmpty {
                return names.map { ChromeProfile(directoryName: $0, displayName: $0) }
            }
        }

        // Dia shows its Default profile as "Personal" whatever name Local State still has.
        return localStateProfiles(for: source).map { profile in
            let name = profile.directoryName == "Default" ? "Personal" : profile.displayName
            return ChromeProfile(directoryName: name, displayName: name)
        }
    }

    private static func detectZenContainers(source: ChromiumProfileSource) -> [ChromeProfile] {
        let root = NSString(string: source.localStatePath).expandingTildeInPath
        guard let installs = try? String(contentsOfFile: "\(root)/installs.ini", encoding: .utf8),
              let profilePath = installs.split(separator: "\n")
                .first(where: { $0.hasPrefix("Default=") })?
                .dropFirst("Default=".count),
              let data = FileManager.default.contents(atPath: "\(root)/\(profilePath)/containers.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let identities = json["identities"] as? [[String: Any]]
        else {
            return []
        }

        return identities.compactMap { identity in
            guard identity["public"] as? Bool == true,
                  let name = identity["name"] as? String,
                  !name.isEmpty
            else {
                return nil
            }

            return ChromeProfile(directoryName: name, displayName: name)
        }
    }

    /// Shortcuts and picker groups are stored under this ID, so its format can't change.
    static func profileID(_ bundleID: String, _ selectionID: String) -> String {
        "\(bundleID)::\(selectionID)"
    }

    /// Re-detects Arc spaces when they changed, and moves shortcuts saved under a profile folder to the space ID.
    /// Writes only what changed: every write redraws the views that read these settings.
    static func refreshArcProfilesIfNeeded(_ profiles: Binding<[ChromeProfile]>, shortcuts: Binding<[String: String]>) {
        let current = profiles.wrappedValue
        guard shouldRefreshProfiles(for: arcSource, profiles: current) else {
            return
        }

        let refreshed = refreshProfiles(for: arcSource, existing: current)
        let currentShortcuts = shortcuts.wrappedValue
        let migrated = migrateShortcuts(currentShortcuts, for: arcSource, profiles: refreshed)
        if refreshed != current {
            profiles.wrappedValue = refreshed
        }
        if migrated != currentShortcuts {
            shortcuts.wrappedValue = migrated
        }
    }

    static func refreshProfiles(for source: ChromiumProfileSource, existing: [ChromeProfile]) -> [ChromeProfile] {
        mergeProfiles(
            existing: existing,
            detected: detectProfiles(for: source),
            source: source
        )
    }

    static func migrateShortcuts(
        _ shortcuts: [String: String],
        for source: ChromiumProfileSource,
        profiles: [ChromeProfile]
    ) -> [String: String] {
        guard source.detectsArcSpaces else {
            return shortcuts
        }

        var migratedShortcuts = shortcuts

        for profile in profiles where profile.selectionID != profile.directoryName {
            let oldID = profileID(source.bundleID, profile.directoryName)
            let newID = profileID(source.bundleID, profile.selectionID)

            guard migratedShortcuts[newID] == nil,
                  let shortcut = migratedShortcuts[oldID]
            else {
                continue
            }

            migratedShortcuts[newID] = shortcut
            migratedShortcuts[oldID] = nil
        }

        return migratedShortcuts
    }

    static func shouldRefreshProfiles(for source: ChromiumProfileSource, profiles: [ChromeProfile]) -> Bool {
        guard !profiles.isEmpty else {
            return true
        }

        guard source.detectsArcSpaces else {
            return false
        }

        if profiles.contains(where: { $0.arcSpaceID == nil }) {
            return true
        }

        let detectedIDs = Set(detectProfiles(for: source).map(\.selectionID))
        let storedIDs = Set(profiles.map(\.selectionID))

        return detectedIDs != storedIDs
    }

    /// Arc spaces stored under their profile folder (before they were keyed by space ID) take the detected name.
    static func mergeProfiles(
        existing: [ChromeProfile],
        detected: [ChromeProfile],
        source: ChromiumProfileSource
    ) -> [ChromeProfile] {
        detected.map { profile in
            let sameID = existing.first { $0.selectionID == profile.selectionID }
            guard let match = sameID ?? (source.detectsArcSpaces ? existing.first { $0.directoryName == profile.directoryName } : nil) else {
                return profile
            }

            var merged = profile
            merged.isHidden = match.isHidden
            merged.iconPath = match.iconPath
            if sameID != nil {
                merged.displayName = match.displayName
            }
            return merged
        }
    }

    static func arcSpaceID(for selection: String?) -> String? {
        guard let selection else {
            return nil
        }

        return detectArcSpaces().first {
            $0.matches(selection)
        }?.arcSpaceID
    }

    /// StorableSidebar.json can be megabytes and the picker checks it every time it opens.
    private static var arcSpacesCache: (modified: Date, spaces: [ChromeProfile])?

    private static func detectArcSpaces() -> [ChromeProfile] {
        let sidebarPath = NSString(string: "~/Library/Application Support/Arc/StorableSidebar.json")
            .expandingTildeInPath

        guard let modified = (try? FileManager.default.attributesOfItem(atPath: sidebarPath))?[.modificationDate] as? Date else {
            return []
        }
        if let cache = arcSpacesCache, cache.modified == modified {
            return cache.spaces
        }

        guard let data = FileManager.default.contents(atPath: sidebarPath),
              let json = try? JSONSerialization.jsonObject(with: data)
        else {
            return []
        }

        let spaces = arcSpaces(fromSidebar: json)
        arcSpacesCache = (modified, spaces)
        return spaces
    }

    static func arcSpaces(fromSidebar json: Any) -> [ChromeProfile] {
        var profiles: [ChromeProfile] = []
        var seenSpaceIDs: Set<String> = []
        collectArcSpaces(from: json, profiles: &profiles, seenSpaceIDs: &seenSpaceIDs)

        let order = Dictionary(uniqueKeysWithValues: (findOrderedArcSpaceIDs(in: json) ?? []).enumerated().map { ($0.element, $0.offset) })
        return profiles.sorted {
            (order[$0.arcSpaceID ?? ""] ?? Int.max, $0.displayName) <
                (order[$1.arcSpaceID ?? ""] ?? Int.max, $1.displayName)
        }
    }

    private static func collectArcSpaces(
        from value: Any,
        profiles: inout [ChromeProfile],
        seenSpaceIDs: inout Set<String>
    ) {
        if let dictionary = value as? [String: Any] {
            if let id = dictionary["id"] as? String,
               let title = dictionary["title"] as? String,
               let profile = dictionary["profile"] as? [String: Any],
               dictionary["containerIDs"] != nil,
               let directoryName = arcProfileDirectory(from: profile),
               seenSpaceIDs.insert(id).inserted {
                profiles.append(ChromeProfile(
                    directoryName: directoryName,
                    displayName: title,
                    arcSpaceID: id
                ))
            }

            for child in dictionary.values {
                collectArcSpaces(from: child, profiles: &profiles, seenSpaceIDs: &seenSpaceIDs)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectArcSpaces(from: child, profiles: &profiles, seenSpaceIDs: &seenSpaceIDs)
            }
        }
    }

    private static func arcProfileDirectory(from profile: [String: Any]) -> String? {
        if profile["default"] as? Bool == true {
            return "Default"
        }

        guard let custom = profile["custom"] as? [String: Any],
              let customProfile = custom["_0"] as? [String: Any],
              let directoryName = customProfile["directoryBasename"] as? String
        else {
            return nil
        }

        return directoryName
    }

    private static func findOrderedArcSpaceIDs(in value: Any) -> [String]? {
        if let dictionary = value as? [String: Any] {
            if let orderedSpaceIDs = dictionary["orderedSpaceIDs"] as? [String] {
                return orderedSpaceIDs
            }

            for child in dictionary.values {
                if let orderedSpaceIDs = findOrderedArcSpaceIDs(in: child) {
                    return orderedSpaceIDs
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let orderedSpaceIDs = findOrderedArcSpaceIDs(in: child) {
                    return orderedSpaceIDs
                }
            }
        }

        return nil
    }
}

// Keep the original per-browser keys so existing profiles and shortcuts survive upgrades.
struct BrowserProfiles: DynamicProperty {
    @AppStorage private var chromeProfiles: [ChromeProfile]
    @AppStorage private var chromeProfilesEnabled: Bool
    @AppStorage var arcProfiles: [ChromeProfile]
    @AppStorage private var arcProfilesEnabled: Bool
    @AppStorage private var diaProfiles: [ChromeProfile]
    @AppStorage private var diaProfilesEnabled: Bool
    @AppStorage private var zenProfiles: [ChromeProfile]
    @AppStorage private var zenProfilesEnabled: Bool
    @AppStorage private var heliumProfiles: [ChromeProfile]
    @AppStorage private var heliumProfilesEnabled: Bool
    @AppStorage private var ardiaProfiles: [ChromeProfile]
    @AppStorage private var ardiaProfilesEnabled: Bool
    @AppStorage private var additional: [String: [ChromeProfile]]
    @AppStorage private var enabled: [String: Bool]

    init(store: UserDefaults? = nil) {
        _chromeProfiles = AppStorage(wrappedValue: [], "chromeProfiles", store: store)
        _chromeProfilesEnabled = AppStorage(wrappedValue: true, "chromeProfilesEnabled", store: store)
        _arcProfiles = AppStorage(wrappedValue: [], "arcProfiles", store: store)
        _arcProfilesEnabled = AppStorage(wrappedValue: true, "arcProfilesEnabled", store: store)
        _diaProfiles = AppStorage(wrappedValue: [], "diaProfiles", store: store)
        _diaProfilesEnabled = AppStorage(wrappedValue: true, "diaProfilesEnabled", store: store)
        _zenProfiles = AppStorage(wrappedValue: [], "zenProfiles", store: store)
        _zenProfilesEnabled = AppStorage(wrappedValue: true, "zenProfilesEnabled", store: store)
        _heliumProfiles = AppStorage(wrappedValue: [], "heliumProfiles", store: store)
        _heliumProfilesEnabled = AppStorage(wrappedValue: true, "heliumProfilesEnabled", store: store)
        _ardiaProfiles = AppStorage(wrappedValue: [], "ardiaProfiles", store: store)
        _ardiaProfilesEnabled = AppStorage(wrappedValue: true, "ardiaProfilesEnabled", store: store)
        _additional = AppStorage(wrappedValue: [:], "additionalProfiles", store: store)
        _enabled = AppStorage(wrappedValue: [:], "additionalProfilesEnabled", store: store)
    }

    func bindings(for id: String) -> (profiles: Binding<[ChromeProfile]>, enabled: Binding<Bool>) {
        switch id {
        case ChromiumProfileUtil.chromeBundleID: return ($chromeProfiles, $chromeProfilesEnabled)
        case ChromiumProfileUtil.arcBundleID: return ($arcProfiles, $arcProfilesEnabled)
        case ChromiumProfileUtil.diaBundleID: return ($diaProfiles, $diaProfilesEnabled)
        case ChromiumProfileUtil.zenBundleID: return ($zenProfiles, $zenProfilesEnabled)
        case ChromiumProfileUtil.heliumBundleID: return ($heliumProfiles, $heliumProfilesEnabled)
        case ChromiumProfileUtil.ardiaBundleID: return ($ardiaProfiles, $ardiaProfilesEnabled)
        default:
            return (
                Binding(get: { additional[id] ?? [] }, set: { additional[id] = $0 }),
                Binding(get: { enabled[id] ?? true }, set: { enabled[id] = $0 })
            )
        }
    }

    func settings(for bundleID: String) -> (profiles: [ChromeProfile], enabled: Bool)? {
        if let source = ChromiumProfileUtil.source(for: bundleID) {
            guard source.kind != .native else { return nil }
        } else if additional[bundleID] == nil {
            return nil
        }
        let stored = bindings(for: bundleID)
        return (stored.profiles.wrappedValue, stored.enabled.wrappedValue)
    }

    func savedSource(for app: URL) -> ChromiumProfileSource? {
        guard let id = Bundle(url: app)?.bundleIdentifier, ChromiumProfileUtil.source(for: id) == nil,
              additional[id] != nil else { return nil }
        return ChromiumProfileSource(bundleID: id, displayName: app.appDisplayName, localStatePath: "",
                                     profileLabel: "profiles", kind: .chromium)
    }

    var byBundleID: [String: [ChromeProfile]] {
        var result = additional
        for source in ChromiumProfileUtil.sources {
            result[source.bundleID] = settings(for: source.bundleID)?.profiles
        }
        return result
    }
}
