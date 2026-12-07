# ROM Room for iOS

ROM Room for iOS is the standalone iPhone and iPad port of the desktop app. It supports single-player games with touch controls and can use one controller through WebKit’s Gamepad API.

## Run with Xcode

1. Open `ios/ROM Room.xcodeproj` in Xcode 16.1 or later.
2. Select the **ROM Room** scheme and an iPhone or iPad with iOS 17 or later.
3. For a physical device, select your team under **Signing & Capabilities** and assign an available bundle identifier if needed.
4. Run the app and select **Import ROM** to choose a game from Files.

To build from the command line from the repository root:

```sh
xcodebuild -project 'ios/ROM Room.xcodeproj' -scheme 'ROM Room' \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

## Install on a connected iPhone

Connect the iPhone, trust the Mac, and enable **Developer Mode**. Select an Apple development team under **Signing & Capabilities** and make sure the provisioning profile includes the phone.

Quit Xcode and run these commands from the repository root. Replace the example identifier with one from the first command.

```sh
./ios/deploy.sh
./ios/deploy.sh '<device identifier>'
```

The script builds a signed release for the generic iOS destination and installs it with `devicectl`, bypassing Xcode’s **Run** action and debugger symbol-copy step. Open ROM Room from the iPhone’s Home Screen. Set `ROM_ROOM_TEAM_ID` or `ROM_ROOM_BUNDLE_ID` to override the project’s signing settings for a run.

## Package an IPA

Once a signed Release build exists under `ios/DerivedData`, run `./ios/package-ipa.sh` to create `ios/build/ROM Room.ipa`. Packaging needs no connected device and preserves the build’s signing and provisioning profile. The development IPA can be installed on devices covered by that profile.

## Play

ROM Room copies imported files into its library. It suggests a console for recognizable file extensions. For a ZIP, 7z, or an ambiguous disc image, choose a console in the game’s options. When a disc uses a CUE or CCD with separate tracks, import a ZIP containing the descriptor and all of its tracks. Use **Choose BIOS** in the same options screen when a game needs firmware.

Tap **Play**, then **Start Game**. Use the emulator menu for save states and **Library** to return to your games. In-game saves and save states are stored by the app. Use your own ROM and BIOS files.

The port uses the desktop app’s stable [EmulatorJS 4.2.3 release](https://github.com/EmulatorJS/EmulatorJS/releases/tag/v4.2.3). The player downloads runtime and core assets from its CDN. ROM and BIOS data are served to the embedded player over the device’s loopback interface. PSP and DOS require threaded WebAssembly, and PSP also requires WebGL 2. Core performance and controller compatibility depend on the device and WebKit version.
