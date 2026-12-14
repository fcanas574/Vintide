mod scan;
use std::{
    env, fs, io,
    path::{Path, PathBuf},
    process::{Command, ExitCode},
};

const HELP: &str = "Vintide • Wine bottle manager
  vintide doctor
  vintide list
  vintide create NAME
  vintide apps NAME
  vintide icon FILE.exe
  vintide config NAME
  vintide run NAME FILE.exe|FILE.msi|FILE.lnk [ARGS...]
  vintide exec NAME COMMAND [ARGS...]";

fn root() -> io::Result<PathBuf> {
    let path = if let Some(p) = env::var_os("VINTIDE_HOME") {
        PathBuf::from(p)
    } else {
        PathBuf::from(env::var_os("HOME").ok_or(io::Error::other("Set HOME or VINTIDE_HOME"))?)
            .join(if cfg!(target_os = "macos") {
                "Library/Application Support/Vintide/Bottles"
            } else {
                ".local/share/vintide/bottles"
            })
    };
    if !path.is_absolute() {
        return Err(io::Error::other("Bottle root must be absolute"));
    }
    Ok(path)
}
fn valid(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name.trim() == name
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b" _-".contains(&b))
}
fn ready(p: &Path) -> bool {
    p.symlink_metadata().is_ok_and(|m| m.is_dir())
        && p.join(".vintide").is_file()
        && p.join("drive_c").is_dir()
}
// Give the managed client a stable C: path, without translating arbitrary
// executables, external drives or symlinks outside the prefix.
fn genshin_path(prefix: &Path, file: &Path) -> Option<String> {
    if file.file_name()? != "GenshinImpact.exe" || !prefix.join(".vintide-genshin").is_file() {
        return None;
    }
    let drive = prefix.canonicalize().ok()?.join("drive_c");
    let relative = file.strip_prefix(drive).ok()?.to_str()?;
    if relative.contains(['\\', ':']) {
        return None;
    }
    Some(format!("C:\\{}", relative.replace('/', "\\")))
}
fn launch(cmd: &mut Command) -> io::Result<u8> {
    let status = cmd.status().map_err(|e| {
        io::Error::new(
            e.kind(),
            format!(
                "Cannot start {:?} ({e}). Check VINTIDE_WINE.",
                cmd.get_program()
            ),
        )
    })?;
    Ok(status.code().unwrap_or(1) as u8)
}
// Map the executable so even large games only page in their resource data.
fn icon(path: &Path) -> io::Result<u8> {
    use io::Write;
    if !path.is_file() {
        return Ok(1);
    }
    let map = pelite::FileMap::open(path)?;
    let Ok(pe) = pelite::PeFile::from_bytes(map.as_ref()) else {
        return Ok(1);
    };
    let Ok(resources) = pe.resources() else {
        return Ok(1);
    };
    for (_, group) in resources.icons().flatten().take(8) {
        let entries = group.entries();
        if entries.is_empty() || entries.len() > 64 {
            continue;
        }
        let mut size = 0;
        if !entries.iter().all(|entry| {
            size += entry.bytes_in_resource() as u64;
            size <= 4 * 1024 * 1024
                && group
                    .image(entry.nId)
                    .is_ok_and(|image| image.len() == entry.bytes_in_resource() as usize)
        }) {
            continue;
        }
        let mut bytes = Vec::new();
        group.write(&mut bytes)?;
        io::stdout().write_all(&bytes)?;
        return Ok(0);
    }
    Ok(1)
}

fn run() -> io::Result<u8> {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let action = args.first().and_then(|s| s.to_str()).unwrap_or("--help");
    let mut wine = Command::new(env::var_os("VINTIDE_WINE").unwrap_or_else(|| "wine".into()));
    // Only the child engine should load the template's compatibility libraries.
    if let Some(libraries) = env::var_os("VINTIDE_ENGINE_LIBS") {
        wine.env("DYLD_LIBRARY_PATH", libraries);
    }
    match (action, args.len()) {
        ("--help" | "-h", _) => {
            println!("{HELP}");
            return Ok(0);
        }
        ("--version", 1) => {
            println!("{}", env!("CARGO_PKG_VERSION"));
            return Ok(0);
        }
        ("icon", 2) => return icon(Path::new(&args[1])),
        ("doctor", 1) => {
            println!("Bottles at {}", root()?.display());
            return launch(wine.arg("--version"));
        }
        ("list", 1) => {
            let mut names = vec![];
            let entries = match fs::read_dir(root()?) {
                Ok(r) => r,
                Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(0),
                Err(e) => return Err(e),
            };
            for entry in entries {
                let e = entry?;
                let n = e.file_name();
                if n.to_str().is_some_and(valid) && ready(&e.path()) {
                    names.push(n)
                }
            }
            names.sort();
            for n in names {
                println!("{}", n.to_string_lossy())
            }
            return Ok(0);
        }
        ("create" | "config" | "apps", 2) | ("run" | "exec", 3..) => {}
        _ => return Err(io::Error::other(HELP)),
    }
    let name = args[1]
        .to_str()
        .filter(|s| valid(s))
        .ok_or(io::Error::other(
            "Use 1–64 letters (A-Z), digits, spaces, - or _ without outer spaces",
        ))?;
    let path = root()?.join(name);
    wine.env("WINEPREFIX", &path);
    if action == "create" {
        fs::create_dir_all(root()?)?;
        fs::create_dir(&path).map_err(|e| {
            io::Error::new(e.kind(), format!("Cannot create {} ({e})", path.display()))
        })?;
        let result = launch(wine.args(["wineboot", "-i"]));
        if !matches!(result, Ok(0)) || !path.join("drive_c").is_dir() {
            let _ = fs::remove_dir(&path);
            return Err(io::Error::other(format!("Wine initialization failed at {}. Check vintide doctor and inspect any remaining files before retrying.",path.display())));
        }
        fs::write(path.join(".vintide"), "1\n")?;
        println!("Created {name}");
        return Ok(0);
    }
    if !ready(&path) {
        return Err(io::Error::other(format!(
            "No initialized bottle named {name}"
        )));
    }
    match action {
        "config" => launch(wine.arg("winecfg")),
        "apps" => {
            for app in scan::apps(&path)? {
                println!("{}", app.display())
            }
            Ok(0)
        }
        "exec" => launch(wine.args(&args[2..])),
        "run" => {
            let file = Path::new(&args[2]).canonicalize()?;
            if !file.is_file() {
                return Err(io::Error::other("Choose a file"));
            }
            match file
                .extension()
                .and_then(|s| s.to_str())
                .unwrap_or("")
                .to_ascii_lowercase()
                .as_str()
            {
                "msi" => {
                    wine.args(["msiexec", "/i"]);
                }
                "lnk" => {
                    wine.args(["start", "/unix"]);
                }
                "exe" => {}
                _ => return Err(io::Error::other("Choose an .exe, .msi or .lnk")),
            }
            wine.current_dir(file.parent().unwrap());
            if let Some(windows_path) = genshin_path(&path, &file) {
                wine.arg(windows_path);
            } else {
                wine.arg(file);
            }
            launch(wine.args(&args[3..]))
        }
        _ => unreachable!(),
    }
}
fn main() -> ExitCode {
    match run() {
        Ok(code) => code.into(),
        Err(e) => {
            eprintln!("vintide: {e}");
            ExitCode::FAILURE
        }
    }
}
