namespace termcade_sound;

import examples.gravwell.game;
import gabble;
import .kit;

// Gravwell: two pilots on one keyboard, so every cue carries its player in `arg` and pans P1 left, P2 right.
// Engines are a soft low pulse, shots a pulse blip, blasts filtered noise. Banks 601 to 612.

fn gravwell_pan(player: i32) -> f64 { return if player == 0 { -0.55 } else if player == 1 { 0.55 } else { 0.0 }; }

fn gravwell_patch(cue: i32, arg: i32) -> Patch {
    let player = arg % 10;
    let pan = gravwell_pan(player);
    return match cue {
        gravwell::CUE_THRUST => patch(601, 0.35, 1.0, 0.04, 90, 1, pan),
        gravwell::CUE_SHOT => patch(602, 0.5, 1.0, 0.04, 60, 1, pan),
        gravwell::CUE_MINE => patch(603, 0.6, 1.0, 0.0, 120, 1, pan),
        gravwell::CUE_JUMP => patch(604, 0.65, 1.0, 0.0, 200, 1, pan),
        gravwell::CUE_DESTROY => patch(605, 0.9, 1.0 + (if player == 1 { 0.1 } else { 0.0 }), 0.03, 150, 2, pan),
        gravwell::CUE_SHIELD => patch(606, 0.6, 1.0, 0.0, 150, 1, pan),
        gravwell::CUE_MINE_BLAST => patch(607, 0.85, 1.0, 0.04, 100, 2, pan),
        gravwell::CUE_SHOT_LOST => patch(608, 0.3, 1.0, 0.06, 120, 1, pan),
        gravwell::CUE_ROUND_WIN => patch(609, 0.8, 1.0, 0.0, 600, 2, pan),
        gravwell::CUE_MATCH_WIN => patch(610, 0.9, 1.0, 0.0, 1000, 2, 0.0),
        gravwell::CUE_ROUND_START => patch(611, 0.55, 1.0, 0.0, 300, 1, 0.0),
        gravwell::CUE_PICKUP => patch(612, 0.5, 1.0, 0.02, 120, 1, pan),
        _ => Patch {},
    };
}

fn gravwell_render(bank: i32) -> gabble::Clip {
    if bank == 601 {
        // Engine pulse: low triangle with a little rough air.
        var out = canvas(0.14);
        layer(out, tone(gabble::Wave.Triangle, 110.0, 90.0, 0.1, 0.5, 0.05, 0.5, 700.0, 0.01));
        layer(out, noise(3000.0, 0.1, 0.12, 900.0, 300.0, 0.04, 4));
        return out;
    }
    if bank == 602 { return tone(gabble::Wave.Square, pent(9), pent(4), 0.07, 0.3, 0.03, 0.25); }
    if bank == 603 {
        // Mine dropped: two dull steps down.
        return melody(gabble::Wave.Triangle, [3, 0], 0.06, 0.5);
    }
    if bank == 604 {
        // Hyperspace: a gliding sweep up with a shimmer.
        var out = canvas(0.4);
        layer(out, tone(gabble::Wave.Sine, 300.0, 1400.0, 0.3, 0.35, 0.08));
        layer(out, tone(gabble::Wave.Triangle, 150.0, 700.0, 0.3, 0.25, 0.08));
        return out;
    }
    if bank == 605 {
        // Ship destroyed: noise burst falling away over a sinking tone.
        var out = canvas(0.6);
        layer(out, noise(5000.0, 0.4, 0.5, 4500.0, 300.0, 0.15, 7));
        layer(out, tone(gabble::Wave.Triangle, 260.0, 55.0, 0.4, 0.5, 0.15));
        return out;
    }
    if bank == 606 {
        // Shield pop: a bright blip that drops.
        return tone(gabble::Wave.Sine, pent(12), pent(5), 0.12, 0.45, 0.06);
    }
    if bank == 607 {
        var out = canvas(0.5);
        layer(out, noise(4000.0, 0.3, 0.45, 3500.0, 400.0, 0.15, 9));
        layer(out, tone(gabble::Wave.Sine, 130.0, 50.0, 0.3, 0.55, 0.12));
        return out;
    }
    if bank == 608 { return tone(gabble::Wave.Sine, pent(7), pent(1), 0.12, 0.3, 0.06); }
    if bank == 609 { return melody(gabble::Wave.Square, [5, 7, 10], 0.09, 0.3, 0.25); }
    if bank == 610 {
        var out = melody(gabble::Wave.Square, [5, 7, 8, 10, 12], 0.09, 0.3, 0.25);
        layer(out, melody(gabble::Wave.Triangle, [0, 2, 3, 5, 7], 0.09, 0.4));
        layer(out, tone(gabble::Wave.Triangle, pent(12), 0.0, 0.4, 0.3, 0.3), 0.45);
        return out;
    }
    if bank == 611 {
        // Round start: two low ticks then a higher "go".
        var out = canvas(0.45);
        layer(out, tone(gabble::Wave.Triangle, pent(2), 0.0, 0.07, 0.4, 0.03), 0.0);
        layer(out, tone(gabble::Wave.Triangle, pent(2), 0.0, 0.07, 0.4, 0.03), 0.15);
        layer(out, tone(gabble::Wave.Square, pent(7), 0.0, 0.15, 0.3, 0.06, 0.25), 0.3);
        return out;
    }
    if bank == 612 { return melody(gabble::Wave.Sine, [7, 10], 0.05, 0.45); }
    return gabble::Clip {};
}

fn gravwell_auditions(out: Audition[>..]&) {
    out.push(Audition { "thrust", gravwell::CUE_THRUST, 0 });
    out.push(Audition { "shot-p1", gravwell::CUE_SHOT, 0 });
    out.push(Audition { "shot-p2", gravwell::CUE_SHOT, 1 });
    out.push(Audition { "mine", gravwell::CUE_MINE, 0 });
    out.push(Audition { "jump", gravwell::CUE_JUMP, 0 });
    out.push(Audition { "destroy", gravwell::CUE_DESTROY, 1 + 10 });
    out.push(Audition { "shield", gravwell::CUE_SHIELD, 0 });
    out.push(Audition { "mine-blast", gravwell::CUE_MINE_BLAST, 0 });
    out.push(Audition { "shot-lost", gravwell::CUE_SHOT_LOST, 0 });
    out.push(Audition { "round-win", gravwell::CUE_ROUND_WIN, 0 });
    out.push(Audition { "match-win", gravwell::CUE_MATCH_WIN, 0 });
    out.push(Audition { "round-start", gravwell::CUE_ROUND_START, 0 });
    out.push(Audition { "pickup", gravwell::CUE_PICKUP, 0 });
}
