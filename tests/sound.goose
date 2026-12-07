import termcade from "..";
import loon from "nicodes/loon@25a305e3e68713dd0c5db98dcc2210e3bec3c631";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import riffle from "nicodes/riffle@v0.3.0";
import termcade.sound.session;
import termcade.sound.library;
import termcade.examples.downstack.game;
import termcade.examples.downstack.rules;
import audio;
import math;
import os;
import std;

fn cue_log_is_bounded_and_ordered() {
    termcade::cues_clear();
    termcade::cue(0, 5);
    assert(termcade::cue_count() == 0);
    termcade::cue(3, 7);
    termcade::cue_end_step();
    termcade::cue(4);
    assert(termcade::cue_count() == 2);
    assert(termcade::cue_at(0).id == 3 && termcade::cue_at(0).arg == 7 && termcade::cue_at(0).step == 0);
    assert(termcade::cue_at(1).id == 4 && termcade::cue_at(1).step == 1);
    // A noisy step keeps the first few cues and drops the rest; the next step starts fresh.
    termcade::cues_clear();
    for _ in 20 { termcade::cue(1); }
    assert(termcade::cue_count() == termcade::CUES_PER_STEP);
    termcade::cue_end_step();
    termcade::cue(2);
    assert(termcade::cue_count() == termcade::CUES_PER_STEP + 1);
    // Never more than the pending limit, however many steps pass without a drain.
    for _ in 100 { termcade::cue(1); termcade::cue_end_step(); }
    assert(termcade::cue_count() == termcade::CUES_PENDING);
    termcade::cues_clear();
    assert(termcade::cue_count() == 0);
}

fn setting_persists() {
    let directory = ".artifacts/test-sound-level";
    delete_file(".artifacts/test-sound-level/sound");
    delete_dir(directory);
    assert(termcade::load_sound_level_from(directory) == termcade::SoundLevel.Medium);
    assert(termcade::save_sound_level_to(directory, termcade::SoundLevel.Low));
    assert(termcade::load_sound_level_from(directory) == termcade::SoundLevel.Low);
    assert(write_file_atomic(str(directory, "/sound"), "Deafening\n"));
    assert(termcade::load_sound_level_from(directory) == termcade::SoundLevel.Medium);
    assert(termcade::level_step(termcade::SoundLevel.High, 1) == termcade::SoundLevel.High);
    assert(termcade::level_step(termcade::SoundLevel.Off, -1) == termcade::SoundLevel.Off);
    assert(termcade::level_step(termcade::SoundLevel.Low, 1) == termcade::SoundLevel.Medium);
    assert(termcade::level_gain(termcade::SoundLevel.Off) == 0.0);
    assert(termcade::level_gain(termcade::SoundLevel.Low) < termcade::level_gain(termcade::SoundLevel.High));
    delete_file(".artifacts/test-sound-level/sound");
    delete_dir(directory);
}

fn peak(clip: const riffle::Clip&) -> f64 {
    var best: f64 = 0.0;
    for sample in clip.samples { best = max(best, abs(sample)); }
    return best;
}

fn energy_in(clip: const riffle::Clip&, from_frame: i64, to_frame: i64) -> f64 {
    var total: f64 = 0.0;
    for i in from_frame * 2..to_frame * 2 { total += abs(clip.samples[i]); }
    return total;
}

// The real mixer path, offline: a cue turns into audible stereo frames, and silence when it should not sound.
fn offline_mixer_renders_cues() {
    let clip = termcade_sound::render_cue("downstack", downstack::CUE_CLEAR, 2, 0.5);
    assert(clip.sample_rate == 48000 && clip.channels == 2 && clip.frames() == 24000);
    assert(peak(clip) > 0.05 && peak(clip) <= 1.0);
    // Centred: both channels carry the same samples.
    for frame in 2000 { assert(clip.samples[frame * 2] == clip.samples[frame * 2 + 1]); }
    // The sound is short and then silent.
    assert(energy_in(clip, 0, 6000) > 1.0 && energy_in(clip, 20000, 24000) == 0.0);
    // Louder levels are louder, Off and an unknown cue stay silent.
    let quiet = termcade_sound::render_cue("downstack", downstack::CUE_CLEAR, 2, 0.5, termcade::SoundLevel.Low);
    assert(peak(quiet) > 0.0 && peak(quiet) < peak(clip));
    assert(termcade_sound::render_cue("downstack", downstack::CUE_CLEAR, 2, 0.5, termcade::SoundLevel.Off).samples.len == 0);
    assert(termcade_sound::render_cue("downstack", 999, 0, 0.5).samples.len == 0);
    assert(termcade_sound::render_cue("not-a-game", 1, 0, 0.5).samples.len == 0);
}

