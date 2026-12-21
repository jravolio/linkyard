//
//  GeneralTab.swift
//  Browserino
//
//  Created by Aleksandr Strizhnev on 10.06.2024.
//

import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

struct SettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    
    var settings: [String: Any]
    
    init(settings: [String: Any] = [:]) {
        self.settings = settings
    }
    
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.settings = try SettingsFile.decoded(data)
    }
    
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        .init(regularFileWithContents: try SettingsFile.encoded(settings))
    }
}

struct GeneralTab: View {
    @State private var isDefault = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Environment(\.updateSettings) private var updateSettings
    @State private var showingExportPicker = false
    @State private var showingImportPicker = false
    @State private var showingResetConfirmation = false
    @State private var exportDocument = SettingsDocument()
    @AppStorage("showInMenuBar") private var showInMenuBar: Bool = true
    @AppStorage(TrackingParameters.settingKey) private var removeTrackingParameters: Bool = false

    func defaultBrowser() -> String? {
        guard let browserUrl = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https:")!) else {
            return nil
        }
        
        return Bundle(url: browserUrl)?.bundleIdentifier
    }
    
    func exportSettings() {
        exportDocument = SettingsDocument(settings: SettingsFile.exported(from: .standard, domain: SettingsFile.appDomain))
        showingExportPicker = true
    }
    
    func importSettings(from url: URL) {
        do {
            SettingsFile.apply(try SettingsFile.read(from: url), to: .standard)
        } catch {
            print("Failed to import settings: \(error.localizedDescription)")
        }
    }

    static func resetSettings(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where !SettingsFile.isKeptOnThisMac(key) {
            defaults.removeObject(forKey: key)
        }
        defaults.set(true, forKey: BrowserinoImport.doneKey)
    }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    if isDefault {
                        Label("In use", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Make Default") {
                            NSWorkspace.shared.setDefaultApplication(
                                at: Bundle.main.bundleURL,
                                toOpenURLsWithScheme: "http"
                            ) { _ in
                                DispatchQueue.main.async {
                                    isDefault = defaultBrowser() == Bundle.main.bundleIdentifier
                                }
                            }
                        }
                    }
                } label: {
                    Text("Default browser")
                    Text(isDefault
                        ? "Links you click in other apps come to Linkyard first."
                        : "Make Linkyard your default browser so links come to it first.")
                }
                .settingsItem("general.defaultBrowser")
            }

            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { newValue in
                        do {
                            if newValue {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                    .settingsItem("general.launchAtLogin")

                Toggle(isOn: $showInMenuBar) {
                    Text("Show in menu bar")
                    Text("When it's hidden, open Linkyard from Finder to get back to Settings.")
                }
                .settingsItem("general.menuBar")
            }

            if let updateSettings {
                UpdatesSection(settings: updateSettings)
            }

            Section {
                Toggle(isOn: $removeTrackingParameters) {
                    Text("Remove tracking parameters")
                    Text("Takes utm_source, fbclid and similar tags out of links before your rules and the picker see them.")
                }
                .settingsItem("general.trackingParameters")
            }

            Section {
                LabeledContent {
                    HStack {
                        Button("Export…", action: exportSettings)
                        Button("Import…") {
                            showingImportPicker = true
                        }
                    }
                } label: {
                    Text("Back up settings")
                    Text("Browsers, profiles, rules, apps and shortcuts, in a file you can import on another Mac.")
                }
                .settingsItem("general.backup")

                SettingsFolderRow(sync: .shared)

                LabeledContent {
                    Button("Reset…", role: .destructive) {
                        showingResetConfirmation = true
                    }
                } label: {
                    Text("Reset all settings")
                    Text("Removes your browsers, profiles, rules, apps and shortcuts.")
                }
                .settingsItem("general.reset")
            }
        }
        .onAppear {
            isDefault = defaultBrowser() == Bundle.main.bundleIdentifier
        }
        .confirmationDialog("Reset all Linkyard settings?", isPresented: $showingResetConfirmation) {
            Button("Reset", role: .destructive) {
                Self.resetSettings()
            }
        } message: {
            if SettingsFolderSync.shared.folder == nil {
                Text("This can't be undone. Export your settings first if you might want them back.")
            } else {
                Text("This can't be undone, and it also resets your other Macs that keep their settings in this folder. Export your settings first if you might want them back.")
            }
        }
        .fileExporter(
            isPresented: $showingExportPicker,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "linkyard-settings"
        ) { result in
            if case .failure(let error) = result {
                print("Export failed: \(error.localizedDescription)")
            }
        }
        .fileImporter(
            isPresented: $showingImportPicker,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    importSettings(from: url)
                }
            case .failure(let error):
                print("Import failed: \(error.localizedDescription)")
            }
        }
    }
}

struct SettingsFolderRow: View {
    @ObservedObject var sync: SettingsFolderSync

    var body: some View {
        LabeledContent {
            if let folder = sync.folder {
                HStack {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .help(folder.path)
                    Button("Stop", action: sync.stop)
                        .help("Stop keeping settings in this folder")
                }
            } else {
                Button("Choose…", action: chooseFolder)
            }
        } label: {
            Text("Keep settings in a folder")
            Text("Linkyard keeps linkyard-settings.json in this folder up to date and picks up changes made to it on another Mac.")
        }
        .settingsItem("general.settingsFolder")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose a folder to keep Linkyard's settings in, such as one in iCloud Drive or Dropbox."
        let completion = { (response: NSApplication.ModalResponse) in
            if response == .OK, let url = panel.url {
                sync.choose(url)
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}

#Preview {
    PreferencesView()
}
