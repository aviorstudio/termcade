namespace termcade;

import .scores;
import os;
import std;

// ---- Sound cues ----
//
// A game reports what happened as small numbered cues and never plays anything itself: `cue(id, arg)` is
// output of a step, like the score. The arcade marks the end of each simulated step with `cue_end_step`, and
// the host (the Library) drains the list after a wake, in order, and decides what each cue sounds like. Cues
// are not game state, replays never read them, and `dev check` simply never drains them, so a game behaves
// identically with sound on, off or unavailable.
//
// Cue ids are the game's own (1 and up; 0 is ignored) and `arg` is a small number the game may attach (a
// count, a material, a level). Keep cues sparse: the buffer is bounded, extra cues in one step are dropped,
// and the host rate-limits dense ones.

const CUES_PER_STEP = 6;
const CUES_PENDING = 64;

struct Cue {
    id:  i32 = 0,
    arg: i32 = 0,
    // The simulated step within the wake that raised it, from 0.
    step: i32 = 0,
}

struct CueLog {
    items:      Cue[CUES_PENDING] = [Cue { .. }; CUES_PENDING],
    count:      i32               = 0,
    step:       i32               = 0,
    step_count: i32               = 0,
    dropped:    i64               = 0,
}

var cue_log: CueLog = CueLog { .. };

fn cue(id: i32, arg: i32 = 0) {
    if id <= 0 { return; }
    let log .= cue_log;
    if log.step_count >= CUES_PER_STEP || log.count >= CUES_PENDING { log.dropped++; return; }
    log.items[log.count] = Cue { id, arg, log.step };
    log.count++;
    log.step_count++;
}

// Called by the arcade after every completed simulation step.
fn cue_end_step() {
    let log .= cue_log;
    log.step++;
    log.step_count = 0;
}

fn cue_count() -> i32 { return cue_log.count; }
fn cue_at(index: i32) -> Cue { return cue_log.items[index]; }

// Forget pending cues and start counting steps from zero again.
fn cues_clear() {
    let log .= cue_log;
    log.count = 0;
    log.step = 0;
    log.step_count = 0;
}

// ---- Sound setting ----

enum SoundLevel { Off, Low, Medium, High }

fn level_name(level: SoundLevel) -> const u8[:] {
    return match level { Off => "Off", Low => "Low", Medium => "Medium", High => "High" };
}

fn level_from_name(text: const u8[:], level: SoundLevel&) -> bool {
    for candidate in [SoundLevel.Off, SoundLevel.Low, SoundLevel.Medium, SoundLevel.High] {
        if level_name(candidate) == text { level = candidate; return true; }
    }
    return false;
}

// Next or previous level, stopping at the ends.
fn level_step(level: SoundLevel, delta: i32) -> SoundLevel {
    let all = [SoundLevel.Off, SoundLevel.Low, SoundLevel.Medium, SoundLevel.High];
    var at = 0;
    for candidate, index in all { if candidate == level { at = index as i32; } }
    return all[clamp(at + delta, 0, all.len as i32 - 1)];
}

// Master gain for a level.
fn level_gain(level: SoundLevel) -> f64 {
    return match level { Off => 0.0, Low => 0.35, Medium => 0.65, High => 1.0 };
}

fn sound_file(directory: const u8[:]) -> u8[>..] { return if directory.len == 0 { [] } else { str(directory, "/sound") }; }

// The saved level in `directory`; Medium when none is saved or the file is not a level.
fn load_sound_level_from(directory: const u8[:]) -> SoundLevel {
    var text: u8[>..] = [];
    var level = SoundLevel.Medium;
    let path = sound_file(directory);
    if path.len == 0 || !read_file(path, text) { return SoundLevel.Medium; }
    var end = text.len;
    while end > 0 && (text[end - 1] == '\n' || text[end - 1] == '\r' || text[end - 1] == ' ') { end--; }
    if !level_from_name(text[..end], level) { return SoundLevel.Medium; }
    return level;
}

fn save_sound_level_to(directory: const u8[:], level: SoundLevel) -> bool {
    let path = sound_file(directory);
    return path.len > 0 && ensure_directory(directory) && write_file_atomic(path, str(level_name(level), "\n"));
}

fn load_sound_level() -> SoundLevel { return load_sound_level_from(detail_directory()); }
fn save_sound_level(level: SoundLevel) -> bool { return save_sound_level_to(detail_directory(), level); }

// Whether the environment asks for silence: TERMCADE_MUTE set to anything but empty or 0.
fn mute_from_environment() -> bool {
    var text: u8[>..] = [];
    return env("TERMCADE_MUTE", text) && text.len > 0 && text[..] != "0";
}
