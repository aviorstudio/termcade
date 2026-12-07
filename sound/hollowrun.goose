namespace termcade_sound;

import examples.hollowrun.game;
import riffle;
import .kit;

// Hollowrun: a soft pulse for each hop (rate limited, since holding climbs repeatedly), airy noise for the dash,
// rock scrapes and hull hits in falling pitch, and small rising notes for pickups and grazes. Banks 301 to 317.

fn hollowrun_patch(cue: i32, arg: i32) -> Patch {
    return match cue {
        hollowrun::CUE_HOP => patch(301, 0.6, 1.0, 0.05, 90),
        hollowrun::CUE_DASH => patch(302, 0.7, 1.0, 0.02, 150),
        hollowrun::CUE_HIT => patch(if arg == 1 { 303 } else { 304 }, 0.85, 1.0, 0.03, 120, 2),
        hollowrun::CUE_SHIELD => patch(305, 0.7, 1.0, 0.0, 150, 2),
        hollowrun::CUE_PICKUP => patch(305 + clamp(arg, 1, 6), 0.7, 1.0, 0.02, 40, 2),
        hollowrun::CUE_GRAZE => patch(311 + clamp(arg, 1, 2), 0.45, 1.0, 0.04, 70),
        hollowrun::CUE_MULT => patch(314, 0.6, 1.0 + 0.04 * min(arg, 8), 0.0, 150),
        hollowrun::CUE_CRASH => patch(315, 0.95, 1.0, 0.0, 600, 2),
        hollowrun::CUE_CLEAN => patch(316, 0.65, 1.0, 0.0, 300, 2),
        hollowrun::CUE_PHASE => patch(317, 0.55, 1.0, 0.03, 100),
        _ => Patch {},
    };
}

fn hollowrun_render(bank: i32) -> riffle::Clip {
    if bank == 301 { return tone(riffle::Wave.Square, pent(5), pent(6), 0.035, 0.22, 0.02, 0.25); }
    if bank == 302 {
        var out = canvas(0.2);
        layer(out, noise(9000.0, 0.14, 0.3, 800.0, 6000.0, 0.06, 4));
        layer(out, tone(riffle::Wave.Triangle, pent(3), pent(8), 0.12, 0.3, 0.05));
        return out;
    }
    if bank == 303 {
        var out = canvas(0.14);
        layer(out, noise(1800.0, 0.09, 0.4, 1800.0, 600.0, 0.04, 6));
        layer(out, tone(riffle::Wave.Triangle, 210.0, 130.0, 0.08, 0.4, 0.04));
        return out;
    }
    if bank == 304 {
        var out = canvas(0.3);
        layer(out, noise(2500.0, 0.2, 0.45, 3000.0, 400.0, 0.08, 7));
        layer(out, tone(riffle::Wave.Square, 330.0, 90.0, 0.2, 0.3, 0.08, 0.5, 1500.0));
        layer(out, tone(riffle::Wave.Sine, 120.0, 50.0, 0.18, 0.5, 0.08));
        return out;
    }
    if bank == 305 {
        var out = melody(riffle::Wave.Sine, [10, 8], 0.07, 0.4);
        layer(out, noise(8000.0, 0.05, 0.12, 5000.0, 1500.0, 0.03, 8));
        return out;
    }
    if bank == 306 { return melody(riffle::Wave.Sine, [10, 12], 0.05, 0.4); }
    if bank == 307 { return melody(riffle::Wave.Triangle, [5, 7], 0.05, 0.45); }
    if bank == 308 { return tone(riffle::Wave.Triangle, pent(5), pent(10), 0.2, 0.4, 0.08); }
    if bank == 309 { return tone(riffle::Wave.Sine, 300.0, 600.0, 0.22, 0.4, 0.08); }
    if bank == 310 { return tone(riffle::Wave.Sine, 520.0, 260.0, 0.22, 0.4, 0.08); }
    if bank == 311 {
        var out = melody(riffle::Wave.Sine, [5, 8, 10, 12], 0.06, 0.35);
        layer(out, melody(riffle::Wave.Triangle, [0, 3, 5, 7], 0.06, 0.3));
        return out;
    }
    if bank == 312 { return tone(riffle::Wave.Triangle, pent(9), 0.0, 0.025, 0.3, 0.015); }
    if bank == 313 { return tone(riffle::Wave.Triangle, pent(10), pent(12), 0.05, 0.4, 0.025); }
    if bank == 314 { return melody(riffle::Wave.Square, [7, 10], 0.05, 0.25, 0.25); }
    if bank == 315 {
        var out = canvas(0.7);
        layer(out, noise(3500.0, 0.45, 0.4, 3000.0, 300.0, 0.2, 9));
        layer(out, tone(riffle::Wave.Sine, 150.0, 40.0, 0.5, 0.55, 0.2));
        layer(out, melody(riffle::Wave.Triangle, [5, 3, 0], 0.12, 0.4), 0.04);
        return out;
    }
    if bank == 316 { return melody(riffle::Wave.Sine, [8, 10, 12], 0.06, 0.4); }
    if bank == 317 {
        var out = canvas(0.12);
        layer(out, noise(7000.0, 0.06, 0.25, 6000.0, 2000.0, 0.03, 10));
        layer(out, tone(riffle::Wave.Sine, 800.0, 300.0, 0.08, 0.3, 0.03));
        return out;
    }
    return riffle::Clip {};
}

fn hollowrun_auditions(out: Audition[>..]&) {
    out.push(Audition { "hop", hollowrun::CUE_HOP, 0 });
    out.push(Audition { "dash", hollowrun::CUE_DASH, 0 });
    out.push(Audition { "scrape", hollowrun::CUE_HIT, 1 });
    out.push(Audition { "hit", hollowrun::CUE_HIT, 2 });
    out.push(Audition { "shield-block", hollowrun::CUE_SHIELD, 2 });
    out.push(Audition { "pickup-gem", hollowrun::CUE_PICKUP, 1 });
    out.push(Audition { "pickup-cell", hollowrun::CUE_PICKUP, 2 });
    out.push(Audition { "pickup-shield", hollowrun::CUE_PICKUP, 3 });
    out.push(Audition { "pickup-magnet", hollowrun::CUE_PICKUP, 4 });
    out.push(Audition { "pickup-slow", hollowrun::CUE_PICKUP, 5 });
    out.push(Audition { "pickup-repair", hollowrun::CUE_PICKUP, 6 });
    out.push(Audition { "graze", hollowrun::CUE_GRAZE, 1 });
    out.push(Audition { "graze-close", hollowrun::CUE_GRAZE, 2 });
    out.push(Audition { "multiplier", hollowrun::CUE_MULT, 4 });
    out.push(Audition { "crash", hollowrun::CUE_CRASH, 0 });
    out.push(Audition { "clean-zone", hollowrun::CUE_CLEAN, 0 });
    out.push(Audition { "phase", hollowrun::CUE_PHASE, 0 });
}
