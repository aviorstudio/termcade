namespace termcade_sound;

import examples.cinderwake.game;
import gabble;
import .kit;

// Cinderwake: a swarm game, so everything frequent is a quiet, short tick with a long cooldown (the game already
// sums a step's hits and kills into one cue); the milestones (level-up, Warden, Crown) are the only loud sounds.
// Banks 401 to 415.

fn cinderwake_patch(cue: i32, arg: i32) -> Patch {
    return match cue {
        cinderwake::CUE_HIT => patch(401, 0.4, 1.0 + 0.01 * min(arg, 10), 0.08, 80),
        cinderwake::CUE_KILL => patch(if arg >= 6 { 403 } else { 402 }, 0.45, 1.0, 0.06, 90),
        cinderwake::CUE_HURT => patch(404, 0.8, 1.0, 0.0, 200, 2),
        cinderwake::CUE_XP => patch(405, 0.3, 1.0 + 0.05 * min(arg, 6), 0.03, 150),
        cinderwake::CUE_LEVEL => patch(406, 0.8, 1.0, 0.0, 300, 2),
        cinderwake::CUE_CHOOSE => patch(407, 0.65, 1.0, 0.0, 80, 2),
        cinderwake::CUE_EVOLVE => patch(408, 0.9, 1.0, 0.0, 400, 2),
        cinderwake::CUE_DASH => patch(409, 0.55, 1.0, 0.03, 150),
        cinderwake::CUE_WARDEN => patch(410, 0.75, 1.0, 0.0, 600, 2),
        cinderwake::CUE_BOSS => patch(411, 0.9, 1.0, 0.0, 1000, 2),
        cinderwake::CUE_BOSS_HIT => patch(412, 0.5, 1.0, 0.05, 140),
        cinderwake::CUE_BOSS_DOWN => patch(413, 0.95, 1.0, 0.0, 1000, 2),
        cinderwake::CUE_OVER => patch(414, 0.85, 1.0, 0.0, 800, 2),
        cinderwake::CUE_WIN => patch(415, 0.9, 1.0, 0.0, 800, 2),
        _ => Patch {},
    };
}

