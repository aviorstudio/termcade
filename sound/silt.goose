namespace termcade_sound;

import examples.silt.game;
import examples.silt.sim;
import riffle;
import .kit;

// Silt: quiet granular textures while pouring (one per material family, rate limited by the game and by
// cooldowns), a faint tick for choices, soft hisses for aggregated reactions, and a rising chime for stars.
// Banks 701 to 722.

fn silt_pour_bank(material: i32) -> i32 {
    return match material {
        silt::SAND => 701,
        silt::WATER => 702,
        silt::OIL => 703,
        silt::FIRE => 704,
        silt::LAVA => 705,
        silt::ACID => 706,
        silt::AIR => 708,
        silt::DRAIN => 708,
        _ => 707,
    };
}

fn silt_patch(cue: i32, arg: i32) -> Patch {
    return match cue {
        silt::CUE_POUR => patch(silt_pour_bank(arg), 0.3, 1.0, 0.05, 90),
        silt::CUE_SELECT => patch(710, 0.45, 1.0, 0.02, 40),
        silt::CUE_STEAM => patch(711, 0.2 + min(arg, 10) * 0.012, 1.0, 0.05, 400),
        silt::CUE_QUENCH => patch(712, 0.3, 1.0, 0.05, 500),
        silt::CUE_DISSOLVE => patch(713, 0.2 + min(arg, 10) * 0.012, 1.0, 0.05, 400),
        silt::CUE_IGNITE => patch(714, 0.2 + min(arg, 10) * 0.012, 1.0, 0.05, 400),
        silt::CUE_CLEAR => patch(714 + clamp(arg, 1, 3), 0.8, 1.0, 0.0, 400, 2),
        silt::CUE_FAIL => patch(718, 0.7, 1.0, 0.0, 400, 2),
        silt::CUE_NAV => patch(719, 0.45, 1.0, 0.02, 30),
        silt::CUE_CONFIRM => patch(720, 0.6, 1.0, 0.0, 80),
        silt::CUE_LOCKED => patch(721, 0.5, 1.0, 0.0, 200),
        silt::CUE_EMPTY => patch(722, 0.5, 1.0, 0.0, 300),
        _ => Patch {},
    };
}

