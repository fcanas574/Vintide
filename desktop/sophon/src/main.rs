// Global Windows client and English voice pack, from HoYoverse's public CDN.
use anyhow::{bail, ensure, Context, Result};
use prost::Message;
use reqwest::{
    blocking::{Client, RequestBuilder},
    redirect::Policy,
};
use serde_json::{json, Value};
use std::{
    collections::HashSet,
    fs::{self, File},
    io::{Read, Seek, SeekFrom, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        Mutex,
    },
    thread,
    time::{Duration, Instant},
};

#[derive(Message, Clone, PartialEq)]
struct Manifest {
    #[prost(message, repeated, tag = "1")]
    files: Vec<Asset>,
}
#[derive(Message, Clone, PartialEq)]
struct Asset {
    #[prost(string, tag = "1")]
    name: String,
    #[prost(message, repeated, tag = "2")]
    chunks: Vec<Chunk>,
    #[prost(uint32, tag = "3")]
    kind: u32,
    #[prost(uint64, tag = "4")]
    size: u64,
    #[prost(string, tag = "5")]
    hash: String,
}
#[derive(Message, Clone, PartialEq)]
struct Chunk {
    #[prost(string, tag = "1")]
    name: String,
    #[prost(string, tag = "2")]
    hash: String,
    #[prost(uint64, tag = "3")]
    offset: u64,
    #[prost(uint64, tag = "4")]
    packed: u64,
    #[prost(uint64, tag = "5")]
    size: u64,
}
fn text(v: &Value) -> Result<&str> {
    v.as_str().context("missing field")
}
fn number(v: &Value) -> Result<u64> {
    Ok(text(v)?.parse()?)
}
fn bytes(req: RequestBuilder, limit: u64) -> Result<Vec<u8>> {
    let mut data = Vec::new();
    req.send()?
        .error_for_status()?
        .take(limit + 1)
        .read_to_end(&mut data)?;
    ensure!(data.len() as u64 <= limit, "oversized response");
    Ok(data)
}
fn api(req: RequestBuilder) -> Result<Value> {
    let v: Value = serde_json::from_slice(&bytes(req, 2_000_000)?)?;
    ensure!(v["retcode"] == 0, "publisher API unavailable");
    Ok(v["data"].clone())
}
fn packages(http: &Client) -> Result<Vec<Value>> {
    let branches=api(http.get("https://sg-hyp-api.hoyoverse.com/hyp/hyp-connect/api/getGameBranches?launcher_id=VYTpXlbWo8&game_ids%5B%5D=gopR6Cufr3"))?;
    let game = &branches["game_branches"][0];
    ensure!(game["game"]["biz"] == "hk4e_global", "unexpected product");
    let main = &game["main"];
    let mut req =
        http.get("https://sg-public-api.hoyoverse.com/downloader/sophon_chunk/api/getBuild");
    for key in ["branch", "package_id", "password", "tag"] {
        req = req.query(&[(key, text(&main[key])?)]);
    }
    let build = api(req)?;
    ensure!(build["tag"] == main["tag"], "version mismatch");
    let items = build["manifests"].as_array().context("missing packages")?;
    ["game", "en-us"]
        .iter()
        .map(|lang| {
            items
                .iter()
                .find(|m| m["matching_field"] == *lang)
                .cloned()
                .context("missing game or audio")
        })
        .collect()
}
fn cdn(v: &Value) -> Result<&str> {
    let s = text(&v["url_prefix"])?;
    ensure!(
        s.starts_with("https://autopatchhk.yuanshen.com/client_app/sophon/")
            && v["compression"] == 1
            && v["encryption"] == 0
            && v["url_suffix"] == "",
        "unsupported CDN"
    );
    Ok(s)
}
fn digest(data: &[u8]) -> String {
    format!("{:x}", md5::compute(data))
}
fn fetch(
    http: &Client,
    base: &str,
    name: &str,
    packed: u64,
    size: u64,
    hash: &str,
) -> Result<Vec<u8>> {
    ensure!(
        !name.is_empty()
            && name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
            && size <= 128 << 20
            && packed <= 128 << 20,
        "invalid object"
    );
    let url = format!("{base}/{name}");
    for attempt in 0..4 {
        if attempt > 0 {
            thread::sleep(Duration::from_secs(1 << attempt));
        }
        if let Ok(data) = bytes(http.get(&url), packed) {
            if data.len() as u64 != packed {
                continue;
            }
            if let Ok(raw) = zstd::bulk::decompress(&data, size as usize) {
                if raw.len() as u64 == size && digest(&raw) == hash {
                    return Ok(raw);
                }
            }
        }
    }
    bail!("could not verify CDN object")
}
fn safe_path(name: &str) -> bool {
    !name.is_empty()
        && !name.contains(['\\', ':', '\0'])
        && name
            .split('/')
            .all(|part| !part.is_empty() && !part.starts_with('.') && !part.ends_with([' ', '.']))
}
fn plan(http: &Client, packages: &[Value]) -> Result<Vec<(String, Asset)>> {
    let mut jobs = vec![];
    let mut seen = HashSet::new();
    for p in packages {
        let m = &p["manifest"];
        let raw = fetch(
            http,
            cdn(&p["manifest_download"])?,
            text(&m["id"])?,
            number(&m["compressed_size"])?,
            number(&m["uncompressed_size"])?,
            text(&m["checksum"])?,
        )?;
        let base = cdn(&p["chunk_download"])?;
        for mut a in Manifest::decode(&*raw)?.files {
            if a.kind == 64 {
                continue;
            }
            a.name = a.name.replace('\\', "/");
            ensure!(
                a.kind == 0 && safe_path(&a.name) && seen.insert(a.name.to_lowercase()),
                "invalid file path {:?}",
                a.name
            );
            let mut pos = 0;
            for c in &a.chunks {
                ensure!(
                    c.offset == pos && c.size <= 128 << 20 && c.packed <= 128 << 20,
                    "invalid chunk table"
                );
                pos += c.size;
            }
            ensure!(a.size == pos, "incorrect file size");
            jobs.push((base.to_owned(), a));
        }
    }
    ensure!(
        jobs.iter().any(|(_, a)| a.name == "GenshinImpact.exe"),
        "missing game"
    );
    jobs.sort_by_key(|(_, a)| std::cmp::Reverse(a.size));
    Ok(jobs)
}
struct Progress {
    total: u64,
    done: u64,
    network: u64,
    last: Instant,
}
impl Progress {
    fn advance(&mut self, count: u64, downloaded: bool) {
        self.done += count;
        if downloaded {
            self.network += count
        }
        let duration = self.last.elapsed().as_secs_f64();
        if duration >= 0.5 || self.done == self.total {
            eprintln!(
                "Downloaded: {:.2} MiB\nDownload - {:.2} MiB/s\nProgress: {:.2}%",
                self.done as f64 / 1048576.,
                self.network as f64 / 1048576. / duration.max(0.001),
                100. * self.done as f64 / self.total as f64
            );
            self.last = Instant::now();
            self.network = 0;
        }
    }
}
fn directory(path: &Path) -> Result<()> {
    match fs::create_dir(path) {
        Err(e) if e.kind() != std::io::ErrorKind::AlreadyExists => return Err(e.into()),
        _ => ensure!(path.symlink_metadata()?.is_dir(), "invalid directory"),
    }
    Ok(())
}
fn output(root: &Path, name: &str) -> Result<PathBuf> {
    let mut dir = root.to_owned();
    for part in Path::new(name).parent().unwrap().iter() {
        dir.push(part);
        directory(&dir)?;
    }
    let path = root.join(name);
    if let Ok(meta) = path.symlink_metadata() {
        ensure!(meta.is_file(), "invalid destination")
    }
    Ok(path)
}
fn valid(file: &Path, a: &Asset) -> Result<bool> {
    if !file.exists() || file.metadata()?.len() != a.size {
        return Ok(false);
    }
    let mut hash = md5::Context::new();
    std::io::copy(&mut File::open(file)?, &mut hash)?;
    Ok(format!("{:x}", hash.finalize()) == a.hash)
}
// Verification is read-only, including when a whole directory is missing.
fn verify_all(root: &Path, jobs: &[(String, Asset)]) -> Result<usize> {
    ensure!(root.symlink_metadata()?.is_dir(), "invalid game directory");
    let total: u64 = jobs.iter().map(|(_, a)| a.size).sum();
    let mut checked = 0;
    let mut changed = 0;
    for (_, a) in jobs {
        ensure!(safe_path(&a.name), "invalid file name");
        let path = root.join(&a.name);
        let intact = match path.canonicalize() {
            Ok(real) => {
                ensure!(
                    real == path && real.symlink_metadata()?.is_file(),
                    "unexpected path"
                );
                valid(&path, a)?
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => false,
            Err(e) => return Err(e.into()),
        };
        if !intact {
            changed += 1;
        }
        checked += a.size;
        eprintln!(
            "Progress: {:.2}%",
            100.0 * checked as f64 / total.max(1) as f64
        );
    }
    Ok(changed)
}

fn install(http: &Client, root: &Path, jobs: &[(String, Asset)]) -> Result<()> {
    directory(root)?;
    let total = jobs
        .iter()
        .flat_map(|(_, a)| &a.chunks)
        .map(|c| c.packed)
        .sum();
    eprintln!("Download size: {:.2} MiB", total as f64 / 1048576.);
    let progress = Mutex::new(Progress {
        total,
        done: 0,
        network: 0,
        last: Instant::now(),
    });
    let next = AtomicUsize::new(0);
    let stop = AtomicBool::new(false);
    let worker = || -> Result<()> {
        while let Some((base, a)) = jobs.get(next.fetch_add(1, Ordering::Relaxed)) {
            if stop.load(Ordering::Relaxed) {
                break;
            }
            let path = output(root, &a.name)?;
            if valid(&path, a)? {
                progress
                    .lock()
                    .unwrap()
                    .advance(a.chunks.iter().map(|c| c.packed).sum(), false);
                continue;
            }
            let stage = path.with_file_name(format!(".{}.vintide-part", digest(a.name.as_bytes())));
            if let Ok(m) = stage.symlink_metadata() {
                ensure!(m.is_file() && m.nlink() == 1, "invalid partial file");
            }
            let mut file = File::options()
                .read(true)
                .write(true)
                .create(true)
                .truncate(false)
                .custom_flags(libc::O_NOFOLLOW)
                .open(&stage)?;
            ensure!(file.metadata()?.nlink() == 1, "invalid partial file");
            let existing = file.metadata()?.len();
            for c in &a.chunks {
                if stop.load(Ordering::Relaxed) {
                    return Ok(());
                }
                if c.offset + c.size <= existing {
                    let mut data = vec![0; c.size as usize];
                    file.read_exact(&mut data)?;
                    if digest(&data) == c.hash {
                        progress.lock().unwrap().advance(c.packed, false);
                        continue;
                    }
                    file.seek(SeekFrom::Start(c.offset))?;
                }
                let data = fetch(http, base, &c.name, c.packed, c.size, &c.hash)?;
                file.write_all(&data)?;
                progress.lock().unwrap().advance(c.packed, true);
            }
            file.set_len(a.size)?;
            drop(file);
            ensure!(valid(&stage, a)?, "file verification failed");
            fs::rename(stage, path)?;
        }
        Ok(())
    };
    thread::scope(|scope| {
        let handles: Vec<_> = (0..6)
            .map(|_| {
                scope.spawn(|| {
                    let result = worker();
                    if result.is_err() {
                        stop.store(true, Ordering::Relaxed)
                    }
                    result
                })
            })
            .collect();
        for handle in handles {
            handle.join().unwrap()?;
        }
        Ok(())
    })
}
// Check the startup files against the installed publisher manifest offline.
// This detects corruption, not authenticity. Never follow paths supplied by the manifest.
fn check_startup(root: &Path) -> Result<()> {
    ensure!(root.symlink_metadata()?.is_dir(), "invalid game directory");
    let list = root.join("pkg_version");
    let meta = list.symlink_metadata()?;
    ensure!(meta.is_file() && meta.len() < 16 << 20, "invalid file list");
    let mut required = HashSet::from([
        "GenshinImpact.exe",
        "mhypbase.dll",
        "rtlbase.dll",
        "HoYoKProtect.sys",
    ]);
    for line in fs::read_to_string(list)?
        .trim_start_matches('\u{feff}')
        .lines()
    {
        if line.trim().is_empty() {
            continue;
        }
        let entry: Value = serde_json::from_str(line)?;
        let name = text(&entry["remoteName"])?;
        if !required.remove(name) {
            continue;
        }
        let path = root.join(name);
        let file = Asset {
            size: entry["fileSize"].as_u64().context("missing file size")?,
            hash: text(&entry["md5"])?.to_ascii_lowercase(),
            ..Default::default()
        };
        ensure!(
            file.size > 0 && path.symlink_metadata()?.is_file() && valid(&path, &file)?,
            "invalid startup file"
        );
        if required.is_empty() {
            return Ok(());
        }
    }
    bail!("missing startup files")
}
fn main() -> Result<()> {
    if std::env::args().nth(1).as_deref() == Some("check-startup") {
        return check_startup(Path::new(
            &std::env::args_os().nth(2).context("missing directory")?,
        ));
    }
    let http = Client::builder()
        .redirect(Policy::none())
        .timeout(Duration::from_secs(90))
        .build()?;
    let packages = packages(&http)?;
    let mut disk = 0;
    let mut network = 0;
    for p in &packages {
        disk += number(&p["stats"]["uncompressed_size"])?;
        network += number(&p["stats"]["compressed_size"])?;
    }
    match std::env::args().nth(1).as_deref() {
        Some("info") => println!(
            "{}",
            json!({"manifest":{"disk_size":disk,"download_size":network}})
        ),
        Some("verify") => {
            let dir = PathBuf::from(std::env::args_os().nth(2).context("missing directory")?);
            let jobs = plan(&http, &packages)?;
            println!("{}", verify_all(&dir, &jobs)?);
        }
        Some("install") => {
            let dir = PathBuf::from(std::env::args_os().nth(2).context("missing directory")?);
            let jobs = plan(&http, &packages)?;
            install(&http, &dir, &jobs)?;
        }
        _ => bail!("expected info, verify or install"),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn full_verification() -> Result<()> {
        let root = std::env::temp_dir().join(format!("vintide-verify-{}", std::process::id()));
        fs::create_dir(&root)?;
        let root = root.canonicalize()?;
        let jobs = ["app.exe", "audio/voice"].map(|name| {
            (
                String::new(),
                Asset {
                    name: name.into(),
                    size: 3,
                    hash: digest(b"abc"),
                    ..Default::default()
                },
            )
        });
        fs::write(root.join("app.exe"), b"xyz")?;
        assert_eq!(verify_all(&root, &jobs)?, 2);
        assert!(!root.join("audio").exists());
        assert_eq!(fs::read(root.join("app.exe"))?, b"xyz");
        fs::write(root.join("app.exe"), b"abc")?;
        fs::create_dir(root.join("audio"))?;
        fs::write(root.join("audio/voice"), b"abc")?;
        assert_eq!(verify_all(&root, &jobs)?, 0);
        fs::remove_file(root.join("audio/voice"))?;
        std::os::unix::fs::symlink(root.join("app.exe"), root.join("audio/voice"))?;
        assert!(verify_all(&root, &jobs).is_err());
        fs::remove_dir_all(root)?;
        Ok(())
    }
    #[test]
    fn startup_files() -> Result<()> {
        let root = std::env::temp_dir().join(format!("vintide-check-{}", std::process::id()));
        fs::create_dir(&root)?;
        let mut records = Vec::new();
        for name in [
            "GenshinImpact.exe",
            "mhypbase.dll",
            "rtlbase.dll",
            "HoYoKProtect.sys",
        ] {
            fs::write(root.join(name), b"abc")?;
            records.push(json!({"remoteName":name,"md5":digest(b"abc"),"fileSize":3}).to_string());
        }
        fs::write(root.join("pkg_version"), records.join("\n"))?;
        check_startup(&root)?;
        let file = root.join("rtlbase.dll");
        fs::write(&file, b"xyz")?;
        assert!(check_startup(&root).is_err());
        fs::remove_file(&file)?;
        assert!(check_startup(&root).is_err());
        std::os::unix::fs::symlink(root.join("mhypbase.dll"), &file)?;
        assert!(check_startup(&root).is_err());
        fs::remove_dir_all(root)?;
        Ok(())
    }
    #[test]
    fn paths() {
        for name in [
            "/x",
            "../x",
            "bin/../x",
            "C:/x",
            "x//y",
            "x/.secret",
            "bin/",
        ] {
            assert!(!safe_path(name));
        }
        assert!(safe_path("GenshinImpact_Data/Resources/data"));
    }
    #[test]
    fn resume_without_network() -> Result<()> {
        let root = std::env::temp_dir().join(format!("vintide-resume-{}", std::process::id()));
        fs::create_dir(&root)?;
        let name = "sample.bin";
        let data = b"resume";
        let stage = root.join(format!(".{}.vintide-part", digest(name.as_bytes())));
        fs::write(&stage, data)?;
        let a = Asset {
            name: name.into(),
            size: data.len() as u64,
            hash: digest(data),
            chunks: vec![Chunk {
                size: data.len() as u64,
                hash: digest(data),
                packed: 5,
                ..Default::default()
            }],
            ..Default::default()
        };
        install(&Client::new(), &root, &[(String::new(), a)])?;
        assert_eq!(fs::read(root.join(name))?, data);
        std::os::unix::fs::symlink("/tmp", root.join("escape"))?;
        assert!(output(&root, "escape/file").is_err());
        fs::remove_dir_all(root)?;
        Ok(())
    }
    #[test]
    #[ignore = "Downloads the global client startup files from HoYoverse"]
    fn live_startup() -> Result<()> {
        let http = Client::builder()
            .redirect(Policy::none())
            .timeout(Duration::from_secs(180))
            .build()?;
        let mut jobs = plan(&http, &packages(&http)?)?;
        jobs.retain(|(_, a)| {
            matches!(
                a.name.as_str(),
                "pkg_version"
                    | "GenshinImpact.exe"
                    | "mhypbase.dll"
                    | "rtlbase.dll"
                    | "HoYoKProtect.sys"
            )
        });
        let dir = std::env::temp_dir().join(format!("vintide-startup-{}", std::process::id()));
        fs::create_dir(&dir)?;
        let result = install(&http, &dir, &jobs).and_then(|_| check_startup(&dir));
        fs::remove_dir_all(dir)?;
        result
    }
    #[test]
    #[ignore = "Live publisher manifests and one small asset"]
    fn live_sample() -> Result<()> {
        let http = Client::builder()
            .redirect(Policy::none())
            .timeout(Duration::from_secs(90))
            .build()?;
        let jobs = plan(&http, &packages(&http)?)?;
        println!("{} files", jobs.len());
        let sample = jobs
            .iter()
            .find(|(_, a)| (100_000..300_000).contains(&a.size) && a.chunks.len() == 1)
            .unwrap();
        let dir = std::env::temp_dir().join(format!("vintide-test-{}", std::process::id()));
        fs::create_dir(&dir)?;
        install(&http, &dir, std::slice::from_ref(sample))?;
        let file = dir.join(&sample.1.name);
        assert!(valid(&file, &sample.1)?);
        let modified = file.metadata()?.modified()?;
        install(&http, &dir, std::slice::from_ref(sample))?;
        assert_eq!(modified, file.metadata()?.modified()?);
        println!("Verified and reused {} bytes", sample.1.size);
        fs::remove_dir_all(dir)?;
        Ok(())
    }
}
