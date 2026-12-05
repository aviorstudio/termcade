namespace termcade_sound;

import examples.glyphstorm.game;
import riffle;
import .kit;

// Glyphstorm: typing is a quiet pulse tick, kills are short rising runs (longer words climb higher), the world
// answers with triangle and noise (shield break, hull damage). Banks 201 to 217.

fn glyphstorm_patch(cue: i32, arg: i32) -> Patch {
    return match cue {
        glyphstorm::CUE_HIT => patch(201, 0.3, 1.0 + 0.02 * min(arg, 4), 0.04, 30),
        glyphstorm::CUE_MISS => patch(202, 0.5, 1.0, 0.03, 70),
        glyphstorm::CUE_LOCK => patch(203, 0.4, 1.0, 0.02, 60),
        glyphstorm::CUE_KILL => patch(204 + (if arg <= 3 { 0 } else if arg <= 5 { 1 } else { 2 }), 0.65, 1.0, 0.03, 40),
        glyphstorm::CUE_KILL_BIG => patch(207, 0.85, 1.0, 0.0, 120, 2),
        glyphstorm::CUE_SHIELD => patch(208, 0.6, 1.0, 0.03, 80),
        glyphstorm::CUE_DAMAGE => patch(209, 0.9, 1.0 - 0.06 * min(arg, 3), 0.0, 200, 2),
        glyphstorm::CUE_WAVE => patch(210, 0.7, 1.0 + 0.04 * min(arg, 6), 0.0, 400, 2),
        glyphstorm::CUE_BOSS => patch(211, 0.85, 1.0, 0.0, 800, 2),
        glyphstorm::CUE_CLEAR => patch(212, 0.8, 1.0, 0.0, 500, 2),
        glyphstorm::CUE_POWER => patch(213 + clamp(arg, 0, 2), 0.8, 1.0, 0.0, 300, 2),
        glyphstorm::CUE_TIER => patch(216, 0.6, 1.0 + 0.05 * min(arg, 5), 0.0, 200),
        glyphstorm::CUE_OVER => patch(217, 0.85, 1.0, 0.0, 800, 2),
        _ => Patch {},
    };
}

