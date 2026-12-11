namespace termcade;

const VERSION = "0.10.0";

// The version of the game simulation. A replay is verified by a server running the same simulation, so a leaderboard
// keeps one board per simulation version. Bump it to the release's version whenever a change to a game's rules, the
// deterministic RNG or the replay format could change what a replay scores; tests/verify.goose and the
// `sim_golden` checks fail when a recorded result moves without it.
const SIM_VERSION = "0.7.0";
