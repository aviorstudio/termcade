namespace termcade_sound;

import termcade;
import riffle;
import riffle.playback;
import audio;
import std;
import .kit;
import .library;
import .downstack;
import .glyphstorm;
import .hollowrun;
import .cinderwake;
import .wardline;
import .gravwell;
import .silt;

// The host's audio session. The Library owns one for the whole run: it opens the mixer once before the terminal
// session, plays the cues the games report and the Library's own sounds, and closes the mixer afterwards. Every
// failure (no device, a sound that will not render, too many voices) degrades to silence and is never printed:
// the terminal is showing the arcade.

const BANK_SLOTS = 1000;
const TRACKED = 24;
// Sounds playing at once before new ones are dropped (priority 2 sounds take over the oldest instead).
const ACTIVE_LIMIT = 10;

struct Session {
    // The mixer is open (a device, or offline for tests).
    open:  bool                 = false,
    level: termcade::SoundLevel = termcade::SoundLevel.Medium,
    // Silenced by --mute, TERMCADE_MUTE or the mute key, without touching the saved level.
    muted:   bool                     = false,
    sounds:  audio::Sound[BANK_SLOTS] = [audio::Sound { id: 0 }; BANK_SLOTS],
    failed:  bool[BANK_SLOTS]         = [false; BANK_SLOTS],
    last_ms: i64[BANK_SLOTS]          = [-1000000; BANK_SLOTS],
    voices:  audio::Voice[TRACKED]    = [audio::Voice { id: 0 }; TRACKED],
    tracked: i32                      = 0,
    jitter:  u64                      = 88172645463325252,
    // Cues played and cues held back (muted, rate limited, no voice or no sound), for tests.
    played:  i64 = 0,
    skipped: i64 = 0,
}

// Open the default device. A failure leaves a closed session that ignores every cue.
fn open_session(level: termcade::SoundLevel, muted: bool) -> Session {
    var session = Session { level: level, muted: muted, .. };
    session.open = audio::open();
    return session;
}

// The same mixer without a device or thread, for tests that render its output with `audio::render`.
fn open_offline_session(level: termcade::SoundLevel, muted: bool, sample_rate: i32 = 48000) -> Session {
    var session = Session { level: level, muted: muted, .. };
    session.open = audio::open_offline(sample_rate);
    return session;
}

fn close_session(session: Session&) {
    if !session.open { return; }
    for i in BANK_SLOTS {
        if session.sounds[i].id != 0 { audio::release_sound(session.sounds[i]); session.sounds[i] = audio::Sound { id: 0 }; }
    }
    audio::close();
    session.open = false;
    session.tracked = 0;
}

fn silent(session: Session&) -> bool { return !session.open || session.muted || session.level == termcade::SoundLevel.Off; }

fn render_bank(bank: i32) -> riffle::Clip {
    let game = bank / 100;
    if game == 1 { return downstack_render(bank); }
    if game == 2 { return glyphstorm_render(bank); }
    if game == 3 { return hollowrun_render(bank); }
    if game == 4 { return cinderwake_render(bank); }
    if game == 5 { return wardline_render(bank); }
    if game == 6 { return gravwell_render(bank); }
    if game == 7 { return silt_render(bank); }
    if game == 8 { return library_render(bank); }
    return riffle::Clip {};
}

// The patch a game's cue maps to; a cue the palette does not know (or an unknown game) is silent.
fn patch_for(game_id: const u8[:], cue: i32, arg: i32) -> Patch {
    if game_id == "downstack" { return downstack_patch(cue, arg); }
    if game_id == "glyphstorm" { return glyphstorm_patch(cue, arg); }
    if game_id == "hollowrun" { return hollowrun_patch(cue, arg); }
    if game_id == "cinderwake" { return cinderwake_patch(cue, arg); }
    if game_id == "wardline" { return wardline_patch(cue, arg); }
    if game_id == "gravwell" { return gravwell_patch(cue, arg); }
    if game_id == "silt" { return silt_patch(cue, arg); }
    if game_id == "library" { return library_patch(cue, arg); }
    return Patch {};
}

// The rendered sound for `bank`, rendering it on first use. Zero means silent (an unknown bank or a failure).
fn sound_for(session: Session&, bank: i32) -> audio::Sound {
    if bank <= 0 || bank >= BANK_SLOTS { return audio::Sound { id: 0 }; }
    if session.sounds[bank].id != 0 || session.failed[bank] { return session.sounds[bank]; }
    session.failed[bank] = true;
    let clip = render_bank(bank);
    if clip.samples.len == 0 { return audio::Sound { id: 0 }; }
    let sound, error = riffle::sound_from_clip(clip);
    if error.ok() { session.sounds[bank] = sound; session.failed[bank] = false; }
    return session.sounds[bank];
}

