use std::fs;
use std::io;
use std::path::{Path, PathBuf};

const ROOTS: [&str; 3] = ["Program Files", "Program Files (x86)", "users"];

/// Search common installation directories without traversing Wine's host links.
pub fn apps(prefix: &Path) -> io::Result<Vec<PathBuf>> {
    let prefix = std::env::current_dir()?.join(prefix);
    let drive = prefix.join("drive_c");
    if !directory(&prefix)? || !directory(&drive)? {
        return Ok(Vec::new());
    }
    let mut roots = Vec::new();
    for name in ROOTS {
        let path = drive.join(name);
        if directory(&path)? {
            roots.push(path);
        }
    }
    executables(roots)
}

fn directory(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path) {
        Ok(info) => Ok(info.is_dir()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e),
    }
}

fn executables(mut pending: Vec<PathBuf>) -> io::Result<Vec<PathBuf>> {
    let mut found = Vec::new();
    while let Some(dir) = pending.pop() {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let kind = entry.file_type()?;
            if kind.is_dir() {
                pending.push(entry.path());
            } else if kind.is_file()
                && Path::new(&entry.file_name())
                    .extension()
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("exe"))
            {
                found.push(entry.path());
            }
        }
    }
    found.sort_unstable();
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    struct Fixture(PathBuf);

    impl Fixture {
        fn new(label: &str) -> Self {
            let path = std::env::temp_dir().join(format!("vintide-{label}-{}", std::process::id()));
            fs::create_dir(&path).unwrap();
            Self(path)
        }

        fn file(&self, name: &str) -> PathBuf {
            let path = self.0.join("drive_c").join(name);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::File::create(&path).unwrap();
            path
        }
    }

    impl Drop for Fixture {
        fn drop(&mut self) {
            fs::remove_dir_all(&self.0).unwrap();
        }
    }

    #[test]
    fn lists_installed_executables_in_path_order() {
        let fixture = Fixture::new("paths");
        assert!(apps(&fixture.0).unwrap().is_empty());
        let user = fixture.file("users/ada/AppData/Local/Sketch.EXE");
        let x86 = fixture.file("Program Files (x86)/Editor/Write.exe");
        let app = fixture.file("Program Files/Math/Calc.eXe");
        fixture.file("windows/system32/cmd.exe");
        fixture.file("users/ada/backup.exe.old");
        assert_eq!(apps(&fixture.0).unwrap(), [app, x86, user]);
    }

    #[cfg(unix)]
    #[test]
    fn skips_links_at_every_level() {
        use std::os::unix::fs::symlink;
        let fixture = Fixture::new("links");
        let other = fixture.file("other/hidden.exe");
        let drive = fixture.0.join("drive_c");
        symlink(other.parent().unwrap(), drive.join("Program Files")).unwrap();
        fs::create_dir(drive.join("users")).unwrap();
        symlink(&other, drive.join("users/link.exe")).unwrap();
        symlink(&drive, drive.join("users/cycle")).unwrap();
        assert!(apps(&fixture.0).unwrap().is_empty());
        fixture.file("users/visible.exe");
        let alias = Fixture::new("alias");
        symlink(&drive, alias.0.join("drive_c")).unwrap();
        assert!(apps(&alias.0).unwrap().is_empty());
    }

    #[test]
    #[ignore = "creates a synthetic drive for a local timing comparison"]
    fn benchmark_discovery() {
        let fixture = Fixture::new("bench");
        for i in 0..100 {
            fixture.file(&format!("{}/app{i}/tool.exe", ROOTS[i % 3]));
            for j in 0..10 {
                fixture.file(&format!("{}/app{i}/{j}.dll", ROOTS[i % 3]));
            }
            for j in 0..100 {
                fixture.file(&format!("windows/component{i}/{j}.dll"));
            }
        }
        let drive = fixture.0.join("drive_c");
        let full = || executables(vec![drive.clone()]).unwrap();
        let scoped = || apps(&fixture.0).unwrap();
        let expected = full();
        assert_eq!(expected.len(), 100);
        assert_eq!(expected, scoped());
        let mut samples = [Vec::new(), Vec::new()];
        for round in 0..51 {
            for index in [round % 2, 1 - round % 2] {
                let start = Instant::now();
                let results = if index == 0 { full() } else { scoped() };
                samples[index].push(start.elapsed());
                assert_eq!(results, expected);
            }
        }
        for (label, mut times) in ["full", "scoped"].into_iter().zip(samples) {
            times.sort_unstable();
            println!("{label} median {:?}", times[25]);
        }
    }
}
