//  BrowserUtil.swift
//  Browserino
//
//  Created by byt3m4st3r.
//

import AppKit
import Foundation
import SwiftUI

class BrowserUtil {
    @AppStorage("directories") private static var directories: [Directory] = []
    @AppStorage("privateArgs") private static var privateArgs: [String: String] = [:]
    @AppStorage("browsers") private static var storedBrowsers: [URL] = []
    @AppStorage("hiddenBrowsers") private static var hiddenBrowsers: [URL] = []

    static func rescanBrowsers() {
        if directories.isEmpty {
            let defaultDirectory = Directory(directoryPath: "/Applications")
            directories.append(defaultDirectory)
        }
        
        let validDirectories = directories.map { $0.directoryPath }
        let stored = storedBrowsers
        let hidden = hiddenBrowsers

        DispatchQueue.global(qos: .userInitiated).async {
            let browsers = loadBrowsers(in: validDirectories, keeping: firstCopyOfEachBrowser(stored, hidden: hidden) + stored)
            DispatchQueue.main.async {
                storedBrowsers = ordered(browsers, like: storedBrowsers)
            }
        }
    }

    static func loadBrowsers(in validDirectories: [String], keeping stored: [URL] = []) -> [URL] {
        guard let url = URL(string: "https:") else {
            return []
        }

        let urlsForApplications = NSWorkspace.shared.urlsForApplications(toOpen: url)

        var filteredUrlsForApplications = urlsForApplications.filter { urlsForApplication in
            validDirectories.contains { urlsForApplication.path.hasPrefix($0) }
        }
        filteredUrlsForApplications += validDirectories.flatMap { browsers(in: URL(fileURLWithPath: $0, isDirectory: true)) }
        
        if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            filteredUrlsForApplications.append(safari)
        }

