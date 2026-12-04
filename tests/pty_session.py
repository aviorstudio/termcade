"""Keep the PTY's controlling session alive while its foreground program exits."""

import os
import subprocess
import sys
import termios


def main():
    report, release = map(int, sys.argv[1:3])
    before = termios.tcgetattr(0)
    game = subprocess.Popen(sys.argv[3:])
    os.write(report, f'{game.pid}\n'.encode())
    status = game.wait()
    after = termios.tcgetattr(0)
    if sys.platform == 'darwin':
        # XNU sets PENDIN on the switch back to canonical mode. It reflects
        # line-discipline state until the next input read, not a mode setting.
        before[3] &= ~termios.PENDIN
        after[3] &= ~termios.PENDIN
    if before != after:
        os.write(2, f'Terminal attributes before {before!r}, after {after!r}\n'.encode())
    os.write(report, f'{status}\n{int(before == after)}\n'.encode())
    os.close(report)
    os.read(release, 1)
    os.close(release)


if __name__ == '__main__':
    main()
