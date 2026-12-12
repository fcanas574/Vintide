<p align="center"><img src="assets/logo.svg" width="132" alt="Vintide wave and sunset"></p>
<h1 align="center">Vintide</h1>
<p align="center"><strong>Give each Windows app its own place to run.</strong><br>
A native Mac app and Rust CLI for managing Wine bottles.</p>
<p align="center">
<a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-36d6cf"></a>
<img alt="macOS and Linux" src="https://img.shields.io/badge/macOS%20%2B%20Linux-193458">
<img alt="Early preview" src="https://img.shields.io/badge/preview-0.1.0-ff936b">
</p>
<p align="center"><a href="#mac-app">Mac app</a> · <a href="#command-line">Command line</a> · <a href="PERFORMANCE.md">Benchmark</a> · <a href="CONTRIBUTING.md">Contribute</a></p>

Keep an old drawing tool in one bottle and a game in another. Each bottle
has its own C: drive, registry and Wine settings. Install a program once,
then find it in the library or launch it from a script.

Vintide uses your own [Wine](https://www.winehq.org/) installation.
Compatibility depends on your Wine build and the program. Bottles share
your user permissions, so only run software you trust.

## Mac app

On macOS 13 or later, install Wine, stable [Rust](https://rustup.rs/) and
the Xcode command line tools. Build from source with:

```sh
git clone https://github.com/fcanas574/Vintide.git
cd Vintide
bash desktop/build.sh
open target/Vintide.app
```

1. Open **Wine Runtime → Check Wine**. Use **Choose Wine Executable** if Wine lives outside your PATH.
2. Click **New Bottle** and give it a name like `Studio`.
3. Choose **Run File** and pick an EXE or MSI installer. After it exits, filter the library and click **Run**.
4. Use **Configure** to adjust Wine settings for that bottle.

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
and the users folder. It skips symbolic links. You may see helper tools
alongside your app. Use **Run File** for custom install locations.
[See the measurements and reproduce the scan](PERFORMANCE.md).

## Roadmap

- Pin favorite apps and hide helper executables
- Choose a Wine build per bottle
- Export and restore bottles

[MIT licensed](LICENSE) · [Report a problem](https://github.com/fcanas574/Vintide/issues/new)

