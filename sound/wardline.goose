namespace termcade_sound;

import examples.wardline.game;
import riffle;
import .kit;

// Wardline: a calm, sparse palette. Building and upgrading are soft rising pulses (pitch by tower kind), shots are
// very short and quiet with long cooldowns so a full defence hums rather than rattles, kills are one aggregated
// tick, a leak falls, and waves announce themselves with a rising pair (boss waves with a low drone). Banks 501 to 530.

// Pentatonic degree per tower kind: Wall, Bolt, Mortar, Frost, Arc, Lance.
fn wardline_degree(kind: i32) -> i32 {
    let degrees: i32[6] = [0, 5, 2, 7, 8, 10];
    return degrees[clamp(kind, 0, 5)];
}

fn wardline_patch(cue: i32, arg: i32) -> Patch {
    let kind = clamp(arg, 0, 5);
    return match cue {
        wardline::CUE_BUILD => patch(501 + kind, 0.6, 1.0, 0.0, 50),
        wardline::CUE_UPGRADE => patch(507 + kind, 0.65, 1.0, 0.0, 60),
        wardline::CUE_SELL => patch(513, 0.55, 1.0, 0.0, 60),
        wardline::CUE_DENIED => patch(514, 0.5, 1.0, 0.0, 150),
        wardline::CUE_PICK => patch(515, 0.4, 1.0 + 0.04 * clamp(arg, 0, 6), 0.0, 40),
        wardline::CUE_SHOT => patch(516 + kind, 0.3, 1.0, 0.05, 120 + kind * 15),
        wardline::CUE_KILL => patch(522, 0.45 + 0.05 * min(arg, 4), 1.0 + 0.02 * min(arg, 5), 0.04, 70),
        wardline::CUE_LEAK => patch(523, 0.8, 1.0 - 0.04 * min(arg, 5), 0.0, 250, 2),
        wardline::CUE_WAVE => patch(524, 0.6, 1.0 + 0.01 * min(arg, 30), 0.0, 400, 2),
        wardline::CUE_WAVE_CLEAR => patch(525, 0.65, 1.0, 0.0, 400, 2),
        wardline::CUE_BOSS => patch(526, 0.85, 1.0, 0.0, 800, 2),
        wardline::CUE_BOSS_DOWN => patch(527, 0.9, 1.0, 0.0, 800, 2),
        wardline::CUE_LOST => patch(528, 0.85, 1.0, 0.0, 800, 2),
        wardline::CUE_WON => patch(529, 0.9, 1.0, 0.0, 800, 2),
        _ => Patch {},
    };
}

