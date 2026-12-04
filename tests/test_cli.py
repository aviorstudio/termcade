"""Built CLI journeys through the generated and checked-in Goose projects."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / '.artifacts/build' / ('termcade.exe' if os.name == 'nt' else 'termcade')
VERSION = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$',
                    (ROOT / 'src/version.goose').read_text(), re.MULTILINE)[1]


def termcade(*args, cwd=ROOT):
    return subprocess.run([str(BINARY), *map(str, args)], cwd=cwd, capture_output=True,
                          text=True, encoding='utf-8', timeout=90)


class Workflows(unittest.TestCase):
    def test_help_and_version(self):
        help_text = termcade('--help')
        self.assertEqual(help_text.returncode, 0, help_text.stderr)
        self.assertIn('dev play', help_text.stdout)
        self.assertEqual(termcade('--version').stdout.strip(), f'termcade {VERSION}')
        self.assertEqual(termcade('publish').returncode, 2)

    def test_scaffold_edit_and_replay(self):
        with tempfile.TemporaryDirectory(prefix='termcade-cli-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'studio/my-game', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'my-game'
            first = termcade('dev', 'check', cwd=project)
            self.assertEqual(first.returncode, 0, first.stderr)
            self.assertEqual(first.stdout.strip(), 'Score 1\nComplete yes')

            game = project / 'game.goose'
            original = game.read_text(encoding='utf-8')
            changed = original.replace('const GOAL = 6;', 'const GOAL = 3;')
            self.assertNotEqual(changed, original)
            game.write_text(changed, encoding='utf-8')
            replay = project / 'replay.txt'
            replay.write_text('right right\n', encoding='utf-8')
            edited = termcade('dev', 'check', project)
            self.assertEqual(edited.returncode, 0, edited.stderr)
            self.assertEqual(edited.stdout.strip(), 'Score 1\nComplete yes')

            replay.write_text('right invalid\n', encoding='utf-8')
            invalid = termcade('dev', 'check', project)
            self.assertNotEqual(invalid.returncode, 0)
            self.assertIn('Unrecognized replay action at byte 6', invalid.stderr)

    def test_examples(self):
        examples = [
            ('spark', 1, 'yes'), ('signal-relay', 3, 'yes'),
            ('paddle', 1, 'no'), ('downstack', 128, 'yes'), ('coil', 2, 'yes'),
            ('brick', 1, 'no'), ('drift', 1, 'no'), ('siege', 2, 'no'),
        ]
        for name, score, complete in examples:
            with self.subTest(name=name):
                checked = termcade('dev', 'check', ROOT / 'examples' / name)
                self.assertEqual(checked.returncode, 0, checked.stderr)
                self.assertEqual(checked.stdout.strip(), f'Score {score}\nComplete {complete}')


class ProjectBoundaries(unittest.TestCase):
    def test_scaffold_rejects_paths_and_preserves_existing_project(self):
        with tempfile.TemporaryDirectory(prefix='termcade-boundary-') as temporary:
            folder = Path(temporary)
            project = folder / 'existing'
            project.mkdir()
            sentinel = project / 'game.goose'
            sentinel.write_text('keep', encoding='utf-8')
            for name in ('../escape', 'studio/../escape', 'x/y/z', 'bad name', 'con'):
                with self.subTest(name=name):
                    self.assertEqual(termcade('dev', 'new', name, cwd=folder).returncode, 2)
            self.assertNotEqual(termcade('dev', 'new', 'existing', cwd=folder).returncode, 0)
            self.assertEqual(sentinel.read_text(encoding='utf-8'), 'keep')
            self.assertEqual(list(folder.iterdir()), [project])

    def test_project_path_is_a_literal_argument(self):
        with tempfile.TemporaryDirectory(prefix='termcade-path-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'literal', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'café with spaces & an apostrophe\''
            (folder / 'literal').rename(project)
            checked = termcade('dev', 'check', project)
            self.assertEqual(checked.returncode, 0, checked.stderr)
            self.assertIn('Complete yes', checked.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