fn cinderwake_render(bank: i32) -> gabble::Clip {
    if bank == 401 { return noise(7000.0, 0.03, 0.6, 5000.0, 0.0, 0.012, 4); }
    if bank == 402 { return tone(gabble::Wave.Triangle, 340.0, 170.0, 0.06, 0.45, 0.03); }
    if bank == 403 {
        var out = canvas(0.14);
        layer(out, tone(gabble::Wave.Triangle, 260.0, 110.0, 0.1, 0.5, 0.05));
        layer(out, noise(5000.0, 0.07, 0.25, 3500.0, 700.0, 0.04, 6));
        return out;
    }
    if bank == 404 {
        var out = canvas(0.25);
        layer(out, tone(gabble::Wave.Square, 240.0, 110.0, 0.16, 0.35, 0.07, 0.5, 2500.0));
        layer(out, noise(3500.0, 0.1, 0.25, 2000.0, 500.0, 0.05, 8));
        return out;
    }
    if bank == 405 { return tone(gabble::Wave.Sine, pent(8), pent(10), 0.035, 0.4, 0.02); }
    if bank == 406 {
        var out = melody(gabble::Wave.Triangle, [5, 7, 8, 10, 12], 0.07, 0.45);
        layer(out, melody(gabble::Wave.Sine, [7, 8, 10, 12, 13], 0.07, 0.25));
        return out;
    }
    if bank == 407 { return melody(gabble::Wave.Square, [8, 10], 0.05, 0.32, 0.25); }
    if bank == 408 {
        var out = canvas(0.9);
        layer(out, melody(gabble::Wave.Square, [5, 8, 10, 12, 15], 0.07, 0.28, 0.25));
        layer(out, melody(gabble::Wave.Triangle, [0, 3, 5, 7, 10], 0.07, 0.4));
        layer(out, tone(gabble::Wave.Sine, pent(15), 0.0, 0.45, 0.28, 0.35), 0.35);
        layer(out, noise(9000.0, 0.2, 0.15, 2000.0, 8000.0, 0.1, 9), 0.0);
        return out;
    }
    if bank == 409 {
        var out = canvas(0.16);
        layer(out, noise(8000.0, 0.12, 0.3, 700.0, 5000.0, 0.04, 10));
        layer(out, tone(gabble::Wave.Sine, 300.0, 620.0, 0.1, 0.3, 0.05));
        return out;
    }
    if bank == 410 {
        var out = canvas(0.6);
        layer(out, tone(gabble::Wave.Triangle, 110.0, 92.0, 0.5, 0.5, 0.2, 0.5, 900.0));
        layer(out, tone(gabble::Wave.Triangle, pent(1), pent(0), 0.4, 0.2, 0.2), 0.15);
        return out;
    }
    if bank == 411 {
        var out = canvas(1.2);
        layer(out, tone(gabble::Wave.Sine, 82.0, 55.0, 1.0, 0.6, 0.2));
        layer(out, melody(gabble::Wave.Triangle, [0, 0, 0], 0.25, 0.4, 0.5, 0.1), 0.0);
        layer(out, noise(1500.0, 0.8, 0.15, 500.0, 200.0, 0.2, 11));
        return out;
    }
    if bank == 412 { return tone(gabble::Wave.Triangle, 150.0, 90.0, 0.07, 0.55, 0.04); }
    if bank == 413 {
        var out = canvas(1.2);
        layer(out, noise(4000.0, 0.7, 0.45, 5000.0, 300.0, 0.3, 12));
        layer(out, tone(gabble::Wave.Sine, 100.0, 38.0, 0.8, 0.6, 0.25));
        layer(out, melody(gabble::Wave.Triangle, [5, 8, 10, 12], 0.1, 0.35), 0.55);
        return out;
    }
    if bank == 414 {
        var out = canvas(0.9);
        layer(out, melody(gabble::Wave.Triangle, [8, 5, 3, 0], 0.14, 0.5));
        layer(out, tone(gabble::Wave.Sine, 110.0, 50.0, 0.6, 0.45, 0.25), 0.1);
        return out;
    }
    if bank == 415 {
        var out = melody(gabble::Wave.Square, [5, 7, 8, 10, 12, 13], 0.09, 0.28, 0.25);
        layer(out, melody(gabble::Wave.Triangle, [0, 2, 3, 5, 7, 8], 0.09, 0.4));
        layer(out, tone(gabble::Wave.Triangle, pent(15), 0.0, 0.5, 0.3, 0.4), 0.55);
        return out;
    }
    return gabble::Clip {};
}

fn cinderwake_auditions(out: Audition[>..]&) {
    out.push(Audition { "hit", cinderwake::CUE_HIT, 3 });
    out.push(Audition { "kill", cinderwake::CUE_KILL, 1 });
    out.push(Audition { "kill-many", cinderwake::CUE_KILL, 8 });
    out.push(Audition { "hurt", cinderwake::CUE_HURT, 12 });
    out.push(Audition { "xp", cinderwake::CUE_XP, 2 });
    out.push(Audition { "level", cinderwake::CUE_LEVEL, 5 });
    out.push(Audition { "choose", cinderwake::CUE_CHOOSE, 0 });
    out.push(Audition { "evolve", cinderwake::CUE_EVOLVE, 0 });
    out.push(Audition { "dash", cinderwake::CUE_DASH, 0 });
    out.push(Audition { "warden", cinderwake::CUE_WARDEN, 0 });
    out.push(Audition { "boss", cinderwake::CUE_BOSS, 0 });
    out.push(Audition { "boss-hit", cinderwake::CUE_BOSS_HIT, 0 });
    out.push(Audition { "boss-down", cinderwake::CUE_BOSS_DOWN, 0 });
    out.push(Audition { "over", cinderwake::CUE_OVER, 0 });
    out.push(Audition { "win", cinderwake::CUE_WIN, 0 });
}
