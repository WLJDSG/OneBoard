use oneboard_indexer::{scan_directory, ScanOptions};
use std::path::PathBuf;

fn main() {
    let mut root: Option<PathBuf> = None;
    let mut max_files = ScanOptions::default().max_files;

    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--root" => {
                root = args.next().map(PathBuf::from);
            }
            "--max-files" => {
                if let Some(v) = args.next().and_then(|s| s.parse().ok()) {
                    max_files = v;
                }
            }
            "--version" => {
                println!("oneboard-indexer {}", env!("CARGO_PKG_VERSION"));
                return;
            }
            _ => {}
        }
    }

    let Some(root_path) = root else {
        eprintln!("Usage: oneboard-indexer --root <DIR> [--max-files <N>]");
        std::process::exit(2);
    };

    let options = ScanOptions {
        max_files,
        ..ScanOptions::default()
    };

    for record in scan_directory(&root_path, &options) {
        if let Ok(line) = serde_json::to_string(&record) {
            println!("{line}");
        }
    }
}
