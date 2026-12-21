//
//  SettingsFile.swift
//  Browserino
//

import Foundation

enum SettingsFile {
    static let name = "linkyard-settings.json"
    static let appDomain = Bundle.main.bundleIdentifier ?? ""

    static func isKeptOnThisMac(_ key: String) -> Bool {
        key.hasPrefix("SU") || key == SettingsFolderSync.folderKey || key == AccessibilityPermission.promptedKey
    }

    static func isSetting(_ key: String) -> Bool {
        !isKeptOnThisMac(key) &&
        !key.contains("NS") &&
        !key.contains("com.apple.") &&
        !key.contains("Apple") &&
        !key.contains("METAL") &&
        !key.contains("KB_") &&
        !key.contains("cloud.") &&
        !key.starts(with: "_") &&
        !key.starts(with: "AK") &&
        key != "shouldShowRSVPDataDetectors" &&
        key != "MultipleSessionEnabled" &&
        key != "WebAutomaticSpellingCorrectionEnabled" &&
        key != "Country" &&
        !key.contains("KeyRepeat") &&
        !key.contains("NavPanel")
    }

    static let keptOutOfTheFolder: Set<String> = ["arcProfiles"]

    static func exported(from defaults: UserDefaults, domain: String) -> [String: Any] {
        (defaults.persistentDomain(forName: domain) ?? [:]).filter { key, value in
            isSetting(key) && JSONSerialization.isValidJSONObject([value])
        }
    }

    static func encoded(_ settings: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
    }

    static func decoded(_ data: Data) throws -> [String: Any] {
        guard let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return settings
    }

    static func read(from url: URL) throws -> [String: Any] {
        try decoded(Data(contentsOf: url))
    }

    static let importablePrivateArgs: Set<String> = ["--incognito", "--private-window", "-private-window", "--private", "--inprivate"]

    static func apply(_ settings: [String: Any], to defaults: UserDefaults) {
        for (key, value) in settings where isSetting(key) {
            if key == "privateArgs" {
                let privateArgs = (value as? String).flatMap([String: String].init(rawValue:)) ?? [:]
                defaults.set(privateArgs.filter { importablePrivateArgs.contains($0.value) }.rawValue, forKey: key)
            } else {
                defaults.set(value, forKey: key)
            }
        }
    }

    static func folderSettings(_ settings: [String: Any]) -> [String: Any] {
        settings.filter { !keptOutOfTheFolder.contains($0.key) }
    }

    static func replace(with settings: [String: Any], in defaults: UserDefaults, domain: String) {
        let settings = folderSettings(settings)
        let current = folderSettings(exported(from: defaults, domain: domain))
        for key in current.keys where settings[key] == nil {
            defaults.removeObject(forKey: key)
        }
        apply(settings.filter { key, value in (current[key] as AnyObject?)?.isEqual(value) != true }, to: defaults)
    }
}

final class SettingsFolderSync: ObservableObject {
    static let shared = SettingsFolderSync(defaults: .standard, domain: SettingsFile.appDomain)
    static let folderKey = "settingsFolderPath"

    @Published private(set) var folder: URL?

    private let defaults: UserDefaults
    private let domain: String
    private let writeDelay: TimeInterval
    private var defaultsObserver: NSObjectProtocol?

    private let queue = DispatchQueue(label: "io.github.jravolio.Linkyard.settings-folder")
    private var file: URL?
    private var pendingWrite: DispatchWorkItem?
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var synced: [String: Any]?
    private var writes = 0

    init(defaults: UserDefaults, domain: String, writeDelay: TimeInterval = 1) {
        self.defaults = defaults
        self.domain = domain
        self.writeDelay = writeDelay
    }

    deinit {
        defaultsObserver.map(NotificationCenter.default.removeObserver)
        folderSource?.cancel()
        fileSource?.cancel()
    }

    var writeCount: Int { queue.sync { writes } }

    func resume() {
        guard folder == nil, let path = defaults.string(forKey: Self.folderKey) else {
            return
        }
        start(URL(fileURLWithPath: path, isDirectory: true))
    }

    func choose(_ folder: URL) {
        stop()
        defaults.set(folder.path, forKey: Self.folderKey)
        start(folder)
    }

    func writePendingChanges() {
        queue.sync {
            guard let pendingWrite else {
                return
            }
            pendingWrite.cancel()
            self.pendingWrite = nil
            writeFile()
        }
    }

    func stop() {
        guard folder != nil else {
            return
        }
        folder = nil
        defaultsObserver.map(NotificationCenter.default.removeObserver)
        defaultsObserver = nil
        defaults.removeObject(forKey: Self.folderKey)
        queue.async { [self] in
            pendingWrite?.cancel()
            pendingWrite = nil
            folderSource?.cancel()
            folderSource = nil
            fileSource?.cancel()
            fileSource = nil
            file = nil
            synced = nil
        }
    }

    private func start(_ folder: URL) {
        self.folder = folder
        let file = folder.appendingPathComponent(SettingsFile.name)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleWrite()
        }
        queue.async { [self] in
            self.file = file
            connect()
        }
    }

    private func connect() {
        guard let file else {
            return
        }
        folderSource = makeSource(for: file.deletingLastPathComponent(), events: .write) { [weak self] in
            self?.watchFile()
            self?.applyFile()
        }
        guard folderSource != nil else {
            return
        }
        watchFile()
        if FileManager.default.fileExists(atPath: file.path) {
            applyFile()
        } else {
            writeFile()
        }
    }

    private func scheduleWrite() {
        queue.async { [self] in
            pendingWrite?.cancel()
            let write = DispatchWorkItem { [weak self] in
                guard let self else {
                    return
                }
                pendingWrite = nil
                if folderSource == nil {
                    connect()
                } else {
                    writeFile()
                }
            }
            pendingWrite = write
            queue.asyncAfter(deadline: .now() + writeDelay, execute: write)
        }
    }

    private func writeFile() {
        guard let file else {
            return
        }
        let settings = SettingsFile.folderSettings(SettingsFile.exported(from: defaults, domain: domain))
        if let current = try? SettingsFile.read(from: file), NSDictionary(dictionary: current).isEqual(to: settings) {
            synced = settings
            return
        }
        do {
            try SettingsFile.encoded(settings).write(to: file, options: .atomic)
            synced = settings
            writes += 1
        } catch {
            print("Couldn't write \(file.path): \(error.localizedDescription)")
        }
    }

    private func applyFile() {
        guard let file, let settings = (try? SettingsFile.read(from: file)).map(SettingsFile.folderSettings),
              synced.map({ !NSDictionary(dictionary: $0).isEqual(to: settings) }) ?? true
        else {
            return
        }
        synced = settings
        guard !NSDictionary(dictionary: settings).isEqual(to: SettingsFile.folderSettings(SettingsFile.exported(from: defaults, domain: domain))) else {
            return
        }
        DispatchQueue.main.async { [self] in
            guard folder?.appendingPathComponent(SettingsFile.name).path == file.path else {
                return
            }
            SettingsFile.replace(with: settings, in: defaults, domain: domain)
        }
    }

    private func watchFile() {
        fileSource?.cancel()
        fileSource = file.flatMap { file in
            makeSource(for: file, events: [.write, .extend]) { [weak self] in
                self?.applyFile()
            }
        }
    }

    private func makeSource(
        for url: URL,
        events: DispatchSource.FileSystemEvent,
        handler: @escaping () -> Void
    ) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            return nil
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: queue)
        source.setEventHandler(handler: handler)
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        return source
    }
}
