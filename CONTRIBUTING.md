# Contributing to Vintide

For a compatibility report, include your OS, CPU, Wine version from
`vintide doctor`, application version, steps in a fresh bottle, and what
you expected to happen. Remove personal paths and license keys from logs.

The SwiftUI client calls the same Rust commands as the terminal.
Keep arguments separate, preserve paths with spaces and avoid shell expansion.
Run these checks before opening a pull request.

```sh
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test --locked
```

For desktop changes, run `bash desktop/build.sh` on macOS and describe the
interaction you tested. For discovery changes, include the results of the
[scan benchmark](PERFORMANCE.md) and any changes to which files appear.

