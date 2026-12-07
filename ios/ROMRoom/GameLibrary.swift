import Combine
import Foundation

struct Game: Codable, Identifiable {
    let id: UUID
    let name: String
    let byteCount: Int
    var systemID: String?
    var bios: BIOS?
    var lastPlayed: Date?

    var system: GameSystem? { GameSystem.named(systemID) }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    var romFileName: String {
        fileExtension.isEmpty ? id.uuidString : "\(id.uuidString).\(fileExtension)"
    }

    var title: String {
        let title = (name as NSString).deletingPathExtension
            .replacingOccurrences(of: "[._\\s]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? name : title
    }
}

struct BIOS: Codable {
    let id: UUID
    let name: String
}

enum LibraryError: LocalizedError {
    case unsupportedROM, emptyFile, chooseSystem, discTracks

    var errorDescription: String? {
        switch self {
        case .unsupportedROM: "ROM Room for iOS doesn’t support Nintendo 3DS files."
        case .emptyFile: "Choose a nonempty file."
        case .chooseSystem: "Select a console before playing this game."
        case .discTracks: "Put the disc descriptor and its track files in one ZIP, then import the ZIP."
        }
    }
}

@MainActor
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [Game] = []
    @Published var error: String?

    private let root: URL
    private var loadFailure: Error?
    private var index: URL { root.appendingPathComponent("library.json") }

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("ROM Room", isDirectory: true)) {
        self.root = root
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: index.path) {
                games = try JSONDecoder().decode([Game].self, from: Data(contentsOf: index))
            }
        } catch {
            loadFailure = error
            self.error = "Couldn’t open the library. \(error.localizedDescription)"
        }
    }

    func importROM(_ source: URL) async throws -> Game {
        guard GameSystem.accepts(source) else { throw LibraryError.unsupportedROM }
        let id = UUID()
        let folder = gameFolder(id)
        let provisional = Game(id: id, name: source.lastPathComponent, byteCount: 0)
        let destination = folder.appendingPathComponent(provisional.romFileName)
        let bytes = try await Task.detached(priority: .userInitiated) {
            try Self.copyImportedFile(source, to: destination)
        }.value
        let game = Game(id: id, name: provisional.name, byteCount: bytes, systemID: GameSystem.detect(source)?.id)
        do {
            try save([game] + games)
            return game
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func importBIOS(_ source: URL, for id: UUID) async throws {
        let bios = BIOS(id: UUID(), name: source.lastPathComponent)
        let destination = biosURL(bios, gameID: id)
        _ = try await Task.detached(priority: .userInitiated) {
            try Self.copyImportedFile(source, to: destination)
        }.value
        do {
            guard let game = games.first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
            try update(id) { $0.bios = bios }
            if let old = game.bios { try? FileManager.default.removeItem(at: biosURL(old, gameID: id)) }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func removeBIOS(from id: UUID) throws {
        let bios = games.first { $0.id == id }?.bios
        try update(id) { $0.bios = nil }
        if let bios { try? FileManager.default.removeItem(at: biosURL(bios, gameID: id)) }
    }

    func setSystem(_ systemID: String?, for id: UUID) throws {
        try update(id) { $0.systemID = systemID }
    }

    func markPlayed(_ id: UUID) throws {
        guard var game = games.first(where: { $0.id == id }) else { return }
        game.lastPlayed = Date()
        try save([game] + games.filter { $0.id != id })
    }

    func remove(_ id: UUID) throws {
        try save(games.filter { $0.id != id })
        try? FileManager.default.removeItem(at: gameFolder(id))
    }

    func launch(_ game: Game) throws -> PlayerLaunch {
        guard let system = game.system else { throw LibraryError.chooseSystem }
        if ["cue", "ccd", "m3u", "toc"].contains(game.fileExtension) { throw LibraryError.discTracks }
        let rom = gameFolder(game.id).appendingPathComponent(game.romFileName)
        let bios = game.bios.map { biosURL($0, gameID: game.id) }
        for file in [rom] + [bios].compactMap({ $0 }) {
            guard FileManager.default.isReadableFile(atPath: file.path) else { throw CocoaError(.fileNoSuchFile) }
        }
        return PlayerLaunch(game: game, system: system, rom: rom, bios: bios)
    }

    private func gameFolder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func biosURL(_ bios: BIOS, gameID: UUID) -> URL {
        gameFolder(gameID).appendingPathComponent("BIOS-\(bios.id.uuidString)")
    }

    private func update(_ id: UUID, _ change: (inout Game) -> Void) throws {
        guard let position = games.firstIndex(where: { $0.id == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var updated = games
        change(&updated[position])
        try save(updated)
    }

    private func save(_ updated: [Game]) throws {
        if let loadFailure { throw loadFailure }
        try JSONEncoder().encode(updated).write(to: index, options: .atomic)
        games = updated
    }

    private nonisolated static func copyImportedFile(_ source: URL, to destination: URL) throws -> Int {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<Int, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            result = Result {
                let values = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0 else {
                    throw LibraryError.emptyFile
                }
                let files = FileManager.default
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: readable, to: destination)
                return size
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
