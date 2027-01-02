import Combine
import Foundation

public final class SettingsStore: ObservableObject {
    @Published public var settings: AppSettings {
        didSet {
            if autoSave {
                scheduleAsyncSave()
            }
        }
    }

    public let storageDirectory: URL
    public let settingsFileURL: URL
    private let autoSave: Bool
    private let ioQueue = DispatchQueue(label: "com.chengying.settings.io", qos: .utility)
    private var pendingSaveWorkItem: DispatchWorkItem?

    public static var defaultStorageDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("ChengYing", isDirectory: true)
    }

    public init(storageDirectory: URL? = nil, autoSave: Bool = true) {
        let dir = storageDirectory ?? Self.defaultStorageDirectory
        self.storageDirectory = dir
        self.settingsFileURL = dir.appendingPathComponent("settings.json")
        self.autoSave = autoSave

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: settingsFileURL),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }
    }

    private func scheduleAsyncSave() {
        pendingSaveWorkItem?.cancel()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        let dir = storageDirectory
        let fileURL = settingsFileURL
        let workItem = DispatchWorkItem {
            Self.writeData(data, directory: dir, fileURL: fileURL)
        }
        pendingSaveWorkItem = workItem
        ioQueue.asyncAfter(deadline: .now() + 0.15, execute: workItem)
    }

    public func save() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        let dir = storageDirectory
        let fileURL = settingsFileURL
        ioQueue.sync {
            Self.writeData(data, directory: dir, fileURL: fileURL)
        }
    }

    private static func writeData(_ data: Data, directory: URL, fileURL: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort persistence
        }
    }

    public func resetAll() {
        settings = AppSettings()
        save()
    }

    public func resetShortcuts() {
        settings.shortcuts = ShortcutBinding.defaultBindings
        save()
    }

    public func addFavoriteColor(_ color: CodableColor) {
        if !settings.favoriteColors.contains(color) {
            settings.favoriteColors.append(color)
        }
    }

    public func removeFavoriteColor(_ color: CodableColor) {
        settings.favoriteColors.removeAll(where: { $0 == color })
    }

    public func saveBackgroundPreset(name: String, configuration: BackgroundConfiguration) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = settings.backgroundPresets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            settings.backgroundPresets[idx].configuration = configuration
        } else {
            settings.backgroundPresets.append(BackgroundPreset(name: trimmed, configuration: configuration))
        }
    }

    public func deleteBackgroundPreset(id: UUID) {
        settings.backgroundPresets.removeAll(where: { $0.id == id })
    }
}
