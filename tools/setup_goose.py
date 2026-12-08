"""Build the pinned Goose compiler.

Termcade runs on Aukio, whose coroutines exist only on Goose `main`, so the compiler is the commit named in goose.pin,
built from source and unpatched: it clones aardappel/goose read-only into .artifacts/goose-src, builds it with CMake and
Ninja into .artifacts/goose-build with every bundled package compiled in (-DGOOSE_BUILTIN_LIBS=all, as Goose's own
releases are built, so Riffle's audio is bundled), and checks that `goose --version` names the pin. Mise puts
.artifacts/goose-build on the PATH. On Linux the SDL development packages (X11 or Wayland headers) must be installed
for this build. Nothing is ever pushed to or patched in the Goose repository.
"""

from pathlib import Path
import os
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / '.artifacts'
EXE = '.exe' if os.name == 'nt' else ''
REPOSITORY = 'https://github.com/aardappel/goose.git'
SOURCE = ARTIFACTS / 'goose-src'
BUILD = ARTIFACTS / 'goose-build'
GOOSE = BUILD / f'goose{EXE}'


def pinned_commit():
    for line in (ROOT / 'goose.pin').read_text(encoding='utf-8').splitlines():
        line = line.strip()
        if line and not line.startswith('#'):
            if len(line) != 40 or any(c not in '0123456789abcdef' for c in line):
                raise SystemExit('goose.pin must hold a full 40-character lowercase commit hash')
            return line
    raise SystemExit('goose.pin holds no commit')


def run(command, **kwargs):
    subprocess.run([str(part) for part in command], check=True, **kwargs)


def version_of(binary):
    try:
        done = subprocess.run([str(binary), '--version'], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return ''
    return done.stdout.strip() if done.returncode == 0 else ''


def names_pin(version, commit):
    # `git describe --always` abbreviates the commit; accept any abbreviation of at least seven characters.
    return any(commit[:length] in version for length in range(40, 6, -1))


def fetch_source(commit):
    SOURCE.mkdir(parents=True, exist_ok=True)
    if not (SOURCE / '.git').exists():
        run(['git', 'init', '--quiet', SOURCE])
        run(['git', '-C', SOURCE, 'remote', 'add', 'origin', REPOSITORY])
    head = subprocess.run(['git', '-C', str(SOURCE), 'rev-parse', 'HEAD'], capture_output=True, text=True)
    if head.returncode == 0 and head.stdout.strip() == commit:
        return
    run(['git', '-C', SOURCE, 'fetch', '--quiet', '--depth', '1', 'origin', commit])
    run(['git', '-C', SOURCE, 'checkout', '--quiet', '--force', 'FETCH_HEAD'])


def build_goose(commit):
    fetch_source(commit)
    for tool in ('cmake', 'ninja'):
        if shutil.which(tool) is None:
            raise SystemExit(f'{tool} is not on the PATH: run `mise run setup` through Mise')
    run(['cmake', '-S', SOURCE, '-B', BUILD, '-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', '-DGOOSE_BUILTIN_LIBS=all'])
    run(['cmake', '--build', BUILD])


def main():
    commit = pinned_commit()
    if not names_pin(version_of(GOOSE), commit):
        build_goose(commit)
    version = version_of(GOOSE)
    if not names_pin(version, commit):
        raise SystemExit(f'goose --version reports {version!r}, which does not name the pin {commit}')
    print(f'{version} (pin {commit})')


if __name__ == '__main__':
    sys.exit(main())
