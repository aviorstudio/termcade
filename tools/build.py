"""Build the native Termcade executable and its matching Goose toolkit."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / '.artifacts'
OUTPUT = ARTIFACTS / 'build'
BINARY = 'termcade.exe' if os.name == 'nt' else 'termcade'


def main():
    ARTIFACTS.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='build-', dir=ARTIFACTS) as scratch:
        stage = Path(scratch) / 'output'
        toolkit = stage / 'toolkit'
        toolkit.mkdir(parents=True)
        binary = stage / BINARY
        subprocess.run(['goose', 'build', '--offline', 'app/main.goose', '-o', str(binary)],
                       cwd=ROOT, check=True)
        subprocess.run([str(binary), '--version'], check=True)
        shutil.copyfile(ROOT / 'THIRD_PARTY_NOTICES.txt', stage / 'THIRD_PARTY_NOTICES.txt')

        for name in ('termcade.goose', 'termcade.build'):
            shutil.copyfile(ROOT / name, toolkit / name)
        shutil.copytree(ROOT / 'src', toolkit / 'src')
        for source, name in [('game.goose', 'starter.goose'), ('replay.txt', 'replay.txt')]:
            shutil.copyfile(ROOT / 'examples/spark' / source, toolkit / name)
        previous = Path(scratch) / 'previous'
        if OUTPUT.exists():
            OUTPUT.rename(previous)
        try:
            stage.rename(OUTPUT)
        except OSError:
            if previous.exists():
                previous.rename(OUTPUT)
            raise
    print(f'Termcade executable and toolkit: {OUTPUT}')


if __name__ == '__main__':
    main()
