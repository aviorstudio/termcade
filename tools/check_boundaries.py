"""Check where Aukio may appear in the source.

Aukio owns only the waiting of the Library (app/). The simulation, the replay verifier (verify/), the toolkit that game authors compile with a released
Goose, the examples and the sounds must not import it or read the wall clock to decide what happens in a step, so a
replay repeats exactly on any machine, including a server that runs replays without a terminal.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
# Directories whose Goose files must not mention Aukio at all.
FORBIDDEN = ('src', 'examples', 'sound', 'tests', 'verify', 'board')
# Files in app/ that are pure Goose and tested headlessly.
PURE = ('app/pacing.goose',)
# The only places that may read the wall clock in simulation code: benchmarks, never part of a game or its replay.
CLOCK = re.compile(r'\bclock_ns\s*\(')
CLOCK_ALLOWED = {'examples/silt/bench.goose', 'examples/cinderwake/bench.goose'}


def main():
    problems = []
    for folder in FORBIDDEN:
        for path in sorted((ROOT / folder).rglob('*.goose')):
            relative = path.relative_to(ROOT).as_posix()
            text = path.read_text(encoding='utf-8')
            if re.search(r'\baukio', text, re.IGNORECASE):
                problems.append(f'{relative} mentions Aukio; only app/ may use it')
            if folder == 'examples' and CLOCK.search(text) and relative not in CLOCK_ALLOWED:
                problems.append(f'{relative} reads the wall clock; a game step may depend only on its input and seed')
    for relative in PURE:
        if re.search(r'\baukio', (ROOT / relative).read_text(encoding='utf-8'), re.IGNORECASE):
            problems.append(f'{relative} must stay free of Aukio')
    if problems:
        sys.exit('\n'.join(problems))
    print('Aukio appears only in app/; the examples read no clock.')


if __name__ == '__main__':
    main()
