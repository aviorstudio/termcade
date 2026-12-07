namespace termcade_sound;

import riffle;
import riffle.synth;
import math;
import std;

// The arcade's shared sound palette. Every sound is synthesized with Riffle at start-up (lazily, the first time
// it is needed), so Termcade ships no audio files. Cohesion rules the per-game files follow:
//   * Pitch comes from one A minor pentatonic scale (`pent`), so any two sounds are consonant.
//   * Short and soft: most sounds are 30 to 250 ms, peak well under full scale, with a quick release.
//   * Two timbres: a pulse (duty 0.25 or 0.5) for things the player does and a triangle or filtered noise for
//     the world reacting. Sine is for gentle confirmations.
//   * Rising pitch means good (pickup, clear, win); falling pitch means bad (hit, leak, game over).

const RATE: i32 = 32000;

// What a cue sounds like: which rendered sound, how loud and at what pitch, plus the rate limits that keep dense
// games from turning into noise.
struct Patch {
    // Sound number (game number times 100 plus a local index, 1 and up). Zero is silent.
    bank:   i32 = 0,
    volume: f64 = 1.0,
    pitch:  f64 = 1.0,
    // Random pitch spread as a fraction, so repeats do not sound identical (0.04 is plus or minus 4 percent).
    jitter: f64 = 0.0,
    // Shortest gap between two plays of this sound.
    cooldown_ms: i32 = 40,
    // 2 may take a voice from the oldest sound when every voice is busy; 1 is dropped instead.
    priority: i32 = 1,
    pan:      f64 = 0.0,
}

fn patch(bank: i32, volume: f64 = 1.0, pitch: f64 = 1.0, jitter: f64 = 0.0, cooldown_ms: i32 = 40, priority: i32 = 1, pan: f64 = 0.0) -> Patch {
    return Patch { bank, volume, pitch, jitter, cooldown_ms, priority, pan };
}

// Frequency `steps` semitones from A3 (220 Hz).
fn semis(steps: f64) -> f64 { return 220.0 * pow(2.0, steps / 12.0); }

// A minor pentatonic degree (0 is A3, 5 is A4, negative goes below): A C D E G.
fn pent(degree: i32) -> f64 {
    let notes = [0, 3, 5, 7, 10];
    let octave = floor(degree / 5.0) as i32;
    let index = degree - octave * 5;
    return semis(notes[index] + 12 * octave);
}

// One tone as a clip. `to` above 0 glides to that frequency over `seconds`.
fn tone(wave: riffle::Wave, hz: f64, to: f64, seconds: f64, volume: f64 = 0.5, release: f64 = 0.03,
    duty: f64 = 0.5, lowpass: f64 = 0.0, attack: f64 = 0.002) -> riffle::Clip {
    let clip, error = riffle::synth_tone(riffle::Tone {
        wave:     wave, frequency: hz, end_frequency: to, duration: seconds, duty: duty, lowpass: lowpass, volume: volume, sample_rate: RATE,
        envelope: riffle::Envelope { attack: attack, decay: seconds * 0.5, sustain: 0.6, release: release }, ..
    });
    return clip;
}

// Filtered noise: `rate` is how often a new random value is picked (lower is rougher), `to` above 0 sweeps the
// low-pass cutoff from `lowpass` by the end.
fn noise(rate: f64, seconds: f64, volume: f64 = 0.4, lowpass: f64 = 4000.0, to: f64 = 0.0, release: f64 = 0.05,
    seed: u64 = 1) -> riffle::Clip {
    let clip, error = riffle::synth_tone(riffle::Tone {
        wave:     riffle::Wave.Noise, frequency: rate, duration: seconds, lowpass: lowpass, lowpass_end: to, volume: volume, sample_rate: RATE,
        envelope: riffle::Envelope { attack: 0.001, decay: seconds * 0.7, sustain: 0.15, release: release }, seed: seed, ..
    });
    return clip;
}

// A silent clip to layer parts into.
fn canvas(seconds: f64) -> riffle::Clip {
    let clip, error = riffle::silence(seconds, RATE);
    return clip;
}

// Mix `part` into `into` `at` seconds in, scaled by `gain`.
fn layer(into: riffle::Clip&, part: riffle::Clip, at: f64 = 0.0, gain: f64 = 1.0) {
    if part.samples.len == 0 { return; }
    let error = riffle::mix_into(into, part, at, gain);
}

// Notes of `seconds` each in a row, as an arpeggio or melody; `degrees` are pentatonic steps.
fn melody(wave: riffle::Wave, degrees: const i32[:], seconds: f64, volume: f64 = 0.45, duty: f64 = 0.5, gap: f64 = 0.0) -> riffle::Clip {
    var out = canvas(seconds * degrees.len + gap * degrees.len + 0.06);
    for degree, index in degrees {
        layer(out, tone(wave, pent(degree), 0.0, seconds, volume, 0.025, duty), (seconds + gap) * index);
    }
    return out;
}
