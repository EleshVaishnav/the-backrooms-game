# The Backrooms Game (macOS Native Launcher)

A macOS AppKit launcher that helps rebuild your own Windows copy of **The Backrooms Game (2019)** (by Pie On A Plate Productions) into a native **Apple Silicon (`arm64`) + Metal** `.app` bundle.

This repository contains **no game files, no game code, and no game assets**. You must supply your own legally obtained copy of `The_Backrooms_Game_Windows_64bit.zip` or its extracted folder.

Built with AI assistance.

## Download (no coding needed)

1. Download **`TheBackroomsPort-v1.0.0-mac-arm64.dmg`** from [Releases](https://github.com/EleshVaishnav/the-backrooms-game/releases/latest).
2. Open the `.dmg` and drag **The Backrooms Port.app** into **Applications**.
3. Open **The Backrooms Port** from **Applications**.

### Fix "Apple could not verify" popup (first launch only)

Because this app is free and not notarized with a paid Apple Developer ID, macOS blocks it once with:
> **"The Backrooms Port" Not Opened** — *Apple could not verify "The Backrooms Port" is free of malware that may harm your Mac or compromise your privacy.*

Pick either option below (you only do this once):

**Option A: System Settings (no Terminal)**
1. Click **Done** on the popup.
2. Open **System Settings > Privacy & Security**.
3. Scroll down to the **Security** section.
4. Click **Open Anyway** next to *"The Backrooms Port" was blocked*.
5. Click **Open Anyway** again and confirm with your password or Touch ID.

**Option B: Terminal (one command)**
```sh
xattr -dr com.apple.quarantine "/Applications/The Backrooms Port.app"
```
Then open **The Backrooms Port** normally. If macOS instead says the app **"is damaged and can't be opened"**, run the same command above.

The `.dmg` contains the **launcher app only** (no game files).

## Why this works natively (and how it differs from Wine/GPTK)

The official 2019 Windows release ships with:
- Windows x86-64 engine binaries (`UnityPlayer.dll`, `The Backrooms Game.exe`)
- DirectX 11 compiled shaders baked into the data files
- Platform-independent C# game logic (`Assembly-CSharp.dll`, Unity `2019.1.6f1` Mono backend)

Instead of translating DirectX 11 calls at runtime with Wine or Rosetta, the native workflow does this once:

1. **Inspect:** Checks the archive or folder for `app.info`, the Unity version (`2019.1.6f1`), the Mono backend (`Assembly-CSharp.dll`), and unexpected native Windows DLLs.
2. **Extract and rip:** Unzips the game and runs **AssetRipper 2.0.0** (`--headless --port`) via its local HTTP API (`/LoadFolder` and `/Export/UnityProject`) to export a Unity project containing the scenes, scripts, meshes, textures, and audio.
3. **Compile natively for Apple Silicon + Metal:** Uses **Unity 6 (`6000.6.12f1`)** with a generated editor script (`Assets/Editor/BackroomsMacBuild.cs`) targeting `BuildTarget.StandaloneOSX`, `OSArchitecture.ARM64`, and `GraphicsDeviceType.Metal`.
4. **Play standalone:** Launches the built `The Backrooms Game.app` directly as a `Mach-O 64-bit executable arm64` binary with optional resolution, fullscreen, and `-force-metal` flags. After the build succeeds, Unity is no longer needed to run the game.

An optional **Game Porting Toolkit (D3DMetal)** fallback is also present in `PipelineService.swift` if `/Applications/Game Porting Toolkit.app` and `gameportingtoolkit-no-hud` are installed. That fallback runs the Windows `.exe` through translation and is **not** native.

## Requirements

- Apple Silicon Mac (`arm64`) running macOS 13 or newer
- Xcode and `xcodegen` (`brew install xcodegen`) to build the launcher app itself
- Your own copy of `The_Backrooms_Game_Windows_64bit.zip` (Unity `2019.1.6f1` Mono build)
- Unity Editor (`2021.2+` for ARM64 macOS builds; tested with `6000.6.12f1`) and a signed-in Unity Personal license for the one-time native compile

## Building the launcher

```sh
git clone https://github.com/EleshVaishnav/the-backrooms-game.git
cd the-backrooms-game
swift generate_assets.swift
xcodegen generate
xcodebuild -project TheBackroomsPort.xcodeproj -scheme TheBackroomsPort -configuration Release -derivedDataPath Build -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- build
```

The built launcher appears at `Build/Build/Products/Release/The Backrooms Port.app`.

`generate_assets.swift` creates the launcher backdrop, blurred settings backdrop, and app icon locally using CoreGraphics and CoreImage.

## Game workflow in the launcher

1. **Choose game files:** Click the **Game files** card and pick `The_Backrooms_Game_Windows_64bit.zip` or its extracted folder. The launcher checks `~/Downloads/The_Backrooms_Game_Windows_64bit.zip` automatically on first launch.
2. **Download AssetRipper:** In **Rebuild Native** mode (or **Game files**), download the macOS ARM64 release (`AssetRipper_mac_arm64.tar.xz`) into `~/Library/Application Support/TheBackroomsPort/Tools/AssetRipper`.
3. **Export Unity project:** The launcher starts AssetRipper in headless server mode, calls `POST /LoadFolder` and `POST /Export/UnityProject`, and exports to `~/Library/Application Support/TheBackroomsPort/UnityProject/ExportedProject`.
4. **Upgrade fixes for Unity 6.6 (manual step for this 2019 build):** When upgrading the exported `2019.1.6f1` project to `6000.6.12f1`, the following edits were required in the exported project before `BackroomsMacBuild.Build` returned exit code `0`:
   - Move aside duplicate/obsolete 2019 DLLs from `Assets/Plugins/`: `Unity.TextMeshPro.dll`, `Unity.Postprocessing.Runtime.dll`, `UnityEngine.SpatialTracking.dll` (referenced removed `UnityEngine.VRModule`), `UnityEngine.Purchasing.dll`, `UnityEngine.XR.LegacyInputHelpers.dll`, `Unity.Analytics.DataPrivacy.dll`, and `Unity.Timeline.dll`.
   - Remap `TextMeshPro` script GUIDs in the exported assets/scenes to Unity 6's `com.unity.ugui` TMP scripts.
   - Add `"com.unity.postprocessing": "3.5.4"` to `Packages/manifest.json` and remap the 12 PostProcessing script GUIDs in `Post Processing Volume Profile.asset`, `PostProcessResources.asset`, and `Main.unity`.
   - Update 3 legacy Standard Assets files: `ForcedReset.cs` (`GUITexture` to `Image`), `SimpleActivatorMenu.cs` (`GUIText` to `Text`), and `EventSystemChecker.cs` (remove `.forceModuleActive = true`).
5. **Build Native App:** Run **Build Native App** to invoke Unity batchmode with `BackroomsMacBuild.Build`. The standalone `.app` is written to `~/Library/Application Support/TheBackroomsPort/Output/The Backrooms Game.app`.
6. **Play:** Switch to **Play** mode and click **Play**. Settings (`⌘,`) configures resolution, fullscreen, and `-force-metal`.

## Installing Unity Editor from terminal

Without Unity Hub, the official Apple Silicon editor package can be installed directly (tested with `6000.6.12f1`):

```sh
curl -L -o ~/Downloads/Unity-6000.6.12f1.pkg "https://download.unity3d.com/download_unity/ab2f669eaf9f/MacEditorInstallerArm64/Unity-6000.6.12f1.pkg"
sudo installer -pkg ~/Downloads/Unity-6000.6.12f1.pkg -target /
```

The launcher checks `/Applications/Unity/Unity.app`, `/Applications/Unity/Unity-*`, and `/Applications/Unity/Hub/Editor/*`.

## Repository layout

- `Sources/AppDelegate.swift` — window, dark appearance, menu bar (`⌘,`, `⌃⌘F`, `⌘Q`)
- `Sources/HomeView.swift` — main two-column glass launcher layout and log panel
- `Sources/Theme.swift` — colors, rounded typography, frosted panels, custom controls with `hitTest` overrides
- `Sources/Models.swift` — modes, build targets, resolution presets, saved paths, device info, persisted log store
- `Sources/ZipInspector.swift` — inspects `.zip` archives and extracted Unity folders
- `Sources/PipelineService.swift` — extraction, AssetRipper headless HTTP client, Unity discovery, `BackroomsMacBuild.cs` generation, Unity batchmode runner, native app launcher, optional GPTK launcher
- `Sources/MainViewController.swift` — coordinates launcher state and primary button actions
- `Sources/GameFilesViewController.swift` — file picker, verification checklist, and pipeline tool actions
- `Sources/SettingsViewController.swift` — launch options and toolchain paths
- `generate_assets.swift` — procedural CoreGraphics/CoreImage artwork generator
- `project.yml` — `xcodegen` specification

## Verified status

Tested on macOS 26.4 (Apple M5, 16 GB):
- Launcher builds with `xcodegen` and `xcodebuild` for `arm64`, passes `codesign --verify --strict`.
- AssetRipper `2.0.0` headless HTTP export succeeded (`507/507` assets exported, `Splash.unity` and `Main.unity`, 92 C# scripts).
- Unity `6000.6.12f1` batchmode build succeeded (exit code `0`) after the Unity 2019-to-6.6 fixes listed above, producing a `279M` `Mach-O 64-bit executable arm64` `.app` that passed `codesign --verify --deep --strict`.

## Limits

- AssetRipper Free exports custom and package shaders as dummy stub shaders (`//DummyShaderTextExporter`). In this game, 28 of 33 materials use Unity's built-in `Standard` shader, which renders natively on Metal, while custom shaders (`SEGI`, `Ellioman_PixelationGrabPass`, `Hidden/Kino/Glitch/*`, and exported `TMP_SDF` stubs) may render incorrectly or flat until replaced with Metal-compatible shader source.
- Visual gameplay verification of the rebuilt `The Backrooms Game.app` has not been automated or recorded yet; only build output, architecture, and code signature were verified.
- The launcher does not automatically perform the Unity 2019-to-6.6 DLL cleanup and GUID remapping steps listed above; those were applied directly to the exported project during testing.
- The optional GPTK launch path (`launchViaGPTK`) is written in code and was not run end-to-end here.
- Only tested against Unity `2019.1.6f1` Mono builds of this game; IL2CPP games and other Unity versions are not supported by this script.
- Ad-hoc signed (`CODE_SIGN_IDENTITY=-`), not notarized by Apple.

## Notice

Not affiliated with or endorsed by Pie On A Plate Productions or Unity Technologies. You are responsible for supplying your own copy of the game files.
