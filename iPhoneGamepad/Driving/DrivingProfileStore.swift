import Combine
import Foundation

/// Persists driving profiles separately from the Standard Controller layout and settings.
@MainActor
final class DrivingProfileStore: ObservableObject {
    static let storageKey = "Driving.profiles"
    /// Unreadable data is kept here instead of being silently overwritten.
    static let unreadableBackupKey = "Driving.profiles.unreadable"

    @Published private(set) var archive: DrivingProfileArchive
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
        let loaded = DrivingProfileArchive.load(from: stored)
        if loaded.recovered, let stored { defaults.set(stored, forKey: Self.unreadableBackupKey) }
        archive = loaded.archive
    }

    var profiles: [DrivingProfile] { archive.profiles }
    var selected: DrivingProfile { archive.selected }

    func select(_ id: UUID) { mutate { $0.select(id) } }
    func update(_ profile: DrivingProfile) { mutate { $0.update(profile) } }
    func add(from template: DrivingTemplate) { mutate { $0.add(from: template) } }
    func duplicate(_ id: UUID) { mutate { $0.duplicate(id) } }
    func rename(_ id: UUID, to name: String) { mutate { $0.rename(id, to: name) } }
    func delete(_ id: UUID) { mutate { $0.delete(id) } }

    private func mutate(_ change: (inout DrivingProfileArchive) -> Void) {
        var next = archive
        change(&next)
        guard next != archive else { return }
        archive = next
        if let data = next.encoded() { defaults.set(data, forKey: Self.storageKey) }
    }
}
