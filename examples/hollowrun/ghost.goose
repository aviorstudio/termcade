namespace hollowrun;

import .world;
import termcade;
import os;
import std;

// The best Daily run is kept as its per-tick hop and dash masks in the replay token format, in a
// `ghost` file next to the Daily score records (`goose-scores/game-hollowrun-mode1/ghost`; the
// score store ignores names that are not numbers). Line one is the seed, line two the score. A
// ghost only races the run with the same seed, so yesterday's Daily ghost retires by itself.

fn ghost_path() -> u8[>..] {
    let directory = termcade::score_directory("hollowrun", 1);
    if directory.len == 0 { return []; }
    return str(directory, "/ghost");
}

const MAX_TICKS: i64 = 36000;

fn mask_bits(mask: u8) -> u32 {
    return (if (mask & 1) != 0 { termcade::bit(termcade::Button.A) } else { 0 })
        | (if (mask & 2) != 0 { termcade::bit(termcade::Button.B) } else { 0 });
}

fn pack_mask(mask: u32) -> u8 {
    return (if (mask & termcade::bit(termcade::Button.A)) != 0 { 1 } else { 0 })
        | (if (mask & termcade::bit(termcade::Button.B)) != 0 { 2 } else { 0 });
}

// Run-length encode the first `count` packed per-tick masks.
fn encode_masks(masks: const u8[:], count: i64, out: u8[>..]&) {
    var run:  i64 = 0;
    var held: u32 = 0;
    for i in count {
        let mask = mask_bits(masks[i]);
        if run > 0 && mask == held { run++; continue; }
        if run > 0 { termcade::format_run(run, held, "", out); }
        run = 1;
        held = mask;
    }
    if run > 0 { termcade::format_run(run, held, "", out); }
}

// Expand replay tokens back to packed masks. Returns the tick count, or -1 for malformed text.
fn decode_masks(text: const u8[:], masks: u8[:]) -> i64 {
    var count: i64 = 0;
    var start = 0;
    while start < text.len {
        if text[start] <= ' ' { start++; continue; }
        var end = start + 1;
        while end < text.len && text[end] > ' ' { end++; }
        var run = termcade::ReplayRun { 1, 0, termcade::Input { .. } };
        if !termcade::parse_run(text[start..end], run) { return -1; }
        if count + run.count > MAX_TICKS { return -1; }
        for _ in run.count { masks[count] = pack_mask(run.held); count++; }
        start = end;
    }
    return count;
}

fn first_line(text: const u8[:], at: i64&) -> const u8[:] {
    let begin = at;
    while at < text.len && text[at] != '\n' { at++; }
    let line = text[begin..at];
    if at < text.len { at++; }
    return line;
}

fn parse_number(text: const u8[:], prefix: const u8[:], value: u64&) -> bool {
    if text.len <= prefix.len || text[..prefix.len] != prefix { return false; }
    return termcade::seed_value(text[prefix.len..], value);
}

// Loads the stored ghost for `seed` into `masks` and returns its tick count and score, or 0 ticks.
fn load_ghost(seed: u64, masks: u8[:], score: i64&) -> i64 {
    let path = ghost_path();
    var text: u8[>..] = [];
    if path.len == 0 || !file_exists(path) || !read_file(path, text) { return 0; }
    var at = 0;
    var stored_seed:  u64 = 0;
    var stored_score: u64 = 0;
    if !parse_number(first_line(text, at), "seed ", stored_seed) || stored_seed != seed { return 0; }
    if !parse_number(first_line(text, at), "score ", stored_score) || stored_score > 1000000000 { return 0; }
    let count = decode_masks(text[at..], masks);
    if count <= 0 { return 0; }
    score = stored_score as i64;
    return count;
}

fn save_ghost(seed: u64, masks: const u8[:], count: i64, score: i64) -> bool {
    let path = ghost_path();
    if path.len == 0 || count <= 0 || count > MAX_TICKS { return false; }
    var text: u8[>..] = [];
    text.append(str("seed ", seed, "\nscore ", score, "\n"));
    encode_masks(masks, count, text);
    text.push('\n');
    let directory = termcade::score_directory("hollowrun", 1);
    return termcade::ensure_directory(directory) && write_file_atomic(path, text);
}
