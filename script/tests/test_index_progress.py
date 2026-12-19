"""从 Swift 提取索引进度 SQL，在独立 SQLite 内存库核对迁移、统计结果、查询计划和 CPU 开销。"""
from contextlib import closing
from pathlib import Path
import re
import sqlite3
from statistics import median
from time import process_time_ns


ROOT = Path(__file__).resolve().parents[2]
STORE = ROOT / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryStore.swift"
MODEL = "fixture-current"
FRAME_INDEX = "idx_screen_memory_frames_status_id"
VECTOR_INDEX = "idx_screen_memory_vectors_model_frame"
SQL = r'sql:\s*(?:"""(.*?)"""|"([^"\n]+)")'


def function(source, signature):
    start = source.index(signature)
    return source[start:source.index("\n    }", start)]


def migration(source, version):
    body = function(source, f"static func migrateV{version}(")
    statements = re.findall(SQL, body, re.S)
    assert statements, f"Missing migration SQL for v{version}"
    return "\n".join((multi or single).strip().rstrip(";") + ";" for multi, single in statements)


def queries(source):
    body = function(source, "private func indexProgress()")
    pattern = r"progress\.(\w+)\s*=\s*try Int\.fetchOne\(\s*db,\s*" + SQL
    result = {}
    for name, multi, single in re.findall(pattern, body, re.S):
        statement = (multi or single).strip()
        args = (MODEL,) if name in ("vectorDone", "vectorPending") else ()
        assert statement.count("?") == len(args)
        result[name] = (statement, args)
    assert len(result) == body.count("Int.fetchOne(") == 7, "Update the indexProgress extractor"
    return result


# 保留进度查询用到的旧表、主键、单列索引和大字段，路径复合索引直接取自 migrateV22。
SCHEMA = """
CREATE TABLE screen_memory_frames (
    id TEXT PRIMARY KEY NOT NULL, capturedAt REAL NOT NULL, sessionId TEXT, urlOrPath TEXT,
    ocrText TEXT, ocrStatus INTEGER NOT NULL, embedding BLOB, sourceType INTEGER NOT NULL
);
CREATE INDEX frames_time ON screen_memory_frames(capturedAt);
CREATE INDEX frames_session ON screen_memory_frames(sessionId);
CREATE TABLE screen_memory_vectors (
    frameId TEXT PRIMARY KEY NOT NULL, modelTag TEXT NOT NULL, vector BLOB NOT NULL, createdAt REAL NOT NULL
);
CREATE INDEX vectors_model ON screen_memory_vectors(modelTag);
CREATE TABLE screen_memory_sessions (id TEXT PRIMARY KEY NOT NULL, analysisStatus INTEGER NOT NULL);
CREATE INDEX sessions_analysis ON screen_memory_sessions(analysisStatus);
CREATE TABLE memory_facts (id TEXT PRIMARY KEY NOT NULL, status TEXT NOT NULL);
CREATE INDEX facts_status ON memory_facts(status);
"""


def populate(db, count):
    expected = dict(totalFrames=count, indexedFileCount=0, factCount=0, ocrBacklog=0,
                    vectorDone=0, vectorPending=0, sessionsPending=0)
    paths = set()
    body = "合成测试文档 Project review，交付时间与进度记录。\n" * 48
    with db:
        for i in range(count):
            key = f"fixture-{i:08d}"
            source = i % 3
            path = None if i % 13 == 0 else f"/fixture/report-{i // 12}.md"
            status = (1, 1, 1, 0, 1, 1, 2, 1, 1, 3)[i % 10]
            tag = (MODEL, "previous", None, MODEL, "previous", MODEL, None)[i % 7]
            db.execute("INSERT INTO screen_memory_frames VALUES (?, ?, ?, ?, ?, ?, zeroblob(512), ?)",
                       (key, i, str(i // 20), path, body + key, status, source))
            if tag:
                db.execute("INSERT INTO screen_memory_vectors VALUES (?, ?, zeroblob(1024), ?)", (key, tag, i))
            if source == 1 and path is not None:
                paths.add(path)
            expected["ocrBacklog"] += status in (0, 2, 3)
            expected["vectorDone"] += tag == MODEL
            expected["vectorPending"] += status == 1 and tag != MODEL
        for i in range(count // 20):
            db.execute("INSERT INTO screen_memory_sessions VALUES (?, ?)", (str(i), i % 3))
            expected["sessionsPending"] += i % 3 == 0
            state = "active" if i % 4 else "archived"
            db.execute("INSERT INTO memory_facts VALUES (?, ?)", (str(i), state))
            expected["factCount"] += state == "active"
    expected["indexedFileCount"] = len(paths)
    return expected


def check_and_measure(db, statements, expected, phase):
    def read():
        with db:
            db.execute("BEGIN")
            return {key: db.execute(sql, args).fetchone()[0] for key, (sql, args) in statements.items()}

    actual = read()  # 预热，并独立核对每个字段，避免两版同时返回错误统计。
    assert actual == expected, (phase, actual, expected)
    plans = {}
    for key, (sql, args) in statements.items():
        # 区分迁移前后的 EXPLAIN 缓存条目。
        rows = db.execute(f"EXPLAIN QUERY PLAN /* {phase} */ " + sql, args)
        plans[key] = " | ".join(row[3] for row in rows)
        print(phase, key, plans[key])
    if phase == "v24":
        assert FRAME_INDEX in plans["ocrBacklog"] and FRAME_INDEX in plans["vectorPending"]
        assert VECTOR_INDEX in plans["vectorPending"]
    times = []
    for _ in range(5):
        start = process_time_ns()
        result = read()
        times.append((process_time_ns() - start) / 1e6)
        assert result == expected
    return median(times)


def main():
    source = STORE.read_text(encoding="utf-8")
    statements = queries(source)
    upgrade = migration(source, 24)
    for count in (0, 24000):
        with closing(sqlite3.connect(":memory:")) as db:
            db.executescript(SCHEMA + migration(source, 22))
            expected = populate(db, count)
            print(f"sqlite={sqlite3.sqlite_version} rows={count} expected={expected}")
            before = check_and_measure(db, statements, expected, "v23")
            pages = db.execute("PRAGMA page_count").fetchone()[0]
            db.executescript(upgrade)
            version = db.execute("PRAGMA schema_version").fetchone()
            db.executescript(upgrade)
            assert db.execute("PRAGMA schema_version").fetchone() == version, "Migration is not idempotent"
            for index, columns in ((FRAME_INDEX, ["ocrStatus", "id"]), (VECTOR_INDEX, ["modelTag", "frameId"])):
                assert [row[2] for row in db.execute(f"PRAGMA index_info({index})")] == columns
            after = check_and_measure(db, statements, expected, "v24")
            extra = (db.execute("PRAGMA page_count").fetchone()[0] - pages) * db.execute("PRAGMA page_size").fetchone()[0]
            print(f"rows={count} rounds=5 before_cpu_ms={before:.4f} after_cpu_ms={after:.4f} "
                  f"reduction_pct={100 * (1 - after / before):.2f} added_index_bytes={extra}")


if __name__ == "__main__":
    main()