fn silt_render(bank: i32) -> riffle::Clip {
    // Pours: short filtered noise; a lower `rate` is grittier.
    if bank == 701 { return noise(9000.0, 0.09, 0.5, 5500.0, 3000.0, 0.04, 11); }
    if bank == 702 {
        var out = noise(14000.0, 0.1, 0.35, 8000.0, 4000.0, 0.04, 12);
        layer(out, tone(riffle::Wave.Sine, 520.0, 780.0, 0.05, 0.25, 0.03), 0.02);
        return out;
    }
    if bank == 703 { return noise(5000.0, 0.11, 0.5, 1200.0, 600.0, 0.05, 13); }
    if bank == 704 {
        var out = noise(2500.0, 0.1, 0.5, 4500.0, 2500.0, 0.04, 14);
        layer(out, noise(1200.0, 0.05, 0.4, 3000.0, 0.0, 0.02, 15), 0.04);
        return out;
    }
    if bank == 705 { return noise(900.0, 0.14, 0.6, 450.0, 250.0, 0.06, 16); }
    if bank == 706 {
        var out = noise(16000.0, 0.1, 0.3, 9000.0, 6000.0, 0.04, 17);
        layer(out, tone(riffle::Wave.Triangle, 1400.0, 900.0, 0.07, 0.15, 0.03));
        return out;
    }
    if bank == 707 { return noise(3500.0, 0.07, 0.5, 2200.0, 1200.0, 0.03, 18); }
    if bank == 708 { return tone(riffle::Wave.Sine, 300.0, 200.0, 0.06, 0.35, 0.03); }
    if bank == 710 { return tone(riffle::Wave.Triangle, pent(7), 0.0, 0.03, 0.45, 0.015); }
    // Reactions.
    if bank == 711 { return noise(18000.0, 0.28, 0.35, 9000.0, 2500.0, 0.15, 21); }
    if bank == 712 {
        var out = noise(12000.0, 0.22, 0.4, 7000.0, 1500.0, 0.12, 22);
        layer(out, tone(riffle::Wave.Triangle, 200.0, 90.0, 0.12, 0.45, 0.06));
        return out;
    }
    if bank == 713 {
        var out = noise(16000.0, 0.2, 0.3, 9000.0, 5000.0, 0.1, 23);
        layer(out, tone(riffle::Wave.Triangle, 1100.0, 700.0, 0.12, 0.15, 0.05));
        return out;
    }
    if bank == 714 {
        var out = noise(2500.0, 0.14, 0.45, 5000.0, 1500.0, 0.06, 24);
        layer(out, tone(riffle::Wave.Triangle, 180.0, 300.0, 0.1, 0.3, 0.04));
        return out;
    }
    // Stars: one, two or three rising notes over a soft base.
    if bank == 715 { return melody(riffle::Wave.Triangle, [5, 7], 0.09, 0.45); }
    if bank == 716 {
        var out = melody(riffle::Wave.Triangle, [5, 7, 8], 0.09, 0.45);
        layer(out, melody(riffle::Wave.Sine, [0, 2, 3], 0.09, 0.3));
        return out;
    }
    if bank == 717 {
        var out = melody(riffle::Wave.Triangle, [5, 7, 8, 10], 0.09, 0.45);
        layer(out, melody(riffle::Wave.Sine, [0, 2, 3, 5], 0.09, 0.3));
        layer(out, tone(riffle::Wave.Sine, pent(12), 0.0, 0.35, 0.25, 0.3), 0.36);
        return out;
    }
    if bank == 718 {
        var out = melody(riffle::Wave.Triangle, [5, 3, 0], 0.12, 0.45);
        layer(out, tone(riffle::Wave.Sine, 110.0, 60.0, 0.35, 0.4, 0.15), 0.1);
        return out;
    }
    if bank == 719 { return tone(riffle::Wave.Triangle, pent(5), 0.0, 0.03, 0.4, 0.015); }
    if bank == 720 { return melody(riffle::Wave.Sine, [5, 8], 0.05, 0.5); }
    if bank == 721 { return tone(riffle::Wave.Triangle, 180.0, 130.0, 0.09, 0.45, 0.04); }
    if bank == 722 { return melody(riffle::Wave.Triangle, [3, 1], 0.05, 0.4); }
    return riffle::Clip {};
}

fn silt_auditions(out: Audition[>..]&) {
    out.push(Audition { "pour-sand", silt::CUE_POUR, silt::SAND });
    out.push(Audition { "pour-water", silt::CUE_POUR, silt::WATER });
    out.push(Audition { "pour-oil", silt::CUE_POUR, silt::OIL });
    out.push(Audition { "pour-fire", silt::CUE_POUR, silt::FIRE });
    out.push(Audition { "pour-lava", silt::CUE_POUR, silt::LAVA });
    out.push(Audition { "pour-acid", silt::CUE_POUR, silt::ACID });
    out.push(Audition { "pour-solid", silt::CUE_POUR, silt::STONE });
    out.push(Audition { "pour-erase", silt::CUE_POUR, silt::AIR });
    out.push(Audition { "select", silt::CUE_SELECT, silt::SAND });
    out.push(Audition { "steam", silt::CUE_STEAM, 6 });
    out.push(Audition { "quench", silt::CUE_QUENCH, 3 });
    out.push(Audition { "dissolve", silt::CUE_DISSOLVE, 5 });
    out.push(Audition { "ignite", silt::CUE_IGNITE, 5 });
    out.push(Audition { "clear1", silt::CUE_CLEAR, 1 });
    out.push(Audition { "clear2", silt::CUE_CLEAR, 2 });
    out.push(Audition { "clear3", silt::CUE_CLEAR, 3 });
    out.push(Audition { "fail", silt::CUE_FAIL, 0 });
    out.push(Audition { "nav", silt::CUE_NAV, 0 });
    out.push(Audition { "confirm", silt::CUE_CONFIRM, 0 });
    out.push(Audition { "locked", silt::CUE_LOCKED, 0 });
    out.push(Audition { "empty", silt::CUE_EMPTY, 0 });
}
