//
//  SettingsFile.swift
//  Browserino
//

import Foundation

enum SettingsFile {
    static let name = "linkyard-settings.json"

    static func isKeptOnThisMac(_ key: String) -> Bool {
        key.hasPrefix("SU") || key == SettingsFolderSync.folderKey || key == AccessibilityPermission.promptedKey
    }

    static func exported(from defaults: UserDefaults) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { key, value in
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
            JSONSerialization.isValidJSONObject([value])
        }
    }

    static func read(from url: URL) throws -> [String: Any] {
        guard let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return settings
    }

    static func apply(_ settings: [String: Any], to defaults: UserDefaults) {
        for (key, value) in settings where !isKeptOnThisMac(key) {
            defaults.set(value, forKey: key)
        }
    }
}

final class SettingsFolderSync: ObservableObject {
    static let shared = SettingsFolderSync(defaults: .standard)
    static let folderKey = "settingsFolderPath"

    @Published private(set) var folder: URL?

    private let defaults: UserDefaults
    private let writeDelay: TimeInterval
    private var defaultsObserver: NSObjectProtocol?

    private let queue = DispatchQueue(label: "io.github.jravolio.Linkyard.settings-folder")
    private var file: URL?
    private var pendingWrite: DispatchWorkItem?
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var writes = 0

    init(defaults: UserDefaults, writeDelay: TimeInterval = 1) {
        self.defaults = defaults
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
            watch(folder)
            if FileManager.default.fileExists(atPath: file.path) {
                applyFile()
            } else {
                writeFile()
            }
        }
    }

    private func scheduleWrite() {
        queue.async { [self] in
            pendingWrite?.cancel()
            let write = DispatchWorkItem { [weak self] in
                self?.writeFile()
            }
            pendingWrite = write
            queue.asyncAfter(deadline: .now() + writeDelay, execute: write)
        }
    }

    private func writeFile() {
        guard let file else {
            return
        }
        let settings = SettingsFile.exported(from: defaults)
        if let current = try? SettingsFile.read(from: file), NSDictionary(dictionary: current).isEqual(to: settings) {
            return
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: file, options: .atomic)
            writes += 1
        } catch {
            print("Couldn't write \(file.path): \(error.localizedDescription)")
        }
    }

    private func applyFile() {
        guard let file, let settings = try? SettingsFile.read(from: file),
              !NSDictionary(dictionary: settings).isEqual(to: SettingsFile.exported(from: defaults))
        else {
            return
        }
        DispatchQueue.main.async { [self] in
            guard folder?.appendingPathComponent(SettingsFile.name).path == file.path else {
                return
            }
            for key in SettingsFile.exported(from: defaults).keys where settings[key] == nil {
                defaults.removeObject(forKey: key)
            }
            SettingsFile.apply(settings, to: defaults)
        }
    }

    private func watch(_ folder: URL) {
        folderSource = makeSource(for: folder, events: .write) { [weak self] _ in
            self?.watchFile()
            self?.applyFile()
        }
        watchFile()
    }

    private func watchFile() {
        fileSource?.cancel()
        fileSource = file.flatMap { file in
            makeSource(for: file, events: [.write, .extend, .delete, .rename]) { [weak self] events in
                if !events.isDisjoint(with: [.delete, .rename]) {
                    self?.watchFile()
                }
                self?.applyFile()
            }
        }
    }

    private func makeSource(
        for url: URL,
        events: DispatchSource.FileSystemEvent,
        handler: @escaping (DispatchSource.FileSystemEvent) -> Void
    ) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            return nil
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: queue)
        source.setEventHandler { [weak source] in
            if let source {
                handler(source.data)
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        return source
    }
}
