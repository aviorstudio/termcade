namespace termcade_sound;

import examples.downstack.game;
import gabble;
import .kit;

// Downstack: soft ticks for movement, a duller thunk for locking and a rising run of notes for clears, longer
// the more lines. Banks 101 to 115.

fn downstack_patch(cue: i32, arg: i32) -> Patch {
    return match cue {
        downstack::CUE_MOVE => patch(101, 0.35, 1.0, 0.03, 45),
        downstack::CUE_ROTATE => patch(102, 0.5, 1.0, 0.02, 40),
        downstack::CUE_HOLD => patch(103, 0.55, 1.0, 0.0, 80),
        downstack::CUE_LOCK => patch(104, 0.55, 1.0, 0.04, 40),
        downstack::CUE_DROP => patch(105, 0.8, 1.0 - min(arg, 20) * 0.012, 0.02, 60),
        downstack::CUE_CLEAR => patch(105 + clamp(arg, 1, 3), 0.8, 1.0, 0.0, 80, 2),
        downstack::CUE_TETRIS => patch(109, 0.9, 1.0, 0.0, 200, 2),
        downstack::CUE_COMBO => patch(110, 0.55, 1.0 + 0.06 * min(arg, 8), 0.0, 120),
        downstack::CUE_LEVEL => patch(111, 0.75, 1.0, 0.0, 300, 2),
        downstack::CUE_OVER => patch(112, 0.85, 1.0, 0.0, 500, 2),
        downstack::CUE_WIN => patch(113, 0.9, 1.0, 0.0, 500, 2),
        downstack::CUE_GO => patch(114, 0.6, 1.0, 0.0, 300),
        downstack::CUE_PERFECT => patch(115, 0.75, 1.0, 0.0, 400, 2),
        _ => Patch {},
    };
}

fn downstack_render(bank: i32) -> gabble::Clip {
    if bank == 101 { return tone(gabble::Wave.Triangle, pent(5), 0.0, 0.02, 0.5, 0.012); }
    if bank == 102 { return tone(gabble::Wave.Square, pent(5), pent(7), 0.045, 0.28, 0.02, 0.25); }
    if bank == 103 { return melody(gabble::Wave.Triangle, [3, 5], 0.035, 0.5); }
    if bank == 104 {
        var out = canvas(0.09);
        layer(out, tone(gabble::Wave.Triangle, 160.0, 90.0, 0.06, 0.55, 0.03));
        layer(out, noise(6000.0, 0.03, 0.2, 2500.0));
        return out;
    }
    if bank == 105 {
        var out = canvas(0.16);
        layer(out, noise(5000.0, 0.1, 0.4, 3200.0, 500.0, 0.05, 2));
        layer(out, tone(gabble::Wave.Sine, 120.0, 55.0, 0.11, 0.6, 0.05));
        return out;
    }
    if bank == 106 { return melody(gabble::Wave.Square, [5, 7], 0.055, 0.32, 0.25); }
    if bank == 107 { return melody(gabble::Wave.Square, [5, 7, 8], 0.055, 0.32, 0.25); }
    if bank == 108 { return melody(gabble::Wave.Square, [5, 7, 8, 10], 0.055, 0.32, 0.25); }
    if bank == 109 {
        // Four lines at once: a full rising run over a rumble, ending on a held shimmer.
        var out = canvas(0.8);
        layer(out, noise(4000.0, 0.25, 0.25, 800.0, 6000.0, 0.15, 5));
        layer(out, melody(gabble::Wave.Square, [5, 7, 8, 10, 12], 0.06, 0.3, 0.25), 0.0);
        layer(out, melody(gabble::Wave.Triangle, [0, 2, 3, 5, 7], 0.06, 0.4), 0.0);
        layer(out, tone(gabble::Wave.Triangle, pent(12), 0.0, 0.35, 0.3, 0.3), 0.3);
        layer(out, tone(gabble::Wave.Sine, pent(10), 0.0, 0.35, 0.25, 0.3), 0.3);
        return out;
    }
    if bank == 110 { return tone(gabble::Wave.Square, pent(8), 0.0, 0.04, 0.28, 0.02, 0.25); }
    if bank == 111 {
        var out = melody(gabble::Wave.Triangle, [5, 8, 10], 0.07, 0.45);
        layer(out, melody(gabble::Wave.Sine, [7, 10, 12], 0.07, 0.3), 0.0);
        return out;
    }
    if bank == 112 {
        var out = canvas(0.8);
        layer(out, melody(gabble::Wave.Triangle, [8, 5, 3, 0], 0.13, 0.5));
        layer(out, tone(gabble::Wave.Sine, 110.0, 55.0, 0.5, 0.5, 0.2), 0.1);
        return out;
    }
    if bank == 113 {
        var out = melody(gabble::Wave.Square, [5, 7, 8, 10, 12], 0.08, 0.3, 0.25);
        layer(out, melody(gabble::Wave.Triangle, [0, 2, 3, 5, 7], 0.08, 0.4));
        layer(out, tone(gabble::Wave.Triangle, pent(12), 0.0, 0.4, 0.3, 0.3), 0.4);
        return out;
    }
    if bank == 114 {
        var out = canvas(0.2);
        layer(out, tone(gabble::Wave.Square, pent(10), 0.0, 0.12, 0.3, 0.06, 0.25));
        layer(out, tone(gabble::Wave.Sine, pent(5), 0.0, 0.12, 0.3, 0.06));
        return out;
    }
    if bank == 115 {
        var out = melody(gabble::Wave.Sine, [10, 12, 13, 15], 0.07, 0.35);
        layer(out, melody(gabble::Wave.Triangle, [5, 7, 8, 10], 0.07, 0.3));
        return out;
    }
    return gabble::Clip {};
}

fn downstack_auditions(out: Audition[>..]&) {
    out.push(Audition { "move", downstack::CUE_MOVE, 0 });
    out.push(Audition { "rotate", downstack::CUE_ROTATE, 0 });
    out.push(Audition { "hold", downstack::CUE_HOLD, 0 });
    out.push(Audition { "lock", downstack::CUE_LOCK, 0 });
    out.push(Audition { "drop", downstack::CUE_DROP, 10 });
    out.push(Audition { "clear1", downstack::CUE_CLEAR, 1 });
    out.push(Audition { "clear2", downstack::CUE_CLEAR, 2 });
    out.push(Audition { "clear3", downstack::CUE_CLEAR, 3 });
    out.push(Audition { "tetris", downstack::CUE_TETRIS, 0 });
    out.push(Audition { "combo", downstack::CUE_COMBO, 3 });
    out.push(Audition { "level", downstack::CUE_LEVEL, 0 });
    out.push(Audition { "over", downstack::CUE_OVER, 0 });
    out.push(Audition { "win", downstack::CUE_WIN, 0 });
    out.push(Audition { "go", downstack::CUE_GO, 0 });
    out.push(Audition { "perfect", downstack::CUE_PERFECT, 0 });
}