        return preferredCopyOfEachBrowser(
            filteredUrlsForApplications,
            keeping: stored,
            preferredPath: NSWorkspace.shared.urlForApplication(withBundleIdentifier:)
        )
    }

    private static func ordered(_ browsers: [URL], like oldBrowsers: [URL]) -> [URL] {
        var filteredUrlsForApplications = browsers
        
        var oldPositions: [URL: Int] = [:]
        for (index, browser) in oldBrowsers.enumerated() {
            oldPositions[browser] = index
        }
        
        filteredUrlsForApplications.sort { browser1, browser2 in
            if let pos1 = oldPositions[browser1], let pos2 = oldPositions[browser2] {
                return pos1 < pos2
            }
            else if oldPositions[browser1] != nil {
                return true
            }
            else if oldPositions[browser2] != nil {
                return false
            }
            
            return true
        }
        
        return filteredUrlsForApplications
    }
    
    static func preferredCopyOfEachBrowser(_ apps: [URL], keeping stored: [URL] = [], preferredPath: (String) -> URL?) -> [URL] {
        let copiesByID = Dictionary(grouping: apps.filter { !isInsideAnotherApp($0) }) { Bundle(url: $0)?.bundleIdentifier }

        return firstCopyOfEachBrowser(apps).compactMap { app in
            guard let bundleID = Bundle(url: app)?.bundleIdentifier, !bundleID.hasPrefix("io.github.jravolio.Linkyard") else {
                return nil
            }

            let copies = copiesByID[bundleID, default: [app]]
            let preferred = preferredPath(bundleID)?.path
            return stored.first { kept in copies.contains { $0.path == kept.path } }
                ?? copies.first { $0.path == preferred }
                ?? copies.min { $0.path.count < $1.path.count }
        }
    }

    static func firstCopyOfEachBrowser(_ browsers: [URL], hidden: [URL] = []) -> [URL] {
        let installed = browsers.filter { !isInsideAnotherApp($0) && Bundle(url: $0)?.bundleIdentifier != nil }
        let copiesByID = Dictionary(grouping: installed) { Bundle(url: $0)?.bundleIdentifier }
        let chosen = Set(copiesByID.values.map { copies in copies.first { !hidden.contains($0) } ?? copies[0] })
        var seen = Set<URL>()
        return installed.filter { chosen.contains($0) && seen.insert($0).inserted }
    }

    static func browsers(in folder: URL) -> [URL] {
        let fileManager = FileManager.default
        let items = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []

        let apps = items.flatMap { item -> [URL] in
            if item.pathExtension == "app" {
                return [item]
            }
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                return []
            }
            let subfolderItems = (try? fileManager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return subfolderItems.filter { $0.pathExtension == "app" }
        }

        return apps.filter(opensWebLinks).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    private static func opensWebLinks(_ app: URL) -> Bool {
        let info = try? NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"), error: ())
        let urlTypes = info?["CFBundleURLTypes"] as? [[String: Any]] ?? []

        return urlTypes.contains { urlType in
            let schemes = urlType["CFBundleURLSchemes"] as? [String] ?? []
            return urlType["LSHandlerRank"] as? String != "None" && schemes.contains { ["http", "https"].contains($0.lowercased()) }
        }
    }

    private static func isInsideAnotherApp(_ app: URL) -> Bool {
        app.deletingLastPathComponent().pathComponents.contains { $0.lowercased().hasSuffix(".app") }
    }
    
    /// `activates: false` opens the links without bringing the browser forward, so the picker keeps focus.
    static func openURL(_ urls: [URL], app: URL, isIncognito: Bool, profileDirectory: String? = nil, activates: Bool = true) {
        guard let bundle = Bundle(url: app) else {
            return
        }

        let source = ChromiumProfileUtil.source(for: bundle.bundleIdentifier)
        let kind = source?.kind

        switch kind {
        case .firefox, nil:
            if let profileDirectory, !isIncognito {
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let resolved = source ?? ChromiumProfileUtil.additionalSource(for: app),
                          let args = ChromiumProfileUtil.profileArguments(for: profileDirectory, source: resolved) else {
                        showProfileError(app.appDisplayName, detail: "Detect profiles again in Linkyard and check access to the browser’s profile folder.")
                        return
                    }
                    openProfile(urls, app: app, arguments: args, activates: activates)
                }
                return
            }
        case .native:
            break
        case .ardia:
            if let profileDirectory, !isIncognito {
                openArdiaURLs(urls, app: app, profileID: profileDirectory, activates: activates)
                return
            }
        case .arc:
            if profileDirectory != nil || isIncognito,
               openArcURLs(urls, isIncognito: isIncognito, profileDirectory: profileDirectory, activates: activates) {
                return
            }

            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: openConfiguration(activates: activates))
            return
        case .dia:
            if let profileDirectory, !isIncognito {
                openDiaURLs(urls, app: app, profileName: profileDirectory, activates: activates)
                return
            }
        case .zenContainers:
            if let profileDirectory, !isIncognito {
                NSWorkspace.shared.open(
                    urls.compactMap { zenContainerURL(for: $0, container: profileDirectory) },
                    withApplicationAt: app,
                    configuration: openConfiguration(activates: activates)
                )
                return
            }
        case .chromium:
            break
        }

        var args: [String] = []

        if let profileDirectory, let source, source.kind == .chromium {
            args = ChromiumProfileUtil.profileArguments(for: profileDirectory, source: source) ?? []
        }

        if isIncognito, let privateArg = privateArgs[bundle.bundleIdentifier!] {
            args.append(privateArg)
        }

        if args.isEmpty {
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: openConfiguration(activates: activates))
        } else {
            openProfile(urls, app: app, arguments: args, activates: activates)
        }
    }

    private static func openProfile(_ urls: [URL], app: URL, arguments: [String], activates: Bool) {
        let configuration = openConfiguration(activates: activates)
        configuration.createsNewApplicationInstance = true
        configuration.arguments = launchArguments(arguments, urls: urls)
        NSWorkspace.shared.open([], withApplicationAt: app, configuration: configuration)
    }

    private static func showProfileError(_ browser: String, detail: String) {
        DispatchQueue.main.async {
            // The alert takes focus, which would close the picker and lose its links.
            whenClosed(NSApp.windows.first { $0 is BrowserinoWindow }) {
                let alert = NSAlert()
                alert.messageText = "Couldn’t open links in the selected \(browser) profile."
                alert.informativeText = detail
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    /// Runs `action` once `picker` closes, or right away when it isn't on screen.
    static func whenClosed(_ picker: NSWindow?, _ action: @escaping () -> Void) {
        guard let picker, picker.isVisible else {
            action()
            return
        }

        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: picker, queue: nil) { _ in
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            // The picker opens the chosen browser right after it closes, so the alert comes after that.
            DispatchQueue.main.async(execute: action)
        }
    }

    private static let ardiaQueue = DispatchQueue(label: "Ardia Apple Events", qos: .userInitiated)

    private static func openArdiaURLs(_ urls: [URL], app: URL, profileID: String, activates: Bool) {
        ardiaQueue.async {
            launchIfNeeded(app, bundleID: ChromiumProfileUtil.ardiaBundleID, activates: activates)

            let remaining = sendArdiaURLs(urls, profileID: profileID, activates: activates)
            if !remaining.isEmpty {
                NSWorkspace.shared.open(remaining, withApplicationAt: app, configuration: openConfiguration(activates: activates))
                showProfileError("Ardia", detail: "Linkyard sent them to Ardia without choosing a profile. Check that Linkyard may control Ardia in Settings → Permissions, and detect profiles again if you changed them in Ardia.")
            }
        }
    }

    /// The events AppleScript sends for `activate` (left out when `activates` is false), `focus profile id …` and `make
    /// new tab`. Ardia makes tabs only in the profile its front window shows, so each tab shows the profile first.
    /// Its command line can pick a profile too, but Ardia drops new connections while 8 programs are connected to it.
    /// Returns the links it couldn't open, which the caller opens in Ardia without picking a profile.
    static func sendArdiaURLs(
        _ urls: [URL],
        profileID: String,
        activates: Bool = true,
        send: AppleEventSender = { try AppleEvents.send($0, $1, to: ChromiumProfileUtil.ardiaBundleID, $2, waitsForReply: $3) }
    ) -> [URL] {
        func showProfile() throws {
            _ = try send("DiaT", "abFc", ["----": AppleEvents.identified("DiaP", profileID)], true)
        }

        var opened = 0
        do {
            if activates {
                _ = try send("misc", "actv", [:], false)
            }
            for url in urls {
                do {
                    try showProfile()
                } catch let error as NSError where error.code == Int(errAEEventFailed) {
                    // There's no window, or the front one is incognito, which can't show a profile.
                    _ = try send("core", "crel", ["kocl": AppleEvents.type("cwin")], true)
                    try showProfile()
                }
                do {
                    _ = try send("core", "crel", [
                        "kocl": AppleEvents.type("DiaT"),
                        "prdt": AppleEvents.record(["URL ": NSAppleEventDescriptor(string: url.absoluteString)]),
                    ], true)
                } catch let error as NSError where error.code == Int(errAETimeout) {
                    // Ardia has the event and can still open the link, so sending it again could open it twice.
                }
                opened += 1
            }
            return []
        } catch {
            print("Failed to open Ardia with Apple Events: \(error)")
            return Array(urls[opened...])
        }
    }

    static func launchArguments(_ args: [String], urls: [URL]) -> [String] {
        args + urls.filter { $0.scheme != nil }.map(\.absoluteString)
    }

    private static func openConfiguration(activates: Bool) -> NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        return configuration
    }

    private static func openArcURLs(_ urls: [URL], isIncognito: Bool, profileDirectory: String?, activates: Bool) -> Bool {
        guard !urls.isEmpty else {
            return false
        }

        let spaceID = isIncognito ? nil : ChromiumProfileUtil.arcSpaceID(for: profileDirectory)
        guard isIncognito || spaceID != nil else {
            return false
        }

        return runAppleScript(arcScript(urls, isIncognito: isIncognito, spaceID: spaceID, activates: activates))
    }

    /// An incognito window, or new tabs in the Arc space with `spaceID`.
    static func arcScript(_ urls: [URL], isIncognito: Bool, spaceID: String?, activates: Bool) -> String {
        let activate = activates ? "activate" : ""

        if isIncognito {
            return """
            tell application id "\(ChromiumProfileUtil.arcBundleID)"
                \(activate)
                make new window with properties {incognito:true}
                tell front window
            \(tabCommands(for: urls))
                end tell
            end tell
            """
        }

        return """
        tell application id "\(ChromiumProfileUtil.arcBundleID)"
            \(activate)
            if (count of windows) is 0 then make new window
            tell front window
                set didFocus to false
                repeat with arcSpace in spaces
                    if id of arcSpace is "\(escapeAppleScriptString(spaceID ?? ""))" then
                        tell arcSpace to focus
                        set didFocus to true
                        exit repeat
                    end if
                end repeat
                if didFocus is false then error "Arc space not found"
        \(tabCommands(for: urls))
            end tell
        end tell
        """
    }

    /// Each event waits for Dia's reply (~100 ms a link, as long as the first Automation prompt stays up), so they're
    /// sent off the main thread. One serial queue keeps links in the order they were clicked.
    private static let diaQueue = DispatchQueue(label: "Dia Apple Events", qos: .userInitiated)

    /// Blocks until the app has started, so call it off the main thread.
    static func launchIfNeeded(_ app: URL, bundleID: String, activates: Bool = true) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        let launched = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in
            launched.signal()
        }
        launched.wait()
    }

    private static func openDiaURLs(_ urls: [URL], app: URL, profileName: String, activates: Bool) {
        diaQueue.async {
            // Launching happens on the queue too, so links clicked while Dia starts still open in click order.
            launchIfNeeded(app, bundleID: ChromiumProfileUtil.diaBundleID, activates: activates)

            let remaining = sendDiaURLs(urls, profileName: profileName, activates: activates)
            if !remaining.isEmpty {
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(remaining, withApplicationAt: app, configuration: openConfiguration(activates: activates))
                }
            }
        }
    }

    typealias AppleEventSender = (
        _ eventClass: String,
        _ eventID: String,
        _ parameters: [String: NSAppleEventDescriptor],
        _ waitsForReply: Bool
    ) throws -> NSAppleEventDescriptor

    /// The events AppleScript sends for `activate` (left out when `activates` is false) and `make new tab at end of tabs
    /// of (first profile whose name is …) of front window`. Making a tab in a profile already switches the window to
    /// that profile and focuses the tab.
    /// Returns the links it couldn't open, which the caller opens in Dia without picking a profile.
    static func sendDiaURLs(
        _ urls: [URL],
        profileName: String,
        activates: Bool = true,
        send: AppleEventSender = { try AppleEvents.send($0, $1, to: ChromiumProfileUtil.diaBundleID, $2, waitsForReply: $3) }
    ) -> [URL] {
        let tabs = AppleEvents.every("DiaT", of: AppleEvents.named("DiaP", profileName, of: AppleEvents.element("cwin", at: 1)))
        var opened = 0
        func makeTabs() throws {
            for url in urls[opened...] {
                _ = try send("core", "crel", [
                    "kocl": AppleEvents.type("DiaT"),
                    "insh": AppleEvents.end(of: tabs),
                    "prdt": AppleEvents.record(["URL ": NSAppleEventDescriptor(string: url.absoluteString)]),
                ], true)
                opened += 1
            }
        }

        do {
            if activates {
                _ = try send("misc", "actv", [:], false)
            }
            do {
                try makeTabs()
            } catch {
                // Counting windows first would cost an event on every link; Dia only has none after its last window closed.
                let windows = try send("core", "cnte", ["kocl": AppleEvents.type("cwin"), "----": .null()], true)
                guard windows.paramDescriptor(forKeyword: keyDirectObject)?.int32Value == 0 else {
                    throw error
                }
                _ = try send("core", "crel", ["kocl": AppleEvents.type("cwin")], true)
                try makeTabs()
            }
            return []
        } catch {
            print("Failed to open Dia with Apple Events: \(error)")
            return Array(urls[opened...])
        }
    }

    /// Handled by the "Open external links in a container" Firefox add-on, which must be installed in Zen.
    static func zenContainerURL(for url: URL, container: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let name = container.addingPercentEncoding(withAllowedCharacters: allowed),
              let target = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)
        else {
            return nil
        }

        return URL(string: "ext+container:name=\(name)&url=\(target)")
    }

    private static func tabCommands(for urls: [URL]) -> String {
        urls.map {
            "                make new tab with properties {URL:\"\(escapeAppleScriptString($0.absoluteString))\"}"
        }
        .joined(separator: "\n")
    }

    private static func runAppleScript(_ source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else {
            return false
        }

        var error: NSDictionary?
        script.executeAndReturnError(&error)

        if let error {
            print("Failed to open browser with AppleScript: \(error)")
            return false
        }

        return true
    }

    static func escapeAppleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
