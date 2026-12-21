//
//  BrowserinoApp.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 06.06.2024.
//

import SwiftUI
import Foundation
import ApplicationServices
import Sparkle

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var selectorWindow: BrowserinoWindow?
    /// Built at launch and kept between links: building the picker's views was most of the time it took to appear.
    private var promptView: NSHostingView<PromptView>?
    private var pickerLinks = PickerLinks()
    private var pickerTopLeft: NSPoint?
    private var launchHold = PickerLaunchHold()
    private var preferencesWindow: NSWindow?
    private var lastSourceApplication: SourceApplicationSnapshot?
    
    @AppStorage("rules") private var rules: [Rule] = []
    @AppStorage("rewrites") private var rewrites: [Rewrite] = []
    @AppStorage("showInMenuBar") private var showInMenuBar: Bool = true
    @AppStorage("prompt_centerOnScreen") private var centerOnScreen: Bool = false
    @AppStorage("prompt_animation") private var pickerAnimation: PickerAnimation = .none
    @AppStorage("arcProfiles") private var arcProfiles: [ChromeProfile] = []
    @AppStorage("shortcuts") private var shortcuts: [String: String] = [:]
    @AppStorage(TrackingParameters.settingKey) private var removeTrackingParameters = false
    
    var statusMenu: NSMenu!
    let updates = Updates()
    var statusBarItem: NSStatusItem!
    let recentLinks = RecentLinks()
    lazy var recentLinksMenu = RecentLinksMenu(links: recentLinks) { [weak self] url in
        self?.showPicker(urls: [url], isPreview: false)
    }

    
    init(defaults: UserDefaults = .standard) {
        _rules = AppStorage(wrappedValue: [], "rules", store: defaults)
        _removeTrackingParameters = AppStorage(wrappedValue: false, TrackingParameters.settingKey, store: defaults)
        _rewrites = AppStorage(wrappedValue: [], "rewrites", store: defaults)
        super.init()
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // Unit tests run inside the app; skip the setup that changes settings or shows permission prompts.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        BrowserinoImport.importIfNeeded()
        ChromiumProfileUtil.refreshArcProfilesIfNeeded($arcProfiles, shortcuts: $shortcuts)
        AccessibilityPermission.promptIfNeeded(rules: rules)
        rememberSourceApplication(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeApplicationDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        setupStatusBar()
        
        UserDefaults.standard.addObserver(self, forKeyPath: "showInMenuBar", options: [.new], context: nil)
        
        if UserDefaults.standard.object(forKey: "browsers") == nil {
            openPreferences()
        }

        // A link that launched the app has already built the picker.
        DispatchQueue.main.async {
            if self.promptView == nil {
                _ = self.preparePicker().fittingSize
                DispatchQueue.global(qos: .utility).async {
                    malloc_zone_pressure_relief(nil, 0)
                }
            }
        }
        if pickerAnimation.effect != nil {
            PickerEffectRenderer.prewarm()
        }
        // After launch work, so a link that launched the app reaches the picker first.
        DispatchQueue.main.async {
            self.updates.controller.startUpdater()
            SettingsFolderSync.shared.resume()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SettingsFolderSync.shared.writePendingChanges()
    }

    @objc private func activeApplicationDidChange(_ notification: Notification) {
        let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        appDidComeForward(application?.bundleIdentifier)
        rememberSourceApplication(application)
    }

    /// While an app opened behind the picker launches, the picker takes focus back when that app comes forward; any
    /// other app coming forward is the user leaving the picker.
    func appDidComeForward(_ bundleID: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        guard bundleID != Bundle.main.bundleIdentifier, launchHold.isHolding(at: now) else {
            return
        }

        if launchHold.takesFocusBack(from: bundleID, at: now) {
            takePickerFocusBack()
            endLaunchHold(after: PickerLaunchHold.grace)
        } else {
            launchHold = PickerLaunchHold()
            closePicker()
        }
    }

    private func rememberSourceApplication(_ application: NSRunningApplication?) {
        guard let application else {
            return
        }

        if application.bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }

        lastSourceApplication = SourceApplicationSnapshot(application: application)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // The Dock icon is there for an update on screen; a check running in the background has nothing to show.
        if updates.isShowingUpdate {
            updates.controller.checkForUpdates(nil)
        } else {
            self.openPreferences()
        }
        return true
    }
    
    func setupStatusBar() {
        if showInMenuBar {
            if statusBarItem == nil {
                statusBarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                let statusButton = statusBarItem!.button
                statusButton!.image = NSImage.menuIcon
                
                let preferences = NSMenuItem(title: "Settings…", action: #selector(openPreferences), keyEquivalent: "")
                let checkForUpdates = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
                checkForUpdates.target = updates.controller
                let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "")
                
                statusMenu = NSMenu()
                
                statusMenu!.addItem(recentLinksMenu.makeItem())
                statusMenu!.addItem(.separator())
                statusMenu!.addItem(preferences)
                statusMenu!.addItem(checkForUpdates)
                statusMenu!.addItem(.separator())
                statusMenu!.addItem(quit)
                
                statusBarItem!.menu = statusMenu!
            }
        } else {
            if statusBarItem != nil {
                NSStatusBar.system.removeStatusItem(statusBarItem!)
                statusBarItem = nil
            }
        }
    }
    
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "showInMenuBar" {
            setupStatusBar()
            // An update on screen keeps its Dock icon.
            if !updates.isShowingUpdate {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
    
    deinit {
        UserDefaults.standard.removeObserver(self, forKeyPath: "showInMenuBar")
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    
    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        if userActivityType == NSUserActivityTypeBrowsingWeb {
            return true
        }
        
        return false
    }
    
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        if let url = userActivity.webpageURL {
            self.application(application, open: [url])
            return true
        }
        
        return false
    }
    
    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }
    
    @objc func openPreferences() {
        if preferencesWindow == nil {
            preferencesWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                styleMask: [.miniaturizable, .closable, .resizable, .titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            preferencesWindow!.toolbarStyle = .unified
            // A closed Settings window would keep its whole view tree in memory; it's rebuilt on every open anyway.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: preferencesWindow, queue: .main) { notification in
                guard let window = notification.object as? NSWindow else {
                    return
                }
                DispatchQueue.main.async {
                    if !window.isVisible {
                        window.contentView = nil
                        DispatchQueue.global(qos: .utility).async {
                            malloc_zone_pressure_relief(nil, 0)
                        }
                    }
                }
            }
        }
        
        preferencesWindow!.center()
        preferencesWindow!.title = "Settings"
        let settingsView = NSHostingView(rootView: PreferencesView().environment(\.updateSettings, updates.settings).environment(\.previewPicker) { [weak self] in
            self?.previewPicker()
        })
        // The default sizing rewrites the window's min and max size on every pane switch, so the window would jump.
        settingsView.sizingOptions = [.minSize]
        preferencesWindow!.contentView = settingsView
        
        preferencesWindow!.isReleasedWhenClosed = false
        preferencesWindow!.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        
        NSApplication.shared.activate(ignoringOtherApps: true)
        
        preferencesWindow!.makeKeyAndOrderFront(nil)
        preferencesWindow!.orderFrontRegardless()
    }
    
    func application(_ application: NSApplication, open urls: [URL]) {
        let source = SourceRuleContext(application: lastSourceApplication)
        let route = LinkRouting.route(
            urls,
            rewrites: rewrites,
            hasApp: hasApp(for:),
            removingTrackingParameters: removeTrackingParameters,
            rules: rules,
            sourceBundleID: source.application?.bundleIdentifier,
            windowTitle: { source.windowTitle },
            bypassRules: isCommandKeyPressed()
        )

        recentLinks.record(route.received)

        // The picker closes when it loses focus, so while it's up the other links open behind it. It shows first, so
        // Arc's script doesn't hold it back.
        let activates = route.pickerURLs.isEmpty && !isPickerOpen()
        if !route.pickerURLs.isEmpty {
            showPicker(urls: route.pickerURLs, isPreview: false)
        }
        if !activates {
            holdPicker(whileLaunching: route.appURLs.compactMap(appToOpen) + route.ruleOpens.map(\.rule.app))
        }

        for url in route.appURLs {
            openInDefaultApp(url, activates: activates)
        }

        for ruleOpen in route.ruleOpens {
            open(ruleOpen.urls, with: ruleOpen.rule, activates: activates)
        }
    }

    func open(_ urls: [URL], with rule: Rule, activates: Bool) {
        BrowserUtil.openURL(urls, app: rule.app, isIncognito: false, profileDirectory: rule.profileDirectory, activates: activates)
    }

    func openInDefaultApp(_ url: URL, activates: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        NSWorkspace.shared.open(url, configuration: configuration)
    }

    func isPickerOpen() -> Bool {
        selectorWindow?.isVisible == true
    }

    func hasApp(for url: URL) -> Bool {
        appToOpen(url) != nil
    }

    func appToOpen(_ url: URL) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    /// The app's bundle ID while it isn't running, so opening a link launches it.
    func launchingBundleID(of app: URL) -> String? {
        guard let bundleID = Bundle(url: app)?.bundleIdentifier,
              NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        else {
            return nil
        }

        return bundleID
    }

    private func holdPicker(whileLaunching apps: [URL]) {
        let launching = Set(apps.compactMap(launchingBundleID(of:)))
        guard !launching.isEmpty else {
            return
        }

        launchHold.start(launching, at: ProcessInfo.processInfo.systemUptime)
        endLaunchHold(after: PickerLaunchHold.launchTimeout)
    }

    /// Checks just after the hold's deadline, so the hold is over by then.
    private func endLaunchHold(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.1) { [weak self] in
            guard let self, self.launchHold.end(at: ProcessInfo.processInfo.systemUptime), self.selectorWindow?.isKeyWindow != true else {
                return
            }

            self.closePicker()
        }
    }

    func takePickerFocusBack() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        selectorWindow?.makeKeyAndOrderFront(nil)
    }

    func closePicker() {
        selectorWindow?.close()
    }

    /// Opens the picker with a sample link, without rules, so Settings can preview the animation.
    func previewPicker() {
        showPicker(urls: [URL(string: "https://github.com/jravolio/linkyard")!], isPreview: true)
    }

    func showPicker(urls: [URL], isPreview: Bool) {
        let animation = pickerAnimation.resolved
        let wasOpen = selectorWindow?.isVisible == true
        let joined = pickerLinks.receive(urls, isPreview: isPreview, pickerIsOpen: wasOpen)
        let promptView = preparePicker(showsGlow: joined ? self.promptView?.rootView.showsGlow == true : animation == .glow && !wasOpen)
        selectorWindow!.setFrame(NSRect(origin: selectorWindow!.frame.origin, size: promptView.fittingSize), display: false)
        let size = selectorWindow!.frame.size
        let pointer = NSEvent.mouseLocation

        if joined, let pickerTopLeft {
            selectorWindow!.setFrameOrigin(NSPoint(x: pickerTopLeft.x, y: pickerTopLeft.y - size.height))
        } else {
            let screen = Self.pickerArea(
                at: pointer,
                screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) },
                mainVisibleFrame: NSScreen.main?.visibleFrame
            ) ?? selectorWindow!.frame
            selectorWindow?.setFrameOrigin(
                centerOnScreen
                    ? NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
                    : NSPoint(
                        x: clamp(
                            min: screen.minX + 20,
                            max: screen.maxX - size.width - 20,
                            value: pointer.x - size.width / 2
                        ),
                        y: clamp(
                            min: screen.minY + 20,
                            max: screen.maxY - size.height - 20,
                            value: pointer.y - (size.height - 30)
                        )
                    )
            )
        }
        pickerTopLeft = NSPoint(x: selectorWindow!.frame.minX, y: selectorWindow!.frame.maxY)

        NSApplication.shared.activate(ignoringOtherApps: true)
        selectorWindow!.deactivateDelay()
        
        selectorWindow!.orderFront(animation: animation, from: pointer)
        // When a link launches the app, the rest of launch runs before the next frame; draw the picker first.
        CATransaction.flush()
    }

    private func preparePicker(showsGlow: Bool = false) -> NSHostingView<PromptView> {
        let isPreview = pickerLinks.isPreview
        let rootView = PromptView(urls: pickerLinks.urls, openID: pickerLinks.openID, showsGlow: showsGlow) { [weak self] open in
            // Closed first: the browser takes a moment to come forward, and Arc's AppleScript blocks the main thread.
            self?.selectorWindow?.close()
            CATransaction.flush()
            if !isPreview {
                open()
            }
        }
        if let promptView {
            promptView.rootView = rootView
            return promptView
        }

        let window = BrowserinoWindow()
        window.isReleasedWhenClosed = false
        window.delegate = self
        let view = NSHostingView(rootView: rootView)
        if #available(macOS 14.0, *) {
            view.safeAreaRegions = []
        }
        window.setPicker(view)
        selectorWindow = window
        promptView = view
        return view
    }

    func isCommandKeyPressed() -> Bool {
        NSEvent.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .contains(.command)
    }
    
    func clamp(min: CGFloat, max: CGFloat, value: CGFloat) -> CGFloat {
        CGFloat.minimum(CGFloat.maximum(min, value), max)
    }
    
    func windowDidResignKey(_ notification: Notification) {
        if selectorWindow!.hidesOnDeactivate && !launchHold.isHolding(at: ProcessInfo.processInfo.systemUptime) {
            selectorWindow!.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        launchHold = PickerLaunchHold()
    }

    /// The visible frame of the screen under the pointer. While displays are connected or disconnected, the pointer
    /// can be outside every screen AppKit knows about.
    static func pickerArea(
        at pointer: NSPoint,
        screens: [(frame: NSRect, visibleFrame: NSRect)],
        mainVisibleFrame: NSRect?
    ) -> NSRect? {
        screens.first { NSMouseInRect(pointer, $0.frame, false) }?.visibleFrame ?? mainVisibleFrame ?? screens.first?.visibleFrame
    }
}

