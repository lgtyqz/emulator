import Foundation

struct GameSystem: Identifiable, Equatable {
    let id: String
    let name: String
    let shortName: String
    let family: String
    let extensions: [String]
    var needsThreads: Bool { id == "psp" || id == "dos" }

    private init(_ id: String, _ name: String, _ shortName: String, _ family: String, _ extensions: String = "") {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.family = family
        self.extensions = extensions.split(separator: " ").map(String.init)
    }

    // System identifiers and extension mappings follow the desktop catalog.
    static let all: [Self] = [
        .init("nes", "Nintendo Entertainment System", "NES", "Nintendo", "nes fds unf unif"),
        .init("snes", "Super Nintendo", "SNES", "Nintendo", "smc sfc fig swc bsx"),
        .init("gb", "Game Boy / Game Boy Color", "GB / GBC", "Nintendo", "gb gbc"),
        .init("gba", "Game Boy Advance", "GBA", "Nintendo", "gba"),
        .init("n64", "Nintendo 64", "N64", "Nintendo", "n64 z64 v64"),
        .init("nds", "Nintendo DS", "NDS", "Nintendo", "nds"),
        .init("segaMD", "Sega Genesis / Mega Drive", "Genesis", "Sega", "md gen smd sg"),
        .init("segaMS", "Sega Master System", "Master System", "Sega", "sms"),
        .init("segaGG", "Sega Game Gear", "Game Gear", "Sega", "gg"),
        .init("sega32x", "Sega 32X", "32X", "Sega", "32x"),
        .init("segaCD", "Sega CD", "Sega CD", "Sega"),
        .init("segaSaturn", "Sega Saturn", "Saturn", "Sega"),
        .init("psx", "Sony PlayStation", "PlayStation", "Sony", "ccd"),
        .init("psp", "PlayStation Portable", "PSP", "Sony", "cso"),
        .init("atari2600", "Atari 2600", "Atari 2600", "Atari", "a26"),
        .init("a5200", "Atari 5200", "Atari 5200", "Atari", "a52"),
        .init("atari7800", "Atari 7800", "Atari 7800", "Atari", "a78"),
        .init("lynx", "Atari Lynx", "Lynx", "Atari", "lnx"),
        .init("jaguar", "Atari Jaguar", "Jaguar", "Atari", "j64 jag"),
        .init("arcade", "Arcade (FinalBurn Neo)", "Arcade", "Computers & Arcade"),
        .init("mame2003", "MAME 2003", "MAME 2003", "Computers & Arcade"),
        .init("c64", "Commodore 64", "C64", "Computers & Arcade", "d64 t64 prg"),
        .init("amiga", "Commodore Amiga", "Amiga", "Computers & Arcade", "adf adz dms"),
        .init("dos", "DOS", "DOS", "Computers & Arcade", "exe"),
        .init("3do", "3DO", "3DO", "Other"),
        .init("vb", "Virtual Boy", "Virtual Boy", "Other", "vb vboy"),
        .init("coleco", "ColecoVision", "ColecoVision", "Other", "col cv"),
        .init("pce", "PC Engine / TurboGrafx-16", "PC Engine", "Other", "pce"),
        .init("ngp", "Neo Geo Pocket", "Neo Geo Pocket", "Other", "ngp ngc"),
        .init("ws", "WonderSwan", "WonderSwan", "Other", "ws wsc")
    ]

    static let families = all.map(\.family).reduce(into: [String]()) { families, family in
        if !families.contains(family) { families.append(family) }
    }

    static func named(_ id: String?) -> Self? {
        all.first { $0.id == id }
    }

    static func detect(_ url: URL) -> Self? {
        let fileExtension = url.pathExtension.lowercased()
        return all.first { $0.extensions.contains(fileExtension) }
    }

    static func accepts(_ url: URL) -> Bool {
        !["3ds", "3dsx", "cci", "cia", "cxi", "app"].contains(url.pathExtension.lowercased())
    }
}