// Sounds still playing, forgetting the finished ones.
fn active(session: Session&) -> i32 {
    var kept: i32 = 0;
    for i in session.tracked {
        let voice = session.voices[i];
        if audio::playing(voice) { session.voices[kept] = voice; kept++; }
    }
    session.tracked = kept;
    return kept;
}

fn next_jitter(session: Session&) -> f64 {
    session.jitter ^= session.jitter << 13;
    session.jitter ^= session.jitter >> 7;
    session.jitter ^= session.jitter << 17;
    return (session.jitter >> 11) / 4503599627370496.0 - 1.0;
}

// Play one patch at `now_ms` (the host's clock, so tests can pass their own). Returns whether it started.
fn play(session: Session&, patch: Patch, now_ms: i64) -> bool {
    if patch.bank <= 0 || silent(session) { session.skipped++; return false; }
    if now_ms - session.last_ms[patch.bank] < patch.cooldown_ms { session.skipped++; return false; }
    let sound = sound_for(session, patch.bank);
    if sound.id == 0 { session.skipped++; return false; }
    if active(session) >= ACTIVE_LIMIT {
        if patch.priority < 2 { session.skipped++; return false; }
        audio::stop(session.voices[0]);
        for i in 1..session.tracked { session.voices[i - 1] = session.voices[i]; }
        session.tracked--;
    }
    let gain = termcade::level_gain(session.level);
    let pitch = clamp(patch.pitch * (1.0 + patch.jitter * next_jitter(session)), 0.125, 8.0);
    let voice = audio::play(sound, clamp(patch.volume * gain, 0.0, 1.0) as! f32, clamp(patch.pan, -1.0, 1.0) as! f32, pitch as! f32);
    if voice.id == 0 { session.skipped++; return false; }
    session.last_ms[patch.bank] = now_ms;
    if session.tracked < TRACKED { session.voices[session.tracked] = voice; session.tracked++; }
    session.played++;
    return true;
}

// Play a Library sound (see `sound_library.goose`).
fn ui(session: Session&, cue: i32, now_ms: i64) -> bool { return play(session, library_patch(cue, 0), now_ms); }

// Play every cue the running game reported since the last call, in order, then forget them.
fn flush(session: Session&, game_id: const u8[:], now_ms: i64) {
    for i in termcade::cue_count() {
        let cue = termcade::cue_at(i);
        play(session, patch_for(game_id, cue.id, cue.arg), now_ms);
    }
    termcade::cues_clear();
}

// ---- Auditioning ----

// One named cue to listen to: each game file lists its cues (with a representative `arg`) in `<game>_auditions`.
struct Audition {
    name: const u8[:],
    cue:  i32,
    arg:  i32,
}

fn auditions(game_id: const u8[:], out: Audition[>..]&) {
    if game_id == "downstack" { downstack_auditions(out); }
    else if game_id == "glyphstorm" { glyphstorm_auditions(out); }
    else if game_id == "hollowrun" { hollowrun_auditions(out); }
    else if game_id == "cinderwake" { cinderwake_auditions(out); }
    else if game_id == "wardline" { wardline_auditions(out); }
    else if game_id == "gravwell" { gravwell_auditions(out); }
    else if game_id == "silt" { silt_auditions(out); }
    else if game_id == "library" { library_auditions(out); }
}

const GAME_IDS: const u8[:][8] = ["library", "downstack", "glyphstorm", "hollowrun", "cinderwake", "wardline", "gravwell", "silt"];

// What one cue sounds like through the real mixer path: the cue is played into an offline mixer and `seconds` of
// the stereo output are returned as a clip at the mixer rate. An empty clip means the cue is silent.
fn render_cue(game_id: const u8[:], cue: i32, arg: i32, seconds: f64, level: termcade::SoundLevel = termcade::SoundLevel.High) -> riffle::Clip {
    var session = open_offline_session(level, false);
    if !session.open { return riffle::Clip {}; }
    let started = play(session, patch_for(game_id, cue, arg), 0);
    var out = riffle::Clip { sample_rate: 48000, channels: 2, samples: [] };
    if started {
        out.samples.resize((seconds * 48000.0) as! i64 * 2, 0.0);
        audio::render(out.samples);
    }
    close_session(session);
    return out;
}