struct SourceApplicationSnapshot {
    let bundleIdentifier: String?
    let processIdentifier: pid_t

    init(application: NSRunningApplication) {
        self.bundleIdentifier = application.bundleIdentifier
        self.processIdentifier = application.processIdentifier
    }
}

/// Reading the title makes blocking Accessibility calls into the source app, so only rules that check it pay for it.
final class SourceRuleContext {
    let application: SourceApplicationSnapshot?
    private let readTitle: (pid_t) -> String?

    lazy var windowTitle: String? = application.flatMap { readTitle($0.processIdentifier) }

    init(application: SourceApplicationSnapshot?, readTitle: @escaping (pid_t) -> String? = WindowTitleProbe.windowTitle) {
        self.application = application
        self.readTitle = readTitle
    }
}

private enum WindowTitleProbe {
    static func windowTitle(processIdentifier: pid_t) -> String? {
        guard AXIsProcessTrusted() else {
            return nil
        }

        let appElement = AXUIElementCreateApplication(processIdentifier)
        return windowTitle(appElement, kAXFocusedWindowAttribute)
            ?? windowTitle(appElement, kAXMainWindowAttribute)
    }

    private static func windowTitle(_ appElement: AXUIElement, _ attribute: String) -> String? {
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, attribute as CFString, &window) == .success,
              let window,
              CFGetTypeID(window) == AXUIElementGetTypeID()
        else {
            return nil
        }

        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              let title
        else {
            return nil
        }

        return String(describing: title)
    }
}
