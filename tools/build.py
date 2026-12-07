"""Build the native Termcade executable and its matching Goose toolkit."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / '.artifacts'
OUTPUT = ARTIFACTS / 'build'
BINARY = 'termcade.exe' if os.name == 'nt' else 'termcade'
TOOLKIT_FILES = (
    'termcade.goose', 'termcade.build', 'CMakeLists.txt', 'src/arcade.goose', 'src/canvas.goose',
    'src/font.goose', 'src/fx.goose', 'src/game.goose', 'src/input.goose', 'src/platform.goose',
    'src/project.goose', 'src/replay.goose', 'src/scores.goose', 'src/sound.goose', 'src/version.goose',
    'src/native/backend.goose.in', 'src/native/posix.goose.in', 'src/native/windows.goose',
    'examples/starter/game.goose', 'examples/starter/replay.txt',
)


def version():
    data = (ROOT / 'src/version.goose').read_text(encoding='utf-8')
    match = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$', data, re.MULTILINE)
    if not match:
        raise ValueError('Invalid Termcade version declaration')
    return match[1]


def main():
    ARTIFACTS.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='build-', dir=ARTIFACTS) as scratch:
        stage = Path(scratch) / 'output'
        stage.mkdir()
        binary = stage / BINARY
        subprocess.run(['goose', 'build', '--offline', 'app/main.goose', '-o', str(binary)],
                       cwd=ROOT, check=True)
        actual = subprocess.check_output([str(binary), '--version'], text=True).strip()
        if actual != f'termcade {version()}':
            raise ValueError(f'Unexpected built version: {actual}')
        shutil.copyfile(ROOT / 'THIRD_PARTY_NOTICES.txt', stage / 'THIRD_PARTY_NOTICES.txt')

        contents = [(ROOT / name).read_bytes() for name in TOOLKIT_FILES]
        if any(not item or b'\0' in item for item in contents):
            raise ValueError('Toolkit sources must be nonempty text files')
        (stage / f'termcade-toolkit-v{version()}').write_bytes(b'\0'.join(contents) + b'\0')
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
