namespace gloamdeep;

import std;

// Static content tables: monsters, elites, items and their unidentified flavors.

// ---- monsters ----

const M_RAT = 0;
const M_BAT = 1;
const M_GLOOP = 2;
const M_ARCHER = 3;
const M_LURKER = 4;
const M_CANTOR = 5;
const M_IMP = 6;
const M_BRUTE = 7;
const M_WARDEN = 8;
const MONSTER_KINDS = 9;

struct MonsterDef {
    name:  const u8[:],
    glyph: u8,
    hp:    i32,
    low:   i32,
    high:  i32,
    armor: i32,
    speed: i32,
    xp:    i32,
    color: u32,
    dark:  u32,
    light: u32,
}

let monster_defs: MonsterDef[9] = [
    MonsterDef { "Cinder Rat", 'r', 5, 1, 3, 0, 150, 3, 0xe08a4c, 0x7a3c1c, 0 },
    MonsterDef { "Gloam Bat", 'b', 4, 1, 2, 0, 200, 3, 0x9a7ad8, 0x4a3478, 0 },
    MonsterDef { "Mire Gloop", 'o', 12, 1, 4, 0, 85, 5, 0x6fd06a, 0x2c7a3a, 0x3cff7a },
    MonsterDef { "Hollow Archer", 'a', 7, 3, 5, 0, 100, 7, 0xd8d2b0, 0x7c765c, 0 },
    MonsterDef { "Grave Lurker", 'l', 11, 4, 6, 1, 100, 9, 0x8aa0b8, 0x40505e, 0 },
    MonsterDef { "Tallow Cantor", 'c', 9, 1, 2, 0, 100, 10, 0xf2e0a0, 0xa8863a, 0xffd070 },
    MonsterDef { "Tallow Imp", 'i', 3, 1, 3, 0, 125, 2, 0xffb04c, 0xb35a1a, 0xff9a30 },
    MonsterDef { "Stone Brute", 'B', 24, 6, 9, 2, 60, 14, 0xc0705c, 0x6a3a30, 0 },
    MonsterDef { "Pale Wickward", 'W', 90, 5, 9, 2, 100, 100, 0xf4ecd0, 0xa8a088, 0xfff0c0 },
];

// Monster modes.
const MODE_SLEEP = 0;
const MODE_HUNT = 1;
const MODE_AIM = 2;
const MODE_WIND = 3;
const MODE_REST = 4;

// Elite modifiers.
const E_NONE = 0;
const E_GILDED = 1;
const E_VENOMOUS = 2;
const E_BLAZING = 3;

let elite_names:  const u8[:][4] = ["", "Gilded", "Venomous", "Blazing"];
let elite_colors: u32[4]         = [0xffffff, 0xffd166, 0x6bff8a, 0xff6a3a];

// ---- items ----

const I_GOLD = 0;
const I_POTION = 1;
const I_SCROLL = 2;
const I_WEAPON = 3;
const I_ARMOR = 4;
const I_LANTERN = 5;
const I_CHARM = 6;

// Equipment slots, in the inventory's `equip` array.
const SLOT_WEAPON = 0;
const SLOT_ARMOR = 1;
const SLOT_LANTERN = 2;
const SLOT_CHARM = 3;
const PACK = 9;

// Potions.
const P_HEAL = 0;
const P_HASTE = 1;
const P_MIGHT = 2;
const P_VENOM = 3;
const P_EMBERS = 4;
const P_GLOOM = 5;
const P_CLARITY = 6;
const P_SKIN = 7;
const POTIONS = 8;

let potion_names: const u8[:][8] = ["Healing", "Haste", "Might", "Venom", "Embers", "Gloom", "Clarity", "Stoneskin"];
let potion_notes: const u8[:][8] = [
    "Restores a good share of your health and clears poison.",
    "Doubles your speed for a short while.",
    "Your strikes land harder for a while.",
    "Poison. Better thrown away than drunk.",
    "Sets you alight and floods the room with firelight.",
    "A swallowed shadow. Dims your lantern but also hides you from watchers.",
    "Shows the layout of the whole floor.",
    "Your skin turns to stone: extra armor for a while.",
];
let potion_looks:  const u8[:][8] = ["murky", "ruby", "amber", "cerulean", "violet", "milky", "jade", "smoky"];
let potion_colors: u32[8]         = [0x9b8f6a, 0xff4d6d, 0xffb347, 0x4d9bff, 0xb06bff, 0xe6e6f2, 0x4ee1a0, 0x8c96a8];
let potion_weight: i32[8]         = [30, 10, 10, 8, 6, 6, 12, 10];

// Scrolls.
const S_TELEPORT = 0;
const S_BLAST = 1;
const S_RADIANCE = 2;
const S_STUN = 3;
const S_WAKE = 4;
const S_TEMPER = 5;
const SCROLLS = 6;