fn render_mixed(session: termcade_sound::Session&, frames: i64) -> f64 {
    var out: f32[>..] = [];
    out.resize(frames * 2, 0.0);
    assert(audio::render(out));
    var total: f64 = 0.0;
    for sample in out { total += abs(sample); }
    return total;
}

// Muting, the per-sound cooldown, the voice limit and the silent fallbacks.
fn session_limits() {
    var session = termcade_sound::open_offline_session(termcade::SoundLevel.High, false);
    assert(session.open);
    let move = termcade_sound::downstack_patch(downstack::CUE_MOVE, 0);
    assert(termcade_sound::play(session, move, 1000));
    // The same sound again inside its cooldown is held back; after it, it plays.
    assert(!termcade_sound::play(session, move, 1010));
    assert(termcade_sound::play(session, move, 1000 + move.cooldown_ms));
    assert(session.played == 2 && session.skipped == 1);
    assert(render_mixed(session, 4000) > 1.0);
    // Mute is separate from the level and takes effect at once.
    session.muted = true;
    assert(!termcade_sound::play(session, termcade_sound::downstack_patch(downstack::CUE_LOCK, 0), 5000));
    assert(render_mixed(session, 100) == 0.0);
    session.muted = false;
    // An unknown bank and a silent patch never play and never break the session.
    assert(!termcade_sound::play(session, termcade_sound::Patch {}, 6000));
    assert(!termcade_sound::play(session, termcade_sound::patch(999), 6000));
    // A flood of distinct plays stays within the voice limit: ordinary ones are dropped, priority ones take over.
    var started = 0;
    for i in 40 {
        let pitch = 1.0 + i * 0.001;
        if termcade_sound::play(session, termcade_sound::patch(104, 1.0, pitch, 0.0, 0), 7000) { started++; }
    }
    assert(started == termcade_sound::ACTIVE_LIMIT);
    assert(termcade_sound::play(session, termcade_sound::patch(109, 1.0, 1.0, 0.0, 0, 2), 7000));
    termcade_sound::close_session(session);
    assert(!session.open);
    // A closed session ignores everything without errors (the no-device fallback).
    assert(!termcade_sound::play(session, move, 9000));
    termcade_sound::close_session(session);
}

// Downstack's shipped replay raises the same cues every run, the game's result is unchanged by collecting them, and
// every cue is raised at the simulated step that caused it.
fn downstack_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/downstack/replay.txt", text));
    var quiet = downstack::create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(quiet, termcade::Timing.Fixed, text, plain, offset, downstack::step, downstack::result));
    var game = downstack::create(42, 1);
    var cues: termcade::Cue[>..] = [];
    var result = termcade::Result { .. };
    assert(termcade::replay_cues(game, termcade::Timing.Fixed, text, cues, result, offset, downstack::step, downstack::result));
    assert(result.score == plain.score && result.complete == plain.complete && result.category == plain.category);
    var again = downstack::create(42, 1);
    var cues_again: termcade::Cue[>..] = [];
    assert(termcade::replay_cues(again, termcade::Timing.Fixed, text, cues_again, result, offset, downstack::step, downstack::result));
    assert(cues.len > 0 && cues.len == cues_again.len);
    var counts:    i32[16] = [0; 16];
    var last_step: i32     = -1;
    for i in cues.len {
        assert(cues[i].id == cues_again[i].id && cues[i].arg == cues_again[i].arg && cues[i].step == cues_again[i].step);
        assert(cues[i].step >= last_step);
        last_step = cues[i].step;
        counts[cues[i].id]++;
    }
    assert(counts[downstack::CUE_GO] == 1);
    assert(counts[downstack::CUE_DROP] > 0 && counts[downstack::CUE_ROTATE] + counts[downstack::CUE_MOVE] > 0);
    assert(counts[downstack::CUE_CLEAR] + counts[downstack::CUE_TETRIS] > 0 || game.core.lines == 0);
    // Each sound cue sits on the step where its event happened: the first piece's first tick (two menu steps, the 120 step countdown and
    // one more) raises GO.
    for i in cues.len { if cues[i].id == downstack::CUE_GO { assert(cues[i].step == 123); } }
    // Cues never leak out of the headless run.
    assert(termcade::cue_count() == 0);
}

// Every game's audition list renders: no cue the palette names is silent, empty or clipped.
fn every_audition_renders() {
    for game_id in termcade_sound::GAME_IDS {
        var list: termcade_sound::Audition[>..] = [];
        termcade_sound::auditions(game_id, list);
        for item in list {
            let clip = termcade_sound::render_cue(game_id, item.cue, item.arg, 1.5);
            assert(clip.samples.len > 0);
            let level = peak(clip);
            assert(level > 0.02 && level < 0.98);
        }
    }
}

fn main() {
    cue_log_is_bounded_and_ordered();
    setting_persists();
    offline_mixer_renders_cues();
    session_limits();
    downstack_cues();
    every_audition_renders();
    print("Sound checks passed");
}