fn glyphstorm_render(bank: i32) -> riffle::Clip {
    if bank == 201 { return tone(riffle::Wave.Square, pent(10), 0.0, 0.018, 0.22, 0.012, 0.25); }
    if bank == 202 { return tone(riffle::Wave.Triangle, pent(2), pent(0), 0.08, 0.55, 0.04); }
    if bank == 203 { return tone(riffle::Wave.Triangle, pent(5), pent(7), 0.04, 0.4, 0.02); }
    // Kills: 204 for short words, 205 medium, 206 long.
    if bank == 204 { return melody(riffle::Wave.Square, [5, 8], 0.04, 0.3, 0.25); }
    if bank == 205 { return melody(riffle::Wave.Square, [5, 7, 8], 0.04, 0.3, 0.25); }
    if bank == 206 { return melody(riffle::Wave.Square, [5, 7, 8, 10], 0.04, 0.3, 0.25); }
    if bank == 207 {
        var out = canvas(0.5);
        layer(out, noise(5000.0, 0.14, 0.35, 4000.0, 600.0, 0.08, 4));
        layer(out, melody(riffle::Wave.Square, [5, 8, 10, 12], 0.05, 0.3, 0.25));
        layer(out, tone(riffle::Wave.Triangle, pent(0), 0.0, 0.25, 0.4, 0.15), 0.05);
        return out;
    }
    if bank == 208 {
        var out = canvas(0.2);
        layer(out, noise(7000.0, 0.08, 0.3, 6000.0, 1500.0, 0.05, 6));
        layer(out, tone(riffle::Wave.Sine, pent(8), pent(5), 0.1, 0.4, 0.06));
        return out;
    }
    if bank == 209 {
        var out = canvas(0.45);
        layer(out, tone(riffle::Wave.Sine, 130.0, 50.0, 0.3, 0.7, 0.12));
        layer(out, noise(3000.0, 0.2, 0.45, 2500.0, 300.0, 0.1, 8));
        return out;
    }
    if bank == 210 {
        var out = canvas(0.45);
        layer(out, melody(riffle::Wave.Triangle, [3, 5, 8], 0.08, 0.45));
        layer(out, tone(riffle::Wave.Sine, pent(0), 0.0, 0.3, 0.3, 0.15), 0.0);
        return out;
    }
    if bank == 211 {
        var out = canvas(0.9);
        layer(out, tone(riffle::Wave.Triangle, pent(0), pent(-3), 0.7, 0.5, 0.2, 0.5, 700.0));
        layer(out, noise(1500.0, 0.5, 0.25, 500.0, 200.0, 0.2, 9));
        layer(out, melody(riffle::Wave.Square, [2, 2, 0], 0.15, 0.2, 0.5, 0.05), 0.1);
        return out;
    }
    if bank == 212 {
        var out = melody(riffle::Wave.Triangle, [5, 7, 8, 10], 0.08, 0.45);
        layer(out, melody(riffle::Wave.Sine, [10, 12, 13, 15], 0.08, 0.28), 0.0);
        return out;
    }
    if bank == 213 {
        // Stasis: a cool downward-then-hold sweep.
        var out = canvas(0.6);
        layer(out, tone(riffle::Wave.Sine, pent(10), pent(3), 0.4, 0.4, 0.15));
        layer(out, tone(riffle::Wave.Triangle, pent(5), pent(0), 0.4, 0.3, 0.15));
        return out;
    }
    if bank == 214 {
        // Nova: rumble into a bright burst.
        var out = canvas(0.7);
        layer(out, noise(3500.0, 0.4, 0.4, 600.0, 7000.0, 0.2, 11));
        layer(out, melody(riffle::Wave.Square, [5, 8, 10, 12, 13], 0.05, 0.3, 0.25), 0.25);
        return out;
    }
    if bank == 215 {
        // Mend: gentle rising sines.
        var out = melody(riffle::Wave.Sine, [3, 5, 7, 10], 0.1, 0.4);
        layer(out, melody(riffle::Wave.Triangle, [0, 3, 5, 7], 0.1, 0.25));
        return out;
    }
    if bank == 216 { return melody(riffle::Wave.Square, [7, 10], 0.05, 0.3, 0.25); }
    if bank == 217 {
        var out = canvas(1.0);
        layer(out, melody(riffle::Wave.Triangle, [8, 5, 3, 0], 0.15, 0.5));
        layer(out, tone(riffle::Wave.Sine, 110.0, 45.0, 0.7, 0.5, 0.25), 0.1);
        return out;
    }
    return riffle::Clip {};
}

fn glyphstorm_auditions(out: Audition[>..]&) {
    out.push(Audition { "hit", glyphstorm::CUE_HIT, 1 });
    out.push(Audition { "miss", glyphstorm::CUE_MISS, 0 });
    out.push(Audition { "lock", glyphstorm::CUE_LOCK, 0 });
    out.push(Audition { "kill-short", glyphstorm::CUE_KILL, 3 });
    out.push(Audition { "kill-medium", glyphstorm::CUE_KILL, 5 });
    out.push(Audition { "kill-long", glyphstorm::CUE_KILL, 8 });
    out.push(Audition { "kill-big", glyphstorm::CUE_KILL_BIG, 6 });
    out.push(Audition { "shield", glyphstorm::CUE_SHIELD, 0 });
    out.push(Audition { "damage", glyphstorm::CUE_DAMAGE, 1 });
    out.push(Audition { "wave", glyphstorm::CUE_WAVE, 2 });
    out.push(Audition { "boss", glyphstorm::CUE_BOSS, 0 });
    out.push(Audition { "clear", glyphstorm::CUE_CLEAR, 0 });
    out.push(Audition { "power-stasis", glyphstorm::CUE_POWER, 0 });
    out.push(Audition { "power-nova", glyphstorm::CUE_POWER, 1 });
    out.push(Audition { "power-mend", glyphstorm::CUE_POWER, 2 });
    out.push(Audition { "tier", glyphstorm::CUE_TIER, 2 });
    out.push(Audition { "over", glyphstorm::CUE_OVER, 0 });
}
