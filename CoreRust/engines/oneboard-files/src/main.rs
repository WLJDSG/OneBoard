//! Single-request worker. The host supplies a private, empty working directory.
//! Passwords only cross anonymous pipes. 7-Zip never chooses a destination path.
use regex::RegexBuilder;
use serde::Deserialize;
use std::{
    collections::HashSet,
    fs::{self, File},
    io::{self, Read, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

type Result<T> = std::result::Result<T, &'static str>;
const LIMIT: u64 = 32 << 30;
const MAX_LIST: u64 = 8 << 20;

#[derive(Default, Deserialize)]
#[serde(default)]
struct Job {
    action: String,
    paths: Vec<String>,
    format: String,
    password: String,
    volume: u32,
    member: String,
    pattern: String,
    find: String,
    replacement: String,
    regex: bool,
    start: u32,
    date: String,
}
fn safe(path: &str) -> bool {
    path.len() <= 4096
        && !path.contains(['\\', ':'])
        && !path.chars().any(char::is_control)
        && path
            .split('/')
            .all(|s| !matches!(s, "" | "." | "..") && s.len() <= 255)
}
fn rename(job: &Job) -> Result<Vec<String>> {
    let re = if job.find.is_empty() {
        None
    } else {
        let expr = if job.regex {
            job.find.clone()
        } else {
            regex::escape(&job.find)
        };
        Some(
            RegexBuilder::new(&expr)
                .size_limit(1 << 20)
                .build()
                .map_err(|_| "pattern")?,
        )
    };
    let mut seen = HashSet::new();
    job.paths
        .iter()
        .enumerate()
        .map(|(i, path)| {
            let p = Path::new(path);
            let stem = if p.is_dir() {
                p.file_name()
            } else {
                p.file_stem()
            }
            .and_then(|s| s.to_str())
            .ok_or("name")?;
            let mut base = stem.to_owned();
            if let Some(r) = &re {
                base = if job.regex {
                    r.replace_all(stem, job.replacement.as_str())
                } else {
                    r.replace_all(stem, regex::NoExpand(&job.replacement))
                }
                .into_owned();
            }
            let no = format!("{:03}", job.start.saturating_add(i as u32));
            let mut name = job
                .pattern
                .replace("{n}", &no)
                .replace("{date}", &job.date)
                .replace("{name}", &base);
            if name.is_empty() {
                return Err("name");
            }
            if !p.is_dir() {
                if let Some(ext) = p.extension() {
                    name.push('.');
                    name.push_str(ext.to_str().ok_or("name")?);
                }
            }
            if !safe(&name) || name.contains('/') || !seen.insert(name.to_lowercase()) {
                return Err("name");
            }
            Ok(name)
        })
        .collect()
}

fn seven() -> Result<Command> {
    let tool = std::env::current_exe()
        .map_err(|_| "tool")?
        .with_file_name("7zz");
    let mut c = Command::new(tool);
    c.args(["-sccUTF-8", "-mmt=2", "-spd", "-bd", "-bsp0"])
        .env("LC_ALL", "en_US.UTF-8");
    Ok(c)
}

// Only stream regular bytes to a newly created file. Never pass -o or an
// archive-controlled destination to the external decoder.
fn run(cmd: &mut Command, pw: &str, out: Option<&Path>, limit: u64) -> Result<(Vec<u8>, u64)> {
    let mut buf = vec![];
    let mut file = match out {
        Some(p) => Some(File::create_new(p).map_err(|_| "io")?),
        None => None,
    };
    let mut child = cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| "tool")?;
    if let Some(mut input) = child.stdin.take() {
        if !pw.is_empty() {
            let _ = writeln!(input, "{pw}\n{pw}");
        }
    }
    let mut stream = child.stdout.take().unwrap().take(limit + 1);
    let count = match &mut file {
        Some(dest) => io::copy(&mut stream, dest),
        None => io::copy(&mut stream, &mut buf),
    };
    if count.as_ref().map_or(true, |n| *n > limit) {
        let _ = child.kill();
    }
    drop(stream);
    let status = child.wait().map_err(|_| "io")?;
    let size = count.map_err(|_| "io")?;
    if size > limit {
        return Err("limit");
    }
    if !status.success() {
        return Err("archive");
    }
    Ok((buf, size))
}
fn pack(job: &Job) -> Result<Vec<String>> {
    let fmt = job.format.as_str();
    let aes = matches!(fmt, "zip" | "7z");
    if !aes && (job.volume > 0 || !job.password.is_empty()) {
        return Err("options");
    }
    let mut seen = HashSet::new();
    for input in &job.paths {
        let name = Path::new(input)
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or("name")?;
        if !seen.insert(name.to_lowercase()) {
            return Err("name");
        }
        if fs::symlink_metadata(input).map_err(|_| "io")?.is_symlink() {
            return Err("unsafe");
        }
    }
    let base = if job.paths.len() == 1 {
        let p = Path::new(&job.paths[0]);
        if p.is_dir() {
            p.file_name()
        } else {
            p.file_stem()
        }
        .and_then(|s| s.to_str())
        .ok_or("name")?
    } else {
        "Archive"
    };
    let name = format!("{base}.{fmt}");
    if !safe(&name) {
        return Err("name");
    }
    fs::create_dir("result").map_err(|_| "io")?;
    let target = format!("result/{name}");
    let mut cmd = seven()?;
    cmd.args(["a", "-bso0", "-snl", "-mx=5"]);
    if aes || fmt == "tar" {
        cmd.arg(format!("-t{fmt}"));
        if !job.password.is_empty() {
            cmd.arg("-p").arg(if fmt == "7z" {
                "-mhe=on"
            } else {
                "-mem=AES256"
            });
        }
        if job.volume > 0 {
            cmd.arg(format!("-v{}m", job.volume));
        }
        cmd.arg("--").arg(target).args(&job.paths);
        run(&mut cmd, &job.password, None, MAX_LIST)?;
    } else {
        let method = match fmt {
            "tar.gz" => "gzip",
            "tar.xz" => "xz",
            "tar.bz2" => "bzip2",
            "tar.zst" => "zstd",
            _ => return Err("options"),
        };
        let tar = format!("{base}.tar");
        cmd.args(["-ttar", "--", &tar]).args(&job.paths);
        run(&mut cmd, "", None, MAX_LIST)?;
        if method == "zstd" {
            // macOS tar invokes an optional zstd from PATH. Encode the existing TAR
            // stream directly so Finder launches need no external helper.
            let source = File::open(&tar).map_err(|_| "io")?;
            if source.metadata().map_err(|_| "io")?.len() > LIMIT {
                return Err("limit");
            }
            let output = File::create_new(&target).map_err(|_| "io")?;
            zstd::stream::copy_encode(source, output, 3).map_err(|_| "io")?;
        } else {
            let mut c = seven()?;
            c.args(["a", "-bso0", &format!("-t{method}"), "--", &target, &tar]);
            run(&mut c, "", None, MAX_LIST)?;
        }
        fs::remove_file(tar).map_err(|_| "io")?;
    }
    let mut files = fs::read_dir("result")
        .map_err(|_| "io")?
        .map(|e| {
            e.map(|v| v.path().to_string_lossy().into_owned())
                .map_err(|_| "io")
        })
        .take(10001)
        .collect::<Result<Vec<_>>>()?;
    if files.is_empty() || files.len() > 10000 {
        return Err("limit");
    }
    files.sort();
    Ok(files)
}

struct Entry {
    name: String,
    selector: String,
    dir: bool,
    size: Option<u64>,
}
fn entries(raw: &str, fallback: &str) -> Result<Vec<Entry>> {
    let mut entries = vec![];
    let mut seen = HashSet::new();
    let mut sum = 0;
    for record in raw.split("\n\n") {
        let get = |prefix: &str| record.lines().find_map(|l| l.strip_prefix(prefix));
        if get("Size = ").is_none() {
            continue;
        }
        let attr = get("Attributes = ")
            .or_else(|| get("Mode = "))
            .unwrap_or("");
        if attr.split_whitespace().any(|a| a.starts_with('l'))
            || ["Symbolic Link = ", "Hard Link = "]
                .iter()
                .any(|k| get(k).is_some_and(|s| !s.is_empty()))
        {
            return Err("unsafe");
        }
        let dir = get("Folder = ") == Some("+") || attr.starts_with(['D', 'd']);
        let raw_name = get("Path = ").unwrap_or(fallback);
        let name = raw_name.trim_start_matches("./").trim_end_matches('/');
        if (name.is_empty() || name == ".") && dir {
            continue;
        }
        if !safe(name) || !seen.insert(name.to_lowercase()) {
            return Err("unsafe");
        }
        let size = get("Size = ").and_then(|s| s.parse::<u64>().ok());
        sum = u64::saturating_add(sum, size.unwrap_or(0));
        if sum > LIMIT || entries.len() >= 10000 {
            return Err("limit");
        }
        entries.push(Entry {
            name: name.to_owned(),
            selector: raw_name.to_owned(),
            dir,
            size,
        });
    }
    if entries.is_empty() {
        return Err("archive");
    }
    Ok(entries)
}
fn extract(job: &Job) -> Result<Vec<String>> {
    let mut path = PathBuf::from(&job.paths[0]);
    let mut base = path
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or("name")?
        .to_owned();
    if base.ends_with(".001") {
        base.truncate(base.len() - 4);
    }
    let lower = base.to_lowercase();
    let nested = [
        ".tar.gz",
        ".tar.bz2",
        ".tar.xz",
        ".tar.zst",
        ".tar.lzma",
        ".tgz",
        ".tbz2",
        ".tbz",
        ".txz",
        ".tzst",
        ".tar.lz",
    ]
    .iter()
    .find(|s| lower.ends_with(**s));
    if let Some(s) = nested {
        base.truncate(base.len() - s.len());
        let mut cmd = seven()?;
        cmd.args(["x", "-so", "--"]).arg(&path);
        path = PathBuf::from("inner.tar");
        run(&mut cmd, &job.password, Some(&path), LIMIT)?;
    } else if let Some((stem, _)) = base.rsplit_once('.') {
        base = stem.to_owned();
    }
    if !safe(&base) {
        return Err("name");
    }
    let mut cmd = seven()?;
    cmd.args(["l", "-slt", "-ba", "--"]).arg(&path);
    let (bytes, _) = run(&mut cmd, &job.password, None, MAX_LIST)?;
    let list = entries(std::str::from_utf8(&bytes).map_err(|_| "archive")?, &base)?;
    if job.action == "list" {
        return Ok(list
            .into_iter()
            .map(|e| if e.dir { e.name + "/" } else { e.name })
            .collect());
    }
    let dest = Path::new("result").join(&base);
    fs::create_dir_all(&dest).map_err(|_| "io")?;
    let member = job.member.trim_end_matches('/');
    let mut found = false;
    let mut remaining = LIMIT;
    let prefix = format!("{base}/");
    let single_root = list
        .iter()
        .all(|e| (e.dir && e.name == base) || e.name.starts_with(&prefix));
    for item in &list {
        if !member.is_empty()
            && item.name != member
            && !item.name.starts_with(&format!("{member}/"))
        {
            continue;
        }
        found = true;
        // A folder packed under its own name should not become Folder/Folder.
        let relative = if single_root {
            item.name
                .strip_prefix(&base)
                .unwrap_or(&item.name)
                .trim_start_matches('/')
        } else {
            &item.name
        };
        let file = dest.join(relative);
        if item.dir {
            fs::create_dir_all(file).map_err(|_| "io")?;
            continue;
        }
        fs::create_dir_all(file.parent().unwrap()).map_err(|_| "io")?;
        let mut cmd = seven()?;
        cmd.args(["x", "-so", "--"]).arg(&path);
        if list.len() > 1 {
            cmd.arg(&item.selector);
        }
        let (_, n) = run(&mut cmd, &job.password, Some(&file), remaining)?;
        if item.size.is_some_and(|s| s != n) {
            return Err("archive");
        }
        remaining -= n;
    }
    if !found {
        return Err("archive");
    }
    Ok(vec![dest.to_string_lossy().into_owned()])
}
fn execute() -> Result<Vec<String>> {
    let job: Job = serde_json::from_reader(io::stdin().take(2 << 20)).map_err(|_| "options")?;
    if job.paths.is_empty()
        || job.paths.len() > 512
        || job.paths.iter().any(|p| !Path::new(p).is_absolute())
        || job.password.contains(['\r', '\n', '\0'])
        || job.password.len() > 512
        || [&job.pattern, &job.find, &job.replacement, &job.date]
            .iter()
            .any(|s| s.len() > 256)
    {
        return Err("options");
    }
    match job.action.as_str() {
        "pack" => pack(&job),
        "list" | "extract" => extract(&job),
        "rename" => rename(&job),
        _ => Err("options"),
    }
}
fn main() {
    let value = match execute() {
        Ok(items) => serde_json::json!({"items":items}),
        Err(e) => serde_json::json!({"error":e}),
    };
    let _ = serde_json::to_writer(io::stdout(), &value);
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn unsafe_entries() {
        for name in ["../x", "/tmp/f", "sub/../../a", "a\\b", "a:b", "a//b"] {
            assert!(entries(&format!("Path = {name}\nSize = 1\n"), "x").is_err());
        }
        assert!(entries("Path = l\nSymbolic Link = /tmp\nSize = 0", "x").is_err());
        assert!(entries("Path = file\nSize = 40000000000", "x").is_err());
    }
    #[test]
    fn rename_rules() {
        let mut j = Job {
            paths: vec!["/a/照片3.jpg".into(), "/a/照片4.jpg".into()],
            pattern: "{name}-{n}".into(),
            find: "[0-9]+".into(),
            regex: true,
            start: 1,
            ..Job::default()
        };
        assert_eq!(rename(&j).unwrap(), ["照片-001.jpg", "照片-002.jpg"]);
        j.pattern = "duplicate".into();
        assert!(rename(&j).is_err());
    }
}
