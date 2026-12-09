namespace termcade_sound;

import gabble;
import .kit;

// The Library, settings and start-up splash. Cue ids for `ui`.
const UI_MOVE = 1;
const UI_CONFIRM = 2;
const UI_START = 3;
const UI_BACK = 4;
const UI_ADJUST = 5;
const UI_OPEN = 6;
const UI_UNMUTE = 7;
const UI_STING = 8;
const UI_LIMIT = 8;

fn library_patch(cue: i32, arg: i32) -> Patch {
    if cue < 1 || cue > UI_LIMIT { return Patch {}; }
    // Banks 801 to 808 follow the cue ids.
    return match cue {
        UI_MOVE => patch(800 + cue, 0.55, 1.0, 0.02, 20),
        UI_ADJUST => patch(800 + cue, 0.6, 1.0, 0.02, 20),
        UI_STING => patch(800 + cue, 0.9, 1.0, 0.0, 200, 2),
        _ => patch(800 + cue, 0.7, 1.0, 0.0, 40, 2),
    };
}

fn library_render(bank: i32) -> gabble::Clip {
    let cue = bank - 800;
    if cue == UI_MOVE { return tone(gabble::Wave.Triangle, pent(5), 0.0, 0.035, 0.5, 0.015); }
    if cue == UI_CONFIRM { return melody(gabble::Wave.Square, [5, 8], 0.05, 0.4, 0.25); }
    if cue == UI_START { return melody(gabble::Wave.Square, [5, 7, 8, 10], 0.045, 0.4, 0.25); }
    if cue == UI_BACK { return melody(gabble::Wave.Triangle, [8, 5], 0.05, 0.5); }
    if cue == UI_ADJUST { return tone(gabble::Wave.Sine, pent(7), 0.0, 0.05, 0.5, 0.02); }
    if cue == UI_OPEN { return tone(gabble::Wave.Sine, pent(3), pent(5), 0.07, 0.5, 0.03); }
    if cue == UI_UNMUTE { return melody(gabble::Wave.Sine, [5, 7], 0.05, 0.5); }
    if cue == UI_STING {
        // A low thump as the letters lock, then a rising shimmer above a soft A.
        var out = canvas(1.1);
        layer(out, tone(gabble::Wave.Sine, 110.0, 55.0, 0.14, 0.6, 0.06));
        layer(out, noise(9000.0, 0.1, 0.18, 6000.0, 1500.0, 0.05, 3));
        layer(out, tone(gabble::Wave.Sine, pent(0), 0.0, 0.55, 0.25, 0.35, 0.5, 0.0, 0.02), 0.0);
        layer(out, tone(gabble::Wave.Triangle, pent(5), 0.0, 0.4, 0.3, 0.4, 0.5, 0.0, 0.01), 0.04);
        layer(out, tone(gabble::Wave.Triangle, pent(8), 0.0, 0.4, 0.26, 0.4, 0.5, 0.0, 0.01), 0.11);
        layer(out, tone(gabble::Wave.Sine, pent(10), 0.0, 0.4, 0.24, 0.45, 0.5, 0.0, 0.01), 0.18);
        return out;
    }
    return gabble::Clip {};
}

fn library_auditions(out: Audition[>..]&) {
    out.push(Audition { "move", UI_MOVE, 0 });
    out.push(Audition { "confirm", UI_CONFIRM, 0 });
    out.push(Audition { "start", UI_START, 0 });
    out.push(Audition { "back", UI_BACK, 0 });
    out.push(Audition { "adjust", UI_ADJUST, 0 });
    out.push(Audition { "open", UI_OPEN, 0 });
    out.push(Audition { "unmute", UI_UNMUTE, 0 });
    out.push(Audition { "sting", UI_STING, 0 });
}
