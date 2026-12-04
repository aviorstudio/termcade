"""Keep the PTY's controlling session alive while its foreground program exits."""

import os
import subprocess
import sys


def main():
    report, release = map(int, sys.argv[1:3])
    game = subprocess.Popen(sys.argv[3:])
    os.write(report, f'{game.pid}\n'.encode())
    status = game.wait()
    os.write(report, f'{status}\n'.encode())
    os.close(report)
    os.read(release, 1)
    os.close(release)


if __name__ == '__main__':
    main()
