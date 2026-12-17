# Kowloon's Gate — Recompiled

<a href="https://recomplauncher.com/game/kowloonsgaterecomp"><picture><source media="(prefers-color-scheme: dark)" srcset="https://recomplauncher.com/assets/press/launcher/badge-light.svg"><img alt="Get it on RecompLauncher" src="https://recomplauncher.com/assets/press/launcher/badge-dark.svg" height="48"></picture></a>

A native PC build of *Kowloon's Gate - Kowloon Fuusuiden* (九龍風水傳;
PlayStation, Japan, 1997, 4 discs, SLPS-00669 to SLPS-00672). The game's MIPS
executable is statically recompiled to C by
[psxrecomp](https://github.com/RetroPortingToolKit/psxrecomp) and linked
against a runtime that stands in for the console hardware. It is an ordinary
Windows program, not an emulator.

**This repository contains no game data.** No disc images, no extracted
executables, no BIOS, no recompiled code. You build everything from your own
copy of the game.

## Status

| Area | State |
| --- | --- |
| Boot, logos, opening movie (STR/MDEC) | works |
| Title screen, memory card check, new game | works |
| Intro movie, briefing scene, dialogue, first-person exploration | works in scripted tests |
| Sound (movie audio, in-game ambience) | plays |
| Memory card saves | the card check reads a blank card correctly; saving not yet tested |
| Discs 2 to 4 | the build plays all four (same executable); reaching a disc change not yet tested |
| Long unattended soak | see `work` notes; 100,000-frame attract run |
| English translation (optional mod, your own patch files) | works: menus, subtitles, dialogue, exploration; disc swaps tested |
| Wide / ultrawide screens | 4:3 picture (pre-rendered art); optional Ambient Side Fill for the bars |
| Fullscreen | Alt+Enter / Ctrl+F |
| Platforms | Windows 10/11 x64 only so far |

All four discs carry the same executable (`SLPS_006.69` to `SLPS_006.72` are
byte-identical), so one build plays the whole set. The game streams areas,
movies and sound from the disc image at run time.

## Quick start: release kit (Windows 10/11 x64)

The [Releases](https://github.com/unbalanced69/KowloonsGateRecomp/releases)
page has a build kit, `KowloonsGate-<version>-Windows-x64-kit.zip`. Like this
repository it holds no game code (and no part of the English translation); it
builds the game from your discs without Git or any manual setup.

1. Unzip it to a short path, for example `C:\Games\KowloonsGate`.
2. Run **Build Kowloon's Gate.bat** and select all four `.cue` files at once
   (hold Ctrl; any order, see the disc requirements below). The first run
   downloads the RetroPorting toolchain (about 200 MB, checked by SHA-256)
   into the kit's `toolchain\` folder, then runs `scripts\setup.ps1`.
3. Start the game with the **Kowloon's Gate** shortcut the build made (in the
   kit folder, and on the desktop if you said yes).

The build copies just what the game needs into the kit's `KowloonsGate\`
folder (`scripts\make_play_folder.ps1`); your settings live there, and the
shortcut keeps memory cards in `%APPDATA%\kowloons-gate-recomp\`. Running the
build again replaces the game files and keeps your settings. The folder holds
code compiled from your discs: it is for your own use, do not share it. For
English, see [English translation](#english-translation-optional-mod).

### RecompLauncher

[RecompLauncher](https://recomplauncher.com/game/kowloonsgaterecomp) reads
`recomplauncher.json` at the top of the kit. Its Easy Setup asks for the four
`.cue` files, checks their serials, then runs the build as a windowless setup
step (`Build Kowloon's Gate.bat -Prepare`). The build runs again after each new
release; otherwise it finishes at once.

- Play goes straight into the game. To use the English translation, side fill,
  controls or video options, set **Kowloon's Gate's own window** to *Show it
  first* on the game's page.
- Memory cards are in the game's `recompdata\saves` folder, and the prepared
  translation in `recompdata\cache`. To use cards from the shortcut version,
  copy them from `%APPDATA%\kowloons-gate-recomp`.
- Windows only, like the kit. The setup step has not been tried under Proton.

### Publishing a release (maintainers)

1. Bump `VERSION` and commit.
2. Tag `v<VERSION>` and push the tag. `.github/workflows/release.yml` checks
   out the repo with its submodules, runs `scripts/package_kit.py` (which
   refuses to package anything that looks like game data, or the translation's
   `.xdelta` files) and publishes the kit zip as a GitHub Release. Running the
   workflow by hand from the Actions tab builds the zip as a workflow artifact
   without releasing.

`python scripts/package_kit.py` builds the same zip locally into `dist\`.

The rest of this file is for building from a git checkout.

## Requirements (Windows 10/11 x64)

- Your own dump of *Kowloon's Gate - Kowloon Fuusuiden (Japan, Asia)
  (Shokai Genteiban)*, all four discs as `.cue` + `.bin`. SHA-1 of each disc's
  data track:
  - Disc 1 (Byakko): `46cff0a395c33b4193edd707ab28f3caeae454a5`
  - Disc 2 (Genbu): `d7ffee5587786983ad8bbff623c9244c42d1f65f`
  - Disc 3 (Suzaku): `9888043e5523e575ce117dff0de7343210b4023c`
  - Disc 4 (Seiryuu): `418bc91bd4efb1ed0d7f45caeaa15f7f7854a431`
- Git for Windows: `winget install Git.Git`
- The RetroPorting toolchain (clang, CMake, Ninja, Python, SDL3): download
  `cmake-clang-v1-windows-x64.zip` from
  [RetroPorting-Toolchains releases](https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases)
  and unzip it to `%USERPROFILE%\retcomm-toolchain` (or set
  `PSXRECOMP_TOOLCHAIN_DIR`).
- Several GB of free disk and 8 GB+ RAM.

No BIOS dump is needed: the build uses the bundled open-source OpenBIOS.

## Build

```powershell
git clone --recurse-submodules <this repository>
cd KowloonsGateRecomp
powershell -ExecutionPolicy Bypass -File scripts\install-hooks.ps1
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 "D:\Games\...(Disc 1) (Byakko) (Shokai Genteiban).cue" "...(Disc 2)...cue" "...(Disc 3)...cue" "...(Disc 4)...cue"
```

`setup.ps1` builds the recompiler, checks your discs against the known
release, extracts the executable into `disc\` and checks its SHA-1,
recompiles it into `generated\`, builds the game into `build-release\`, and
records where your discs are so the game can stream from them and switch
discs. Discs 2 to 4 are optional at setup time; any order works (each disc is recognised by its data track). All
of those folders are gitignored.

| Variable | Effect |
| --- | --- |
| `JOBS` | build parallelism. Default: one job per 4 GB of RAM. Too many jobs runs out of memory, and the compiler then dies without a message. |
| `KG_SKIP_VERIFY=1` | skip the SHA-1 checks (other revisions; untested) |
| `PSXRECOMP_FRAMEWORK` | build against another psxrecomp checkout |
| `PSXRECOMP_TOOLCHAIN_DIR` | toolchain location |
| `BUILD_DIR` | build folder (default `build-release`) |

## Play

```powershell
.\KowloonsGate.ps1
```

The launcher window opens first (settings, controls, BIOS/disc check). Press
Play. Pass `--no-launcher` to go straight into the game.

| Variable | Effect |
| --- | --- |
| `KG_DISC` | disc image to start from (default: Disc 1 as `setup.ps1` recorded it) |
| `KG_MEMCARD_DIR` | memory card folder (default `%APPDATA%\kowloons-gate-recomp`) |

This is the Japanese release: Circle confirms, Start leaves the title screen.

## Controls

Keyboard (rebind in the launcher's Controls page or `build-release\keybinds.ini`):

| PlayStation | Key |
| --- | --- |
| D-pad | Arrow keys |
| Cross / Circle / Square / Triangle | X / S / Z / A |
| L1 / R1 / L2 / R2 | Q / W / E / R |
| Start / Select | Enter / Right Shift |

Gamepads are picked up through SDL's game-controller database (Xbox,
DualShock/DualSense, Switch Pro and others) and map by position.

## Saves

Memory cards are standard 128 KB raw images (`.mcd`), readable by emulators,
stored in `%APPDATA%\kowloons-gate-recomp` unless `KG_MEMCARD_DIR` says
otherwise. They are created on first use.

## Options

Runtime command-line options (pass through `KowloonsGate.ps1`):

| Option | Effect |
| --- | --- |
| `--no-launcher` | skip the launcher |
| `--disc <cue>` | disc image |
| `--memcard-dir <dir>` | memory card folder |
| `--renderer software\|opengl\|vulkan` | renderer |
| `--capture-out <dir> --capture-every N --exit-at-frame N` | unattended run in a hidden window: write frames as PNG and exit |
| `--capture-wav <file>` | record the audio output |
| `--input-script <file>` | scripted input: lines of `<frame> BUTTON+BUTTON`, `-` releases |

`scripts\playthrough.ps1 -Out work\run1 -Frames 6000 [-InputScript <file>] [-Wav] [-DebugServer]`
wraps the capture options for debugging runs. `-DebugServer` opens the
runtime's TCP debug server on port 4395.

Volume, internal resolution, filtering and similar settings live in the
launcher and persist in `settings.toml` beside the executable.

## Widescreen and ultrawide screens

Kowloon's Gate can't be shown wider than 4:3. The town, the people in it, the
movies and the menus are pre-rendered 320×240 pictures that the game decodes
from the disc; it draws no 3D scenery of its own. So there is nothing beyond
the picture's edges to reveal, and the framework's widescreen mode has nothing
to widen.

On a wide or ultrawide screen, turn on **Ambient Side Fill** (group Visual) in
the launcher's mod settings. Instead of black bars, the sides show a soft,
darkened glow of the current picture, and the picture itself stays exact. Its
**Brightness** option is Dim, Medium or Bright. It needs the OpenGL renderer,
which is the default.

## English translation (optional mod)

The build can play the game in English using the fan translation released by
Hilltop Works and its translation team (*Kowloon's Gate English Patch*, v1.1;
see [Translation credits](#translation-credits)). The translation is not
included here. You supply the patch, and nothing on your discs is changed.

1. Get the patch zip from the translators' release post,
   [Kowloon's Gate on Hilltop Works' Patreon](https://www.patreon.com/hilltopworks/posts/kowloons-gate-160555525),
   and extract it anywhere. The folder
   must contain `KowloonsGateEnDisc1.xdelta` to `KowloonsGateEnDisc4.xdelta`.
   You don't need DeltaPatcher or patched images.
2. In the launcher's mod settings, turn on **English Translation** (group
   Localization) and pick that folder for **patch**.
3. Press Play. The first launch prepares the translation in about half a
   minute. It writes about 155 MB to
   `%LOCALAPPDATA%\psxrecomp\imports\kowloons-gate-english`, and later
   launches reuse it. Started from RecompLauncher, it goes in the game's
   `recompdata\cache` folder instead.

At launch the mod derives each disc's translated layout from your own disc and
the `.xdelta`. It checks the result against the hashes in
`mods\preloaded\packages\kg.english`, then serves those sectors to the game in
place of the original ones. The patched executable runs from RAM, so you don't
need a rebuild.

The patch's readme says it doesn't work on the Shokai Genteiban release.
Applied this way, it works on that release too: all four `.xdelta` files apply
exactly to the discs listed under Requirements.

Save states made with the translation are kept apart from Japanese ones.
Memory card saves are shared between the two, but mixing them has not been
tested.

### Translation credits

The English translation is entirely the work of its fan translation team,
released through
[Hilltop Works](https://www.patreon.com/hilltopworks/posts/kowloons-gate-160555525).
This port only applies their patch. Thank you to everyone who brought
Kowloon's Gate to English-speaking players:

| Contributor | Role |
| --- | --- |
| _dk | Chinese audio transcription, consultation, Japanese and Chinese translation, playtesting |
| Cargodin | English script adaptation, graphics editing, font editing, Japanese translation, localization direction, project planning |
| Esperknight | Romhacking |
| GriffithVIII | Romhacking, playtesting |
| Hilltop | Romhacking, playtesting, trailer |
| Itsumo | Subtitle timing assistance |
| FightMagicItemRun | Playtesting, graphic consultation, unofficial Access Card design |
| Minkintn | Vietnamese audio transcription, Vietnamese translation |
| Neutronoid | Vietnamese audio transcription, Vietnamese translation |
| Nurvuss | "Bowler Hat Man" dialogue adaptation |
| Sjahu | Linguistics consultation, maps, playtesting |

The team also thanks Gomi_Nasai, Gwendolyn, Mara, PSXCraver, Natividad, Supper
and Yann for their help with playtesting, proofreading, subtitling advice and
resources. Credits are as listed in the patch's *Kowloon's Gate Introductory
Guide*, which also has a gameplay guide, maps, a story encyclopedia and the
team's translation notes. To support their work, see
[Hilltop's Patreon](https://patreon.com/hilltopworks) or
[Ko-fi](https://ko-fi.com/hilltop).

## Contributing

- Never commit game data. The pre-commit hook (`scripts\install-hooks.ps1`)
  refuses disc images, executables, saves, dumps, game archives (`.PAK`,
  `.TBL`, `.TIX`, `.TMX`, ...), anything under `generated\`/`disc\`/`build*\`/
  `work\`, and any file over 2 MB.
- Never edit `generated\`. Fix the seed list (`seeds\ghidra_funcs.txt`),
  `game.toml`, or the framework, then regenerate.
- Framework fixes go to the psxrecomp submodule on branch
  `feature/kowloons-gate-support`; commit and push them there first, then
  commit the new submodule pointer here.

## Legal

Not affiliated with or endorsed by Sony Music Entertainment (Japan), Zeque or
Sony Interactive Entertainment. You must supply your own legally obtained copy
of the game. psxrecomp is licensed under PolyForm Noncommercial 1.0.0 (see
`psxrecomp\LICENSE` and `psxrecomp\PERMISSIONS.md`); this project is
noncommercial.
