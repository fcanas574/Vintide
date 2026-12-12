# Finding Windows apps

Vintide searches `Program Files`, `Program Files (x86)` and `users` under
`drive_c`. It skips symbolic links, which can point into the host's folders.
If you installed an app elsewhere, open its executable directly with
`vintide run NAME /path/to/app.exe`.

On an Apple M5 running macOS 27.2.1 with Rust 1.100.1, median search
time fell from **5.89 ms** for the full drive to **1.61 ms** for the three
folders in the synthetic test below. Skipping the Windows directory saved
about 4.28 ms per search.

## Reproduce the comparison

```sh
cargo test --release benchmark_discovery -- --ignored --nocapture
```

The [benchmark](src/scan.rs) builds a temporary drive containing 100 apps,
1,000 supporting DLLs and 10,000 DLLs in the Windows directory. All files
are empty. Each strategy uses the same Rust directory walker and sorting
code. One starts at the drive root and the other at the three folders above.
After one warm-up each, the test alternates the order across 51 rounds and
checks that both searches return the same 100 paths each time.

The result depends on the folder layout and filesystem cache. Real drives
may contain executables outside the search folders, including system tools.
The test measures discovery alone. It excludes process startup, Wine,
application launch and graphics performance.
