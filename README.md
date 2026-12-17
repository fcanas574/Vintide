<p align="center"><img src="assets/logo.svg" width="132" alt="Vintide wave and sunset"></p>
<h1 align="center">Vintide</h1>
<p align="center"><strong>Give each Windows app its own place to run.</strong><br>
A native Mac app and Rust CLI for managing Wine bottles.</p>
<p align="center">
<a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-36d6cf"></a>
<img alt="macOS and Linux" src="https://img.shields.io/badge/macOS%20%2B%20Linux-193458">
<a href="https://github.com/fcanas574/Vintide/releases"><img alt="Preview downloads" src="https://img.shields.io/badge/preview-0.9.0-ff936b"></a>
</p>
<p align="center"><a href="#mac-app">Mac app</a> · <a href="#command-line">Command line</a> · <a href="PERFORMANCE.md">Benchmark</a> · <a href="CONTRIBUTING.md">Contribute</a></p>

Keep an old drawing tool in one bottle and a game in another. Each bottle
has its own C: drive, registry and Wine settings. Install a program once,
then find it in the library or launch it from a script.

On Mac, each bottle appears as a **space**. Vintide offers the [Sikarugir Wine engine 10.0 revision 8](https://github.com/Sikarugir-App/Engines)
first on macOS 14.6 and later, with [Wine Stable](https://github.com/Gcenx/macOS_Wine_builds) as an alternative.
It downloads the engine and required [support libraries](https://github.com/Sikarugir-App/Template) from their publishers.
You can also choose your own Wine executable.
Compatibility depends on your Wine build and the program. Bottles share
your user permissions, so only run software you trust.

## Mac app

On macOS 13 or later, get the [Apple Silicon preview](https://github.com/fcanas574/Vintide/releases)
or build from source with stable [Rust](https://rustup.rs/) and the Xcode command line tools.
The preview is ad hoc signed and macOS may block it. The standard engines and Alloy require Rosetta on Apple silicon.
[Apple ends general Rosetta support after macOS 27](https://developer.apple.com/news?id=w5ngl9k2).
On Apple silicon running macOS 28 or later, Vintide hides these downloads. Running
Windows apps there requires a compatible local build, which we haven't verified.

```sh
git clone https://github.com/fcanas574/Vintide.git
cd Vintide
bash desktop/build.sh
open target/build.noindex/Vintide.app
```

1. Search for a game or choose **Steam**, **Epic Games** or **Windows file…**. Use **I haven’t bought it yet** to compare editions and check for a native Mac version.
2. Review the suggestion or open **Customize**. For Steam and Epic, Vintide favors graphics layers from playable Wine reports on the same chip, then considers other chips. When reports are missing, it starts with DXMT where supported. Local Windows files start with Wine Stable.
3. Start setup. Vintide verifies the engine and graphics downloads, creates a space and checks both Visual C++ runtimes. Follow any Microsoft prompts. Use **Show installer** to bring a window forward.
4. For Steam, let the launcher update, then sign in and install your game. For Epic, sign in when **Epic Library** opens. Vintide never buys a game for you. Community reports are estimates.

### App settings

Open **Vintide → Settings…** with **⌘,**. Choose **Follow macOS** or
select one of the ten included languages. The interface updates immediately.
macOS controls the language of system menus and dialogs.

Automatic update checks are on by default. While Vintide is open, it checks
the latest stable GitHub release once a day. Switch this off in Settings
to check only when you click **Check now**. The request includes the app
version and does not include your library or account details.

On Apple silicon, both daily checks and **Check now** download new versions
by default. Sparkle verifies the signed feed and archive. Quit Vintide to
install the update or choose **Restart now** once your games and downloads
finish. Turn off **Download updates automatically** to decide per version.
Use **View release** for manual installation if macOS blocks replacement.
Users on 0.8.0 or earlier need to install 0.8.1 or later manually once.

### Alloy for DirectX 11 and 12 (experimental)

On Apple silicon with macOS 26.2 through 27, quit the apps in a space and choose
**Engine → Alloy**. Vintide downloads [Alloy](https://github.com/FlakeIdea/alloy-engine/releases)
from its publisher (about 248 MB for the first version, 1.6 GB installed).
It includes Wine 11 and its own DXMT graphics libraries. Start with a spare
space. Changing engines can update Windows settings. Genshin spaces stay separate.

**Settings → Alloy** controls daily checks independently of Vintide app updates.
With automatic updates enabled, Vintide downloads reviewed, signed releases,
checks the archive hash and tests Wine before switching idle spaces. You can
also press **Check now** to fetch and apply an update. The version menu inside
a space lets you pin an installed version or return to **Latest installed**.
Older engines stay on disk. Selecting one changes the engine only and does
not restore Windows settings, games or saves.

### Space settings

Reopen **Guided setup** from **Discover**. Existing spaces retain their settings.
Use **Engine** inside a space to change just that space. The gear menu’s
**Choose default engine** affects spaces that follow the default.
Vintide uses the engine directly, so features specific to the separate Sikarugir wrapper are unavailable. On macOS 26 and later,
controls use Liquid Glass. Earlier versions use standard Mac controls.

### Check game compatibility

Open **Compatibility** or right-click a game and choose **Check compatibility**.
Browse [MacGamingDB](https://macgamingdb.app/) community ratings and select
a title to compare individual reports by chip, play method and graphics layer.
Match the graphics layer to the one selected in your space. Different software versions and settings can affect performance.
A missing report means the game is untested in this database.

Green **Wine** badges mark at least one community report rated Playable
or better using Wine or a recognized Wine graphics layer. The overall rating
can include native Mac and virtual machine results. Open a game to compare the
reports before buying. Steam and Epic actions lead to an existing space or
a setup prompt. **Discover** also links to the official Mac downloads for
the [EA app](https://www.ea.com/ea-app) and [GOG GALAXY](https://www.gog.com/galaxy).

Guided setup and Compatibility use [MacGamingDB’s public API](https://github.com/neo773/macgamingdb/blob/master/openapi.json).
Vintide sends search text as you type and requests reports for visible games by ID.
Opening a game sends its Steam ID, when available, to Steam for platform and
launcher details and to [Wikidata](https://www.wikidata.org/) for Epic and
GOG listings. These community links can be incomplete or outdated. Store
searches open separately and do not imply that a title is available.
Cover art loads from Steam or IGDB. Vintide does not upload your library.
Optional links open Sikarugir discussions on GitHub and a Wine AppDB search
through DuckDuckGo in your browser.

### Choose graphics for a space

When Steam lists DirectX 12 as the Windows minimum, Vintide suggests Sikarugir
with D3DMetal on supported Macs. Vintide remembers positive matches by Steam ID
for 30 days after a store lookup. Hogwarts Legacy is also recognized offline
by Steam ID or title, including in Epic Library. Starting a game through
Vintide can prompt you to review graphics. Starting it inside Steam skips this
check. Your existing space settings stay unchanged until you apply a change.

With **Sikarugir** selected, open a space and click **Graphics**. Choose a
layer and click **Apply** or **Download & Apply**. Fully quit the game and
its launcher, then reopen them through Vintide. Games in a space share its graphics settings. Other spaces keep their choices.

| Layer | What to try it with | First download |
| --- | --- | --- |
| WineD3D | Older Windows apps and games | Built in |
| [DXMT](https://github.com/3Shain/dxmt/releases/tag/v0.81) | 64-bit DirectX 10 and 11 on macOS 15 or later | 34 MB |
| [D3DMetal](https://github.com/Gcenx/game-porting-toolkit/releases/tag/Game-Porting-Toolkit-3.0-3) | Evaluating 64-bit DirectX 11 and 12 games on Apple silicon with macOS 15 or later | 239 MB |
| [DXVK](https://github.com/Gcenx/DXVK-macOS/releases/tag/v1.10.3-20230507-repack) | 32-bit and 64-bit DirectX 10 and 11 via Vulkan | 3 MB |

Vintide verifies each download before installing it locally. Review
[Apple’s Game Porting Toolkit license](https://github.com/user-attachments/files/23971305/License.pdf)
before using D3DMetal. The CLI uses the Wine executable and environment you provide.

### Epic Library

Choose **Epic Games** during setup or **Epic Library** in Discover.
Vintide creates an **Epic Games** space for Windows games and opens your
library directly. The Windows Epic Games Launcher is optional and Vintide
doesn’t download it.

Sign in with Epic to see your Windows games with their cover art. Search
by title or select a cover to install or play a game. Before you confirm,
Vintide shows the installed size, full download size and available space.
Updates and resumed downloads can reuse existing files. Use **•••** on a
game to check compatibility or update it. Downloads continue while you
browse other spaces. Switch to **Apps & Games** for local installations.
Games download into `C:\Vintide Games` inside the space. Choose **Cancel**
then **Cancel download** to stop a transfer and keep partial files. Use **Resume** for
interrupted downloads and **Play** to start
a game with the space’s engine and graphics settings. Some titles require
additional services or a publisher’s launcher.

### Genshin Impact (experimental)

**Apple silicon with macOS 26.4 or later.** In a dedicated Genshin space,
choose **Play · ARM64**. The first launch downloads about 139 MB of
[Wine ARM64 11.22](https://github.com/yaagl/anime-game-wine/releases/tag/wine-11-22-alpha1)
and [DXMT](https://github.com/yaagl/anime-game-wine/releases/tag/dxmt-654f547)
from YAAGL. Vintide checks both archives against pinned SHA-256 hashes.
Visual C++ is installed separately in a private Windows 11 profile inside
the space. The profile reuses your game files. Removing the space also
removes this profile. Choose **Use space engine** from the adjacent menu
to launch with the original settings.

One player reported a steady 60 FPS in the global client on an M5 running
macOS 27.2.1 with this combination. Performance may vary. The M3 has yet
to be tested with ARM64 mode.

In **Discover**, choose **Create space** on the **Genshin Impact** card,
then **Install** to review download size and available storage. No Epic
account is required. Vintide downloads the global Windows client and English
audio from HoYoverse. The Rust helper checks manifests, chunks and files.
**Resume** rechecks partial files. **Update** checks the latest full manifests.

**Play** prepares a Windows 11 Wine profile automatically for new and existing
Genshin spaces. Older installations in a shared Epic space use a per-game
profile so other games keep their settings. No Windows download is required.

Vintide checks the global client’s startup files against its local
`pkg_version` manifest and verifies the 32-bit and 64-bit Visual C++ runtimes
in that space. This works with existing installations. Follow any Microsoft
setup prompts. If the file check fails, use **Update** to repair or update
the game. Verified files are reused.

**Verify game files** checks the installed game and English audio against
HoYoverse’s latest manifests without modifying them. It needs an internet
connection and can take several minutes. If any files differ, **Repair and
update** opens the download review. An older version can also cause differences.

If startup fails, the alert includes the exit code, engine, graphics layer
and macOS version. Exit code 5 alone does not identify a driver failure.

If the alert includes `wdfldr.sys`, keep the installed files. Sikarugir
10.0_8 and Wine Stable 11 both failed before sign-in in our tests. On
supported Macs, try **Play · ARM64** in a dedicated Genshin space.
File verification cannot install a missing Windows driver framework.

For other **exit code 5** failures, use **Verify game files** if offered.
If the scan is clean, keep the installation and check the other details.

- A missing DLL name helps identify a dependency. Include its exact name in a report.
- A game driver error such as `[4,1114,0]` or a missing `wdfldr.sys` points to
  a startup problem that can occur before graphics initialization. If Vintide
  detects local HoYoverse redirects, review your network filters. Vintide
  never edits your hosts file.
- `0xC0000005` indicates an access violation. It can occur alongside a driver
  error, so include both when reporting a crash.

For a reproducible report, include the Vintide version, Mac chip, macOS build,
engine, graphics layer, verification result, alert text and last screen seen.
Keep account details and raw logs private.

Sign in inside the game
with your existing HoYoverse account and choose your usual server.
[HoYoverse’s account guide](https://support.hoyoverse.com/hc/en-us/articles/49686220120217-I-ve-recently-changed-my-device-and-I-ve-lost-my-game-progress-what-should-I-do)
explains how linked sign-in methods work. Vintide does not collect HoYoverse
passwords.
Game protection may prevent launch. Vintide does not modify those protections.

### Epic achievements and removal

Choose the trophy on a game card to see achievements and XP. **Show my progress**
requests your unlocks using the current Epic Library session. This uses
an unofficial, read-only Epic Store interface that may change. Availability
varies by game. Vintide does not grant achievements or change your progress.

To remove a game or an unfinished download, open **••• → Uninstall game…**
on its Epic Library card. Confirm **Move to Trash** to move the game
folder, including any saves stored inside it, to the Mac’s Trash. Your
Epic account keeps the game, so you can install it again.

Vintide downloads and verifies
[Legendary 0.20.43](https://github.com/Heroic-Games-Launcher/legendary/releases/tag/0.20.43)
as a background helper on first sign-in. Choose **Sign out** in Epic Library
to disconnect the account.

Existing spaces keep their files and settings. Games previously installed
by the Windows launcher can still use it. Games installed through Epic
Library launch directly from Vintide.

### Opening other Windows apps

Use **Open File** inside a space, or choose **Open With → Vintide** in Finder.
For EXEs other than Steam, Epic and recognized installers, Vintide checks the containing
folder and common folders like `_CommonRedist`, `Redist` and `Dependencies`.
It recognizes common Visual C++, .NET, DirectX, XNA, WebView2, OpenAL and Unreal
installers by filename. These are suggestions. Vintide cannot infer which packages your app
requires or verify the publisher of local files. Select the ones you trust or choose
**Open without installing**.

### Removing a space

Close any Windows apps, then right-click a space or open its **•••** menu.
Choose **Delete Space** and confirm **Move to Trash**. This includes installed apps
and saves inside the space. To restore it, use **Put Back** in Finder before
emptying the Trash and refresh the library.

The [catalog](desktop/Catalog.swift) checks the x86 and x64 runtimes before each install.
Retrying reuses the named bottle and skips current dependencies. Each download must match its pinned SHA-256.
If a publisher replaces a file, check for an updated catalog or use your own installer.
The default configuration uses Wine's built-in graphics libraries and host fonts. Launcher installation
does not guarantee login, game compatibility or anti-cheat support.

## Command line

On macOS or Linux, run these commands from the checkout with Cargo and Wine installed.

```sh
cargo install --path . --locked
vintide doctor
vintide create Studio
vintide exec Studio notepad
```

| Command | What it does |
| --- | --- |
| `vintide list` | Show initialized bottles |
| `vintide run Studio ~/Downloads/setup.msi` | Install a package |
| `vintide apps Studio` | Print discovered EXE paths |
| `vintide run Studio "/path/to/app.exe" --help` | Pass arguments directly to an app |
| `vintide run Studio "/path/to/app.lnk"` | Open a Windows shortcut |
| `vintide config Studio` | Open winecfg |

Set `VINTIDE_WINE` to the absolute path of a Wine executable and
`VINTIDE_HOME` to an absolute directory to override bottle storage.
The defaults are `~/Library/Application Support/Vintide/Bottles` on macOS
and `~/.local/share/vintide/bottles` on Linux.

## What shows up in the library?

The Rust scanner looks for executables in both Program Files directories
and the users folder. It skips symbolic links. In **Apps & Games**, click
an icon to open the app. Vintide reads icons from local Windows executables
and uses the first letter when no icon is available.

The library recognizes installed Steam games in the default Steam library
and Epic games from Epic Library or legacy launcher manifests. Click a game
to start it in the same space. You may need to sign in.
Return to Vintide or click Refresh after installing a game.

To see helpers and installers, choose **••• → Show all executable files**.
This view runs files directly. Use **Open File** for custom install locations.
[See the measurements and reproduce the scan](PERFORMANCE.md).

## Roadmap

- Pin favorite apps
- Choose a Wine build per bottle
- Export and restore bottles

[MIT licensed](LICENSE) · [Report a problem](https://github.com/fcanas574/Vintide/issues/new)