let scroll_names: const u8[:][6] = ["Teleport", "Cinder Blast", "Radiance", "Stun Wave", "Waking", "Tempering"];
let scroll_notes: const u8[:][6] = [
    "Whisks you to somewhere else on the floor.",
    "A ring of fire burns every enemy you can see.",
    "A flood of white light: wider sight, and nothing hides from it.",
    "Enemies in sight are stunned for several turns.",
    "A shriek that wakes every creature on the floor.",
    "Sharpens your wielded weapon by one.",
];
let scroll_looks:  const u8[:][6] = ["VELA KORR", "ZEN IBAL", "OTH MARU", "PHEL ASK", "UNDRA", "KOSH NAL"];
let scroll_weight: i32[6]         = [14, 14, 14, 12, 6, 10];

// Weapons.
const W_KNIFE = 0;
const W_SWORD = 1;
const W_SPEAR = 2;
const W_AXE = 3;
const W_HAMMER = 4;
const WEAPONS = 5;

struct WeaponDef { name: const u8[:], low: i32, high: i32, note: const u8[:], min_depth: i32 }

let weapon_defs: WeaponDef[5] = [
    WeaponDef { "Rusty Knife", 2, 3, "Quick hands: 25% crits for triple damage.", 1 },
    WeaponDef { "Short Sword", 3, 5, "Honest steel. No tricks.", 1 },
    WeaponDef { "Pike", 3, 5, "Reach 2: strikes a foe two tiles away in a line.", 2 },
    WeaponDef { "Hand Axe", 2, 4, "Cleaves every enemy next to you.", 3 },
    WeaponDef { "Warhammer", 5, 8, "Heavy: 30% to stun what it hits.", 4 },
];

// Armor.
const A_PADDED = 0;
const A_RINGMAIL = 1;
const A_PLATE = 2;
const ARMORS = 3;

struct ArmorDef { name: const u8[:], armor: i32, note: const u8[:], min_depth: i32 }

let armor_defs: ArmorDef[3] = [
    ArmorDef { "Quilted Vest", 1, "Light and quiet.", 1 },
    ArmorDef { "Ringmail", 2, "Solid protection.", 2 },
    ArmorDef { "Plate Harness", 4, "Heavy: you recover health at half pace.", 4 },
];

// Lanterns: radius, color, whether the flame flickers.
const L_CANDLE = 0;
const L_BRASS = 1;
const L_GLOW = 2;
const L_EMBER = 3;
const LANTERNS = 4;

struct LanternDef { name: const u8[:], radius: i32, color: u32, steady: bool, note: const u8[:], min_depth: i32 }

let lantern_defs: LanternDef[4] = [
    LanternDef { "Tallow Candle", 5, 0xffb15a, false, "A small, warm flame.", 1 },
    LanternDef { "Brass Lantern", 7, 0xffd98a, false, "Wide golden light.", 2 },
    LanternDef { "Glowstone", 6, 0x8ad8ff, true, "Cold, steady light. Reveals dormant creatures.", 3 },
    LanternDef { "Ember Lamp", 8, 0xff7a3a, false, "Blazing: melee attackers catch fire.", 5 },
];

// Charms.
const C_REGEN = 0;
const C_WARD = 1;
const C_FANG = 2;
const C_CINDER = 3;
const CHARMS = 4;

struct CharmDef { name: const u8[:], note: const u8[:], min_depth: i32 }

let charm_defs: CharmDef[4] = [
    CharmDef { "Mending Band", "Slowly knits wounds as you walk.", 2 },
    CharmDef { "Warding Signet", "Immune to poison, and +1 armor.", 3 },
    CharmDef { "Vampire Fang", "Kills restore 2 health.", 3 },
    CharmDef { "Cinder Ring", "Immune to fire. Your hits may ignite foes.", 4 },
];

// ---- room and floor flavor ----

let floor_names: const u8[:][9] = [
    "The Drowned Cellars", "The Drowned Cellars", "The Mire Vaults", "The Mire Vaults", "The Weeping Crypt",
    "The Weeping Crypt", "The Tallow Foundry", "The Tallow Foundry", "The Wick Chamber",
];

// ---- tables ----

fn hash(a: i64) -> i64 {
    var h: u64 = (a as! u64) * 2654435761 + 40503;
    h = (h ^ (h >> 13)) * 1274126177;
    h = h ^ (h >> 16);
    return (h & 0x7fffffff) as i64;
}

// XP needed to reach each level, level 1 at zero.
let xp_levels: i32[10] = [0, 8, 20, 36, 56, 80, 110, 145, 185, 230];
const MAX_LEVEL = 10;

fn text_fit(text: const u8[:], limit: i32) -> const u8[:] {
    return if text.len > limit { text[..limit as i64] } else { text };
}
