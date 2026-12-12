use std::{fs, os::unix::fs::PermissionsExt, process::Command};

#[test]
fn bottle_lifecycle() {
    let tmp = std::env::temp_dir()
        .canonicalize()
        .unwrap()
        .join(format!("vintide test {}", std::process::id()));
    fs::create_dir(&tmp).unwrap();
    let runtime = tmp.join("fake wine");
    fs::write(
        &runtime,
        r#"#!/bin/sh
if [ "$1" = wineboot ]; then
    mkdir -p "$WINEPREFIX/drive_c"
else
    printf '%s\n' "$WINEPREFIX" "$PWD" "$@"
    exit 42
fi
"#,
    )
    .unwrap();
    fs::set_permissions(&runtime, fs::Permissions::from_mode(0o700)).unwrap();
    let call = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_vintide"))
            .env("VINTIDE_HOME", &tmp)
            .env("VINTIDE_WINE", &runtime)
            .args(args)
            .output()
            .unwrap()
    };
    assert!(!call(&["create", "../escape"]).status.success());
    assert!(call(&["create", "My Apps"]).status.success());
    assert!(!call(&["create", "My Apps"]).status.success());
    assert_eq!(call(&["list"]).stdout, b"My Apps\n");
    for (file, route) in [
        ("Setup One.MSI", "msiexec\n/i\n"),
        ("Game.exe", ""),
        ("Link.lnk", "start\n/unix\n"),
    ] {
        let path = tmp.join(file);
        fs::write(&path, "").unwrap();
        let out = call(&[
            "run",
            "My Apps",
            path.to_str().unwrap(),
            "$literal argument",
        ]);
        assert_eq!(out.status.code(), Some(42));
        assert_eq!(
            String::from_utf8(out.stdout).unwrap(),
            format!(
                "{0}/My Apps\n{0}\n{route}{0}/{file}\n$literal argument\n",
                tmp.display()
            )
        );
    }
    fs::remove_dir_all(tmp).unwrap();
}
