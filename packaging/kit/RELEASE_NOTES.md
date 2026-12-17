**Windows 10/11 x64 build kit.** It contains no game code or data: it builds Kowloon's Gate from your own disc images.

1. Download `KowloonsGate-@VERSION@-Windows-x64-kit.zip` and unzip it to a short path (for example `C:\Games\KowloonsGate`).
2. Double-click **Build Kowloon's Gate.bat** and choose all four `.cue` files of *Kowloon's Gate - Kowloon Fuusuiden* (Japan, Asia, Shokai Genteiban, SLPS-00669..00672) in one go (hold Ctrl). The first build downloads the build tools (about 200 MB) and takes a few minutes.
3. Start the game with the **Kowloon's Gate** shortcut (kit folder, or desktop if you said yes). It opens `KowloonsGate\KowloonsGate_Recompiled.exe`: a tidy folder with just the game and your settings. Memory cards go to `%APPDATA%\kowloons-gate-recomp`.

**English:** the kit does not include the fan translation. Get the *Kowloon's Gate English Patch* from [Hilltop Works' release post](https://www.patreon.com/hilltopworks/posts/kowloons-gate-160555525), then in the launcher turn on **English Translation** and pick the folder with the four `.xdelta` files. Credits are in the README.

**RecompLauncher:** install it from [its page](https://recomplauncher.com/game/kowloonsgaterecomp) and Easy Setup asks for the four discs, builds the game and starts it.

Git and other installs are not needed. Updating: see `START_HERE.txt` to keep your settings.

**New in 0.1.2**

- The build works in folders with accented or non-English letters (for example `C:\Users\José`).

**New in 0.1.1:** RecompLauncher support. The zip is now named `-Windows-x64-kit`, and building a new kit over an old one, or after moving the folder, starts clean.
