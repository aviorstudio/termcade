"""Run tests/determinism.goose on this machine and compare the outputs of several machines.

    python tools/determinism.py run       build the harness natively, run it natively and under `goose run`, and write
                                          .artifacts/determinism/<system>-<arch>-<native|jit>.txt
    python tools/determinism.py compare DIR...
                                          compare every output file under the folders; exits 1 when any `replay` or
                                          `state` line differs between two files, and reports `libm` and `float` differences

A server replays runs that clients played on other machines, so what a replay does has to be identical to the last bit
everywhere (floats are hashed through their raw bits). `libm` lines show where the C libraries' math differs. They
decide whether the simulation may use that math, not whether verification works.
"""

from pathlib import Path
import platform
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / '.artifacts' / 'determinism'
EXE = '.exe' if sys.platform == 'win32' else ''
ARCH = {'aarch64': 'arm64', 'amd64': 'x86_64'}.get(platform.machine().lower(), platform.machine().lower())
NAME = f'{platform.system()}-{ARCH}'


def run():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    program = OUTPUT / f'determinism{EXE}'
    subprocess.run(['goose', 'build', '--offline', 'tests/determinism.goose', '-o', str(program)], cwd=ROOT, check=True)
    native = subprocess.run([str(program)], cwd=ROOT, capture_output=True, text=True, encoding='utf-8', check=True).stdout
    jit = subprocess.run(['goose', 'run', '--offline', 'tests/determinism.goose'], cwd=ROOT, capture_output=True,
                         text=True, encoding='utf-8', check=True).stdout
    (OUTPUT / f'{NAME}-native.txt').write_text(native.replace('\r\n', '\n'), encoding='utf-8', newline='\n')
    (OUTPUT / f'{NAME}-jit.txt').write_text(jit.replace('\r\n', '\n'), encoding='utf-8', newline='\n')
    program.unlink()
    print(f'Wrote {OUTPUT / (NAME + "-native.txt")} and the JIT output')


def parse(path):
    lines = {}
    for line in path.read_text(encoding='utf-8').splitlines():
        words = line.split()
        if not words:
            continue
        # A `replay` line is keyed by its kind and game; the others end in a hash and are keyed by the words before it.
        key = ' '.join(words[:2]) if words[0].endswith('replay') else ' '.join(words[:-1])
        lines[key] = line
    return lines


def compare(folders):
    files = sorted(path for folder in folders for path in Path(folder).rglob('*.txt'))
    if len(files) < 2:
        sys.exit(f'Need at least two outputs to compare, found {len(files)}')
    reference = files[0]
    expected = parse(reference)
    failed = False
    differing_libm = set()
    for path in files[1:]:
        actual = parse(path)
        for key in sorted(set(expected) | set(actual)):
            if expected.get(key) == actual.get(key):
                continue
            if key.startswith('libm') or key.startswith('float'):
                differing_libm.add(key.split()[0] + ' ' + key.split()[1])
                continue
            failed = True
            print(f'DIFFERENT {key}\n  {reference.name}: {expected.get(key)}\n  {path.name}: {actual.get(key)}')
    print(f'Compared {len(files)} outputs against {reference.name}.')
    for path in files:
        libm = {k: v for k, v in parse(path).items() if k.startswith('libm')}
        print(f'  {path.name}: {len(libm)} libm probes')
    print('Informational (libm and float-physics) lines that differ between at least two machines: ' + (', '.join(sorted(differing_libm)) or 'none'))
    if failed:
        sys.exit(1)
    print('Replay traces and simulation state are identical on every machine.')


if __name__ == '__main__':
    if len(sys.argv) >= 2 and sys.argv[1] == 'run':
        run()
    elif len(sys.argv) >= 3 and sys.argv[1] == 'compare':
        compare(sys.argv[2:])
    else:
        sys.exit(__doc__)
