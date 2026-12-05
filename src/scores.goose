namespace termcade;

import os;
import std;

struct HighScore { value: i64 = 0, failed: bool = false }

fn data_home() -> u8[>..] {
    var path: u8[>..] = [];
    if env("XDG_DATA_HOME", path) && path.len > 0 { return path; }
    if env("LOCALAPPDATA", path) && path.len > 0 { return path; }
    if env("HOME", path) && path.len > 0 {
        let mac = str(path, "/Library/Application Support");
        if is_dir(mac) { return mac; }
        path.append("/.local/share");
    }
    return path;
}

// Category 0 keeps the original `game-<id>` folder so earlier records stay valid. Other
// categories (game modes) get `game-<id>-mode<n>`.
fn score_directory(id: const u8[:], category: i32 = 0) -> u8[>..] {
    let home = data_home();
    if id.len == 0 || home.len == 0 { return []; }
    if category == 0 { return str(home, "/termcade/goose-scores/game-", id); }
    return str(home, "/termcade/goose-scores/game-", id, "-mode", category);
}

// A better record: higher for points, lower for times. Zero means no record yet.
fn better(timed: bool, candidate: i64, current: i64) -> bool {
    return if timed { candidate > 0 && (current == 0 || candidate < current) } else { candidate > current };
}

fn high_score(id: const u8[:], category: i32 = 0, timed: bool = false) -> HighScore {
    let directory = score_directory(id, category);
    var record = HighScore { .. };
    var entries: u8[>..] = [];
    if directory.len == 0 || !is_dir(directory) { return record; }
    if !list_dir(directory, entries) { record.failed = true; return record; }
    var start = 0;
    for i in entries.len {
        if entries[i] != '\n' { continue; }
        let name = entries[start..i];
        var value: u64 = 0;
        if seed_value(name, value) && value <= 9223372036854775807 && file_exists(str(directory, "/", name)) {
            if better(timed, value as i64, record.value) { record.value = value as i64; }
        }
        start = i + 1;
    }
    return record;
}

recursive fn ensure_directory(path: const u8[:]) -> bool {
    if is_dir(path) { return true; }
    var slash = path.len - 1;
    while slash > 0 && path[slash] != '/' && path[slash] != '\\' { slash--; }
    if slash > 0 && !ensure_directory(path[..slash]) { return false; }
    return make_dir(path);
}

fn record_score(record: HighScore&, id: const u8[:], value: i64, category: i32 = 0, timed: bool = false) {
    if !better(timed, value, record.value) { return; }
    record.value = value;
    let directory = score_directory(id, category);
    if directory.len == 0 { return; }
    // Independent records preserve the maximum when two arcade sessions finish
    // concurrently. A lower score never replaces a higher one.
    record.failed = !ensure_directory(directory)
        || !write_file_atomic(str(directory, "/", value), "Termcade local high score\n");
}
