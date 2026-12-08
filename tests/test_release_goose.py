"""A game author on the released Goose 2026.4 still has a working toolkit.

The arcade is built with the Goose commit in goose.pin because it runs on Aukio, but `termcade dev` scaffolds, checks and
builds games with the compiler on the author's PATH (or TERMCADE_GOOSE), and the toolkit and games stay plain Goose that
compiles on the release. This runs the author's journey with that release, given as TERMCADE_RELEASE_GOOSE, and is skipped
without it. CI sets it on Linux.
"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from test_cli import EXE, termcade

RELEASE = os.environ.get('TERMCADE_RELEASE_GOOSE', '')


@unittest.skipUnless(RELEASE, 'set TERMCADE_RELEASE_GOOSE to the Goose 2026.4 release compiler')
class ReleasedGoose(unittest.TestCase):
    def test_scaffold_check_and_build(self):
        with tempfile.TemporaryDirectory(prefix='termcade-release-goose-') as temporary:
            folder = Path(temporary)
            env = dict(os.environ, TERMCADE_GOOSE=RELEASE, GOOSE_HOME=str(folder / 'goose-home'))
            version = subprocess.run([RELEASE, '--version'], capture_output=True, text=True, check=True).stdout
            self.assertIn('v2026.4', version)
            self.assertEqual(termcade('dev', 'new', 'author-game', cwd=folder, env=env).returncode, 0)
            project = folder / 'author-game'
            fetched = subprocess.run([RELEASE, 'fetch', 'author-game/main.goose'], cwd=folder, env=env,
                                     capture_output=True, text=True)
            self.assertEqual(fetched.returncode, 0, fetched.stderr)
            checked = termcade('dev', 'check', project, cwd=folder, env=env)
            self.assertEqual(checked.returncode, 0, checked.stderr)
            self.assertEqual(checked.stdout.strip(), 'Score 6\nComplete yes')
            built = termcade('dev', 'build', project, cwd=folder, env=env)
            self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
            executable = project / 'dist' / f'author-game{EXE}'
            self.assertTrue(executable.is_file())
            info = subprocess.run([str(executable), '--info', '-'], capture_output=True, text=True, timeout=60)
            self.assertEqual(info.returncode, 0, info.stderr)
            self.assertIn('author-game', info.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
