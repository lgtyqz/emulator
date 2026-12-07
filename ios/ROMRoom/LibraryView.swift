import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var showImporter = false
    @State private var importing = false
    @State private var selectedGame: Game?
    @State private var pendingPlay: Game?
    @State private var launch: PlayerLaunch?
    @State private var pendingRemoval: Game?

    var body: some View {
        NavigationStack {
            Group {
                if library.games.isEmpty {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "gamecontroller")
                    } description: {
                        Text("Import a ROM from Files to start playing.")
                    } actions: {
                        Button("Import ROM") { showImporter = true }
                            .buttonStyle(.borderedProminent)
                            .tint(RoomTheme.accent)
                            .foregroundStyle(.black)
                            .disabled(importing)
                    }
                } else {
                    gameList
                }
            }
            .background(RoomTheme.background)
            .navigationTitle("ROM Room")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if importing {
                        ProgressView().accessibilityLabel("Importing ROM")
                    } else if !library.games.isEmpty {
                        Button { showImporter = true } label: {
                            Label("Import ROM", systemImage: "plus")
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], onCompletion: importROM)
        .sheet(item: $selectedGame, onDismiss: launchPendingGame) { game in
            GameDetails(id: game.id) { updated in
                pendingPlay = updated
                selectedGame = nil
            }
        }
        .fullScreenCover(item: $launch) { session in
            PlayerView(launch: session) {
                perform { try library.markPlayed(session.game.id) }
            }
        }
        .confirmationDialog(
            "Remove game?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { game in
            Button("Remove \(game.title)", role: .destructive) {
                perform { try library.remove(game.id) }
            }
        } message: { _ in
            Text("This removes the imported copy from your library.")
        }
        .alert("ROM Room", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.error ?? "")
        }
    }

    private var gameList: some View {
        List {
            Section {
                ForEach(library.games) { game in
                    HStack(spacing: 8) {
                        Button {
                            if game.system == nil { selectedGame = game } else { play(game) }
                        } label: {
                            GameRow(game: game)
                        }
                        .buttonStyle(.plain)

                        Button { selectedGame = game } label: {
                            Image(systemName: "ellipsis")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Options for \(game.title)")
                    }
                    .padding(.vertical, 5)
                    .listRowBackground(RoomTheme.panel)
                    .swipeActions {
                        Button(role: .destructive) { pendingRemoval = game } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("Library")
                    .textCase(nil)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .scrollContentBackground(.hidden)
        .listStyle(.insetGrouped)
    }

    private func importROM(_ result: Result<URL, Error>) {
        importing = true
        Task {
            defer { importing = false }
            do {
                selectedGame = try await library.importROM(result.get())
            } catch {
                library.error = error.localizedDescription
            }
        }
    }

    private func launchPendingGame() {
        guard let game = pendingPlay else { return }
        pendingPlay = nil
        play(game)
    }

    private func play(_ game: Game) {
        perform { launch = try library.launch(game) }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { library.error = error.localizedDescription }
    }
}

private struct GameRow: View {
    let game: Game

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "gamecontroller")
                .font(.title3.weight(.semibold))
                .foregroundStyle(RoomTheme.accent)
                .frame(width: 47, height: 47)
                .background(RoomTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(game.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(game.system?.shortName ?? "Choose a console")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct GameDetails: View {
    let id: UUID
    let play: (Game) -> Void

    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showBIOSImporter = false
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            if let game = library.games.first(where: { $0.id == id }) {
                Form {
                    Section {
                        LabeledContent("File", value: game.name)
                        LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(game.byteCount), countStyle: .file))
                        NavigationLink {
                            SystemPicker(selection: game.systemID) { system in
                                apply { try library.setSystem(system.id, for: id) }
                            }
                        } label: {
                            LabeledContent("Console", value: game.system?.shortName ?? "Choose")
                        }
                    }

                    Section {
                        if let bios = game.bios { LabeledContent("BIOS", value: bios.name) }
                        Button(game.bios == nil ? "Choose BIOS…" : "Replace BIOS…") { showBIOSImporter = true }
                            .disabled(importing)
                        if game.bios != nil {
                            Button("Remove BIOS", role: .destructive) { apply { try library.removeBIOS(from: id) } }
                                .disabled(importing)
                        }
                    } header: {
                        Text("Firmware")
                    } footer: {
                        Text("Some consoles require a BIOS file.")
                    }
                }
                .navigationTitle(game.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(importing) }
                    ToolbarItem(placement: .confirmationAction) {
                        if importing {
                            ProgressView().accessibilityLabel("Importing BIOS")
                        } else {
                            Button("Play") { play(game) }
                                .fontWeight(.semibold)
                                .disabled(game.system == nil)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(importing)
        .fileImporter(isPresented: $showBIOSImporter, allowedContentTypes: [.item]) { result in
            importing = true
            Task {
                defer { importing = false }
                do { try await library.importBIOS(result.get(), for: id) } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .alert("ROM Room", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func apply(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }
}

private struct SystemPicker: View {
    let selection: String?
    let select: (GameSystem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            ForEach(GameSystem.families, id: \.self) { family in
                let systems = GameSystem.all.filter { system in
                    system.family == family && (query.isEmpty
                        || system.name.localizedCaseInsensitiveContains(query)
                        || system.shortName.localizedCaseInsensitiveContains(query))
                }
                if !systems.isEmpty {
                    Section(family) {
                        ForEach(systems) { system in
                            Button {
                                select(system)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(system.name).foregroundStyle(.primary)
                                    Spacer()
                                    if system.id == selection {
                                        Image(systemName: "checkmark")
                                            .accessibilityLabel("Selected")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Choose Console")
        .searchable(text: $query, prompt: "Search consoles")
    }
}