fn wardline_render(bank: i32) -> riffle::Clip {
    if bank >= 501 && bank <= 506 {
        // Build: a two-note rising pulse; the walls (kind 0) are a plain low tick.
        let d = wardline_degree(bank - 501);
        if bank == 501 { return tone(riffle::Wave.Triangle, pent(1), pent(0), 0.07, 0.5, 0.03); }
        return melody(riffle::Wave.Square, [d, d + 2], 0.045, 0.3, 0.25);
    }
    if bank >= 507 && bank <= 512 {
        // Upgrade: a three-note rise on the tower's note, brighter than a build.
        let d = wardline_degree(bank - 507) + 1;
        var out = melody(riffle::Wave.Square, [d, d + 2, d + 4], 0.045, 0.28, 0.25);
        layer(out, tone(riffle::Wave.Sine, pent(d), 0.0, 0.14, 0.25, 0.06), 0.0);
        return out;
    }
    if bank == 513 { return melody(riffle::Wave.Triangle, [7, 3], 0.045, 0.45); }
    if bank == 514 { return tone(riffle::Wave.Triangle, 180.0, 130.0, 0.09, 0.4, 0.04); }
    if bank == 515 { return tone(riffle::Wave.Sine, pent(5), 0.0, 0.03, 0.5, 0.015); }
    if bank == 516 { return tone(riffle::Wave.Square, pent(5), pent(4), 0.035, 0.22, 0.015, 0.25); }
    if bank == 517 { return tone(riffle::Wave.Square, pent(5), pent(4), 0.03, 0.22, 0.015, 0.25); }
    if bank == 518 {
        // Mortar: a soft thump.
        var out = canvas(0.12);
        layer(out, tone(riffle::Wave.Sine, 150.0, 70.0, 0.09, 0.55, 0.04));
        layer(out, noise(3000.0, 0.05, 0.2, 1500.0, 400.0));
        return out;
    }
    if bank == 519 { return tone(riffle::Wave.Sine, pent(10), pent(7), 0.1, 0.3, 0.05); }
    if bank == 520 { return tone(riffle::Wave.Triangle, pent(8), pent(11), 0.05, 0.3, 0.025); }
    if bank == 521 { return tone(riffle::Wave.Triangle, pent(12), pent(6), 0.08, 0.3, 0.04); }
    if bank == 522 { return tone(riffle::Wave.Triangle, pent(7), pent(9), 0.04, 0.4, 0.02); }
    if bank == 523 {
        var out = canvas(0.35);
        layer(out, melody(riffle::Wave.Triangle, [3, 1, 0], 0.09, 0.5));
        layer(out, tone(riffle::Wave.Sine, 100.0, 60.0, 0.25, 0.4, 0.12), 0.0);
        return out;
    }
    if bank == 524 { return melody(riffle::Wave.Triangle, [3, 5], 0.09, 0.45); }
    if bank == 525 { return melody(riffle::Wave.Sine, [5, 8, 10], 0.07, 0.4); }
    if bank == 526 {
        var out = canvas(0.8);
        layer(out, tone(riffle::Wave.Triangle, pent(0), pent(-2), 0.6, 0.5, 0.2));
        layer(out, tone(riffle::Wave.Square, pent(0), 0.0, 0.5, 0.15, 0.2, 0.25, 800.0), 0.05);
        layer(out, melody(riffle::Wave.Triangle, [3, 5], 0.12, 0.35), 0.2);
        return out;
    }
    if bank == 527 {
        var out = melody(riffle::Wave.Square, [5, 7, 8, 10, 12], 0.07, 0.28, 0.25);
        layer(out, noise(5000.0, 0.3, 0.2, 2500.0, 600.0, 0.2, 4));
        layer(out, tone(riffle::Wave.Triangle, pent(12), 0.0, 0.3, 0.3, 0.25), 0.35);
        return out;
    }
    if bank == 528 {
        var out = melody(riffle::Wave.Triangle, [5, 3, 2, 0], 0.14, 0.5);
        layer(out, tone(riffle::Wave.Sine, 110.0, 55.0, 0.55, 0.45, 0.2), 0.1);
        return out;
    }
    if bank == 529 {
        var out = melody(riffle::Wave.Square, [5, 7, 8, 10, 12, 13], 0.08, 0.28, 0.25);
        layer(out, melody(riffle::Wave.Triangle, [0, 2, 3, 5, 7, 8], 0.08, 0.4));
        layer(out, tone(riffle::Wave.Sine, pent(15), 0.0, 0.4, 0.25, 0.3), 0.5);
        return out;
    }
    return riffle::Clip {};
}

fn wardline_auditions(out: Audition[>..]&) {
    out.push(Audition { "build-wall", wardline::CUE_BUILD, 0 });
    out.push(Audition { "build-bolt", wardline::CUE_BUILD, 1 });
    out.push(Audition { "build-lance", wardline::CUE_BUILD, 5 });
    out.push(Audition { "upgrade-bolt", wardline::CUE_UPGRADE, 1 });
    out.push(Audition { "upgrade-arc", wardline::CUE_UPGRADE, 4 });
    out.push(Audition { "sell", wardline::CUE_SELL, 0 });
    out.push(Audition { "denied", wardline::CUE_DENIED, 0 });
    out.push(Audition { "pick", wardline::CUE_PICK, 3 });
    out.push(Audition { "shot-bolt", wardline::CUE_SHOT, 1 });
    out.push(Audition { "shot-mortar", wardline::CUE_SHOT, 2 });
    out.push(Audition { "shot-frost", wardline::CUE_SHOT, 3 });
    out.push(Audition { "shot-arc", wardline::CUE_SHOT, 4 });
    out.push(Audition { "shot-lance", wardline::CUE_SHOT, 5 });
    out.push(Audition { "kill", wardline::CUE_KILL, 1 });
    out.push(Audition { "kill-many", wardline::CUE_KILL, 5 });
    out.push(Audition { "leak", wardline::CUE_LEAK, 1 });
    out.push(Audition { "wave", wardline::CUE_WAVE, 3 });
    out.push(Audition { "wave-clear", wardline::CUE_WAVE_CLEAR, 3 });
    out.push(Audition { "boss", wardline::CUE_BOSS, 5 });
    out.push(Audition { "boss-down", wardline::CUE_BOSS_DOWN, 0 });
    out.push(Audition { "lost", wardline::CUE_LOST, 0 });
    out.push(Audition { "won", wardline::CUE_WON, 0 });
}
