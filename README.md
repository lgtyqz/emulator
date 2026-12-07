# ROM Room

ROM Room is a small desktop launcher that wraps [EmulatorJS](https://emulatorjs.org/). Drop in a ROM, let the app detect its console, and switch games or emulator cores without restarting Electron.

## Run it

```bash
npm install
npm start
```

Development and packaging require Node.js 22.12 or newer.

The EmulatorJS runtime is loaded from its CDN the first time a core is used, so an internet connection is required for first launch. Most solo systems use the stable runtime; Nintendo 3DS and NetPlay use a pinned prerelease. Runtime assets are then cached by Chromium. Your ROM files stay on your computer and are streamed through a private app protocol; ROM paths are never exposed to the web page.

## What is included

- Native file picker and drag-and-drop importing
- Automatic console detection for common ROM extensions
- Experimental Nintendo 3DS support through EmulatorJS's Azahar core (threaded WebAssembly)
- Local multiplayer defaults for two gamepads or two players sharing a keyboard
- Experimental LAN and internet NetPlay with app-to-app invitations
- Manual console override, including ambiguous disc formats
- Persistent recent-game library
- Optional per-launch BIOS selection
- Isolated EmulatorJS player that can be replaced without reloading the app
- Portable distribution builds for macOS, Windows, and Linux

## Commands

```bash
npm start       # launch the app
npm test        # run unit, signaling, tunnel, and console-detection tests
npm run test:webgl # verify framebuffer reads in real WebGL 2 (no ROM needed)
npm run prepare:netplay # fetch and verify cloudflared for this computer
npm run pack    # create an unpacked application
npm run dist    # create a portable artifact for the current platform
```

Portable builds are emitted to `dist/`: a ZIP containing the app bundle on macOS, a single portable executable on Windows, and an AppImage on Linux. No installer is created. Windows NetPlay invitation links follow the current location of the portable executable; launch the app once again after moving it to refresh that association.

## ROMs and BIOS files

No games or BIOS files are included. Only use game and firmware files you are legally permitted to use. BIOS requirements vary by console and core.

Nintendo 3DS games must be decrypted dumps supported by Azahar. ROM Room recognizes `.3ds`, `.cci`, `.cia`, `.cxi`, and `.app` files; `.3dsx` homebrew executables are not supported by the current EmulatorJS core.

3DS support is experimental and requires threaded WebAssembly, cross-origin isolation, and WebGL 2. Kirby Battle Royale has been checked through its opening screens and intro; sustained gameplay and save persistence remain unverified. Native Azahar compatibility ratings do not guarantee the same results in this WebAssembly build. Before relying on a title, check both screens, controls and touch input, audio, sustained gameplay, and saving and reloading after restarting the app.

The 3DS player includes a WebGL compatibility fix for Azahar's destination-color reads during min/max blending: it snapshots the color attachment before sampling it, avoiding an invalid framebuffer/texture feedback loop. This fixes the affected draw but has not demonstrated a performance improvement; instrumented opening-animation samples remained around 1–2 FPS. `npm run test:webgl` checks actual rendered pixels and graphics errors in a temporary Electron window without loading a ROM or changing your app profile. The check intentionally produces one feedback-loop error before verifying that the corrected draw succeeds.

## Local multiplayer

EmulatorJS assigns compatible connected gamepads to Player 1 and Player 2. The default keyboard layout for Player 1 is the EmulatorJS layout; Player 2 uses `I/J/K/L` for up/left/down/right, `F/G/H/T` for B/Y/A/X, `C/B` for Select/Start, and `Y/U` for L/R. If controls were configured before these defaults were added, open **Controller Settings** in the player and choose **Reset** once.

The original SNES version of Kirby Super Star activates its second player during gameplay rather than at boot. Give Kirby a copy ability, create a helper, and then press any Player 2 action key to take control of the helper.

## Experimental NetPlay

Launch a game, choose **NetPlay**, and host either on the same network or through a temporary Cloudflare Quick Tunnel. Send the generated link or code to another ROM Room user. The guest opens **NetPlay → Join**, pastes the invitation, and chooses their own exact copy of the ROM. ROM and BIOS bytes are never included in an invitation or served by the signaling server.

New invitations automatically create and join a password-protected EmulatorJS room. Treat the invitation as the room credential. The host controls Player 1; guests control subsequent player slots using their usual local controls. EmulatorJS runs the host’s game and streams its video/audio to guests while sending guest inputs back to the host. A guest waits for this connection instead of continuing a separate solo game. The globe menu remains available for chat and room controls. Older invitations still require manually joining through that menu. Required BIOS files remain local and must be selected separately by every participant.

NetPlay uses the pinned EmulatorJS `4.3.0-pre` runtime because the feature is not present in stable 4.2.3. It is experimental. Internet signaling uses Cloudflare under its terms and privacy policy; Quick Tunnels are temporary and have no SLA. WebRTC is encrypted, but traffic can traverse the public TURN relay when a direct peer connection cannot be established. If the tunnel fails, a reachable LAN invitation remains available.

The first development launch downloads only the cloudflared 2026.8.3 artifact for the current platform and verifies its committed SHA-256 checksum. Packaging does the same for the target platform. Supported targets are macOS x64/arm64, Linux x64/arm64, and Windows x64. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for license and service notices.

## EmulatorJS versions

Solo play uses `https://cdn.emulatorjs.org/4.2.3/data/` except for Nintendo 3DS, which uses `https://cdn.emulatorjs.org/4.3.0-pre/data/` because Azahar is unavailable in 4.2.3. NetPlay also uses the pinned `4.3.0-pre` runtime. Each launch loads its complete matching runtime and core from the same version; cores are not interchangeable between these releases. Both runtimes are loaded only into the isolated player origin.
