use criterion::{black_box, criterion_group, criterion_main, BenchmarkId, Criterion, Throughput};
use oneboard_contracts::{
    fnv1a_64_hash, normalize_clipboard_text, validate_manifest, PluginManifestV2,
};
use oneboard_data_core::{score_search_match, BoundedCache};
use oneboard_sync_core::{
    plan_incremental_sync, SyncConflictPolicy, SyncItemMeta,
};
use oneboard_text_core::{format_json, redact_privacy_text, to_markdown_table, RedactionOptions};

const SAMPLE_MANIFEST_V2: &str = r#"{
    "id": "com.oneboard.plugin.screenshot",
    "name": "截图与标注",
    "version": "1.2.0",
    "pluginApiVersion": 2,
    "minHostVersion": "1.2.0",
    "kind": "nativeBundle",
    "tier": "hot",
    "resourceBudget": {
        "maxMemoryMB": 80,
        "idleTimeoutSec": 60,
        "maxConcurrentTasks": 2
    },
    "platforms": {
        "macos": { "entry": "Screenshot.bundle", "minOsVersion": "15.0" },
        "windows": { "entry": "OneBoard.Plugin.Screenshot.dll", "minOsVersion": "10.0.22000" }
    },
    "permissions": ["screenRecording", "clipboard.write", "notifications"]
}"#;

fn bench_manifest_scan(c: &mut Criterion) {
    let mut group = c.benchmark_group("manifest_v2_scan");
    group.bench_function("single_parse_and_validate", |b| {
        b.iter(|| {
            let manifest: PluginManifestV2 =
                serde_json::from_str(black_box(SAMPLE_MANIFEST_V2)).unwrap();
            validate_manifest(&manifest, Some("1.2.0")).unwrap();
        });
    });

    let batch_50: Vec<&str> = vec![SAMPLE_MANIFEST_V2; 50];
    group.bench_function("startup_scan_50_manifests", |b| {
        b.iter(|| {
            for raw in black_box(&batch_50) {
                let manifest: PluginManifestV2 = serde_json::from_str(raw).unwrap();
                validate_manifest(&manifest, Some("1.2.0")).unwrap();
            }
        });
    });
    group.finish();
}

fn bench_clipboard_dedup_hash(c: &mut Criterion) {
    let mut group = c.benchmark_group("clipboard_dedup_hash");
    for size in [1024usize, 64 * 1024, 256 * 1024] {
        let payload = vec![b'A'; size];
        group.throughput(Throughput::Bytes(size as u64));
        group.bench_with_input(BenchmarkId::from_parameter(size), &payload, |b, data| {
            b.iter(|| fnv1a_64_hash(black_box(data)));
        });
    }
    group.finish();
}

fn bench_text_core(c: &mut Criterion) {
    let sample = "  OneBoard 跨平台剪贴板样本\r\nfn main() {\r\n    println!(\"hello\");\r\n}\r\n  "
        .repeat(32);
    c.bench_function("clipboard_text_normalize_2kb", |b| {
        b.iter(|| normalize_clipboard_text(black_box(&sample)));
    });

    c.bench_function("text_core_format_json_pretty", |b| {
        b.iter(|| format_json(black_box(SAMPLE_MANIFEST_V2), false).unwrap());
    });

    let privacy_sample = "Bearer sk-1234567890abcdefg 13812345678 alice@example.com 192.168.1.10\n".repeat(16);
    c.bench_function("text_core_redact_privacy", |b| {
        b.iter(|| redact_privacy_text(black_box(&privacy_sample), RedactionOptions::default()).unwrap());
    });

    let csv_sample = "name,role,region\nAlice,Dev,CN\nBob,PM,JP\nCarol,QA,US\n".repeat(10);
    c.bench_function("text_core_to_markdown_table", |b| {
        b.iter(|| to_markdown_table(black_box(&csv_sample)).unwrap());
    });
}

fn bench_data_and_sync_core(c: &mut Criterion) {
    let candidates: Vec<String> = (0..1000)
        .map(|i| format!("com.oneboard.plugin.item-{i}-screenshot-tool"))
        .collect();
    c.bench_function("data_core_score_1000_candidates", |b| {
        b.iter(|| {
            let mut hits = 0i32;
            for item in black_box(&candidates) {
                hits += score_search_match("screen", item);
            }
            hits
        });
    });

    c.bench_function("data_core_bounded_cache_256_inserts", |b| {
        b.iter(|| {
            let mut cache = BoundedCache::new(128, 64 * 1024, 60_000);
            for i in 0u64..256 {
                cache.insert(i, i, 256, i * 10);
            }
            cache.len()
        });
    });

    let local: Vec<SyncItemMeta> = (0..200)
        .map(|i| SyncItemMeta {
            key: format!("item-{i}.json"),
            content_sha256: format!("hash-l-{i}"),
            modified_at_ms: 1000 + i,
            byte_size: 256,
            deleted: false,
        })
        .collect();
    let remote: Vec<SyncItemMeta> = (0..200)
        .map(|i| SyncItemMeta {
            key: format!("item-{i}.json"),
            content_sha256: if i % 5 == 0 {
                format!("hash-r-{i}")
            } else {
                format!("hash-l-{i}")
            },
            modified_at_ms: 900 + i,
            byte_size: 256,
            deleted: false,
        })
        .collect();
    c.bench_function("sync_core_plan_200_items", |b| {
        b.iter(|| {
            plan_incremental_sync(
                black_box(&local),
                black_box(&remote),
                black_box(&[]),
                SyncConflictPolicy::LastWriteWins,
            )
        });
    });
}

criterion_group!(
    benches,
    bench_manifest_scan,
    bench_clipboard_dedup_hash,
    bench_text_core,
    bench_data_and_sync_core
);
criterion_main!(benches);
