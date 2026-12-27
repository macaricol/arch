#!/usr/bin/env python3
"""The installer's screens, in a terminal of their own: started as the USB
does, keys typed when a screen asks, and what follows checked. No root and
nothing installed: the commands that would reach the machine (iwd's, curl,
lsblk...) are stand-ins, first in the PATH.

  test/screens.py

Each test waits for a text before typing, so a slow machine only takes
longer. One that doesn't get there prints the screen's last text.
"""
import concurrent.futures
import fcntl
import os
import pathlib
import pty
import re
import select
import shutil
import signal
import struct
import sys
import tempfile
import termios
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENTER, ESC, RIGHT, UP = b"\r", b"\x1b", b"\x1b[C", b"\x1b[A"
CTRL_U = b"\x15"

# iwd, over D-Bus: one adapter, two networks.
BUSCTL = r"""#!/bin/bash
case "$*" in
  *GetManagedObjects*) echo '{"data":[{
    "/w":{"net.connman.iwd.Station":{},"net.connman.iwd.Device":{"Name":{"data":"wlan0"}}},
    "/n1":{"net.connman.iwd.Network":{"Name":{"data":"Home"},"Type":{"data":"psk"}}},
    "/n2":{"net.connman.iwd.Network":{"Name":{"data":"Work"},"Type":{"data":"8021x"}}}}]}' ;;
  *GetOrderedNetworks*) echo '{"data":[[["/n1",-5000],["/n2",-7000]]]}' ;;
  *Scanning*) echo 'b false' ;;
esac
"""
# Connects with the right password; from then on GitHub answers.
IWCTL = r"""#!/bin/bash
[[ $* == "--passphrase goodpass1 station wlan0 connect Home" ]] && touch "$STATE/online"
"""
CURL = '#!/bin/bash\n[[ -e $STATE/online ]]\n'
NOTHING = "#!/bin/bash\n"

QUESTIONS = r"""
source test/lib.sh; source phases/install.sh
KEYBOARD_CHOICE_FILE=/none GEO_COUNTRY=PT TIMEZONE=Europe/Lisbon
ask_questions
choose_look
printf '\nANSWERS %s\n' "$HOST_NAME $USER_NAME $PASSWORD $KEYMAP $DRIVE $LOOK"
"""

STEPS = r"""
source test/lib.sh
PROGRESS_TOTAL=30
step "First" 10; run sleep 0.5
step "Second" 20; share 0 500; run true; share 500 1000
(( PROGRESS_PERMILLE == 500 )) && echo SHARE-OK
run bash -c 'echo its own words; exit 7' || echo "STATUS $?"
flaky() { [[ -e $work/tried ]] || { touch "$work/tried"; return 1; }; }
retry 0 flaky
kept=''; keep() { kept=yes; sleep 0.3; }
with_spinner keep; echo "KEPT $kept"
finish "All done!"
grep -q 'its own words' "$LOG_FILE" && grep -q 'failed 7' "$LOG_FILE" && echo LOG-OK
(( PROGRESS_SHOWN == PROGRESS_WIDTH * 8 )) && echo BAR-FULL
"""


class Screen:
    def __init__(self, command, stand_ins):
        self.dir = pathlib.Path(tempfile.mkdtemp())
        (self.dir / "bin").mkdir()
        for name, script in stand_ins.items():
            (self.dir / "bin" / name).write_text(script)
            (self.dir / "bin" / name).chmod(0o755)
        env = dict(os.environ, TERM="linux", STATE=str(self.dir), PATH=f"{self.dir}/bin:{os.environ['PATH']}",
                   KEYBOARD_CHOICE_FILE=str(self.dir / "keyboard"), LOG_FILE=str(self.dir / "setup.log"))
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(ROOT)
            # The size set first: the installer lays itself out as it starts.
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 49, 160, 0, 0))
            os.execvpe(command[0], command, env)
        self.seen, self.at = "", 0

    def read(self, timeout):
        """More of the output; False at its end."""
        if select.select([self.fd], [], [], timeout)[0]:
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return False
            # Colours, cursor moves and palette codes left out: only the text.
            self.raw = getattr(self, "raw", b"") + data
            self.seen = re.sub(r"\x1b\]P.{7}|\x1b\[[0-9;?]*[A-Za-z]|\x1b[78]", "",
                               self.raw.decode("utf-8", "ignore"))
            return bool(data)
        return True

    def expect(self, text, timeout=20):
        """Waits for text, after the last one waited for."""
        end = time.monotonic() + timeout
        while text not in self.seen[self.at:]:
            if not self.read(0.1) and text not in self.seen[self.at:]:
                raise AssertionError(f"ended without {text!r}; last text:\n{self.seen[-600:]}")
            if time.monotonic() > end:
                raise AssertionError(f"no {text!r} in {timeout} s; last text:\n{self.seen[-600:]}")
        self.at = self.seen.index(text, self.at) + len(text)

    def answer(self, text, *keys):
        self.expect(text)
        for key in keys:
            time.sleep(0.15)          # a key at a time, as typed: Esc's codes are told by their timing
            os.write(self.fd, key)

    def exits(self, expected=0, timeout=20):
        end = time.monotonic() + timeout
        while self.read(0.1):
            assert time.monotonic() < end, f"still running after {timeout} s"
        self.status = os.waitstatus_to_exitcode(os.waitpid(self.pid, 0)[1])
        self.pid = 0
        assert self.status == expected, f"exit {self.status}, not {expected}; last text:\n{self.seen[-600:]}"

    def close(self):
        if self.pid:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        os.close(self.fd)
        shutil.rmtree(self.dir)


def wifi(screen):
    """Keyboard, scan, a company network refused, a wrong password, the right one."""
    screen.answer("choose · Enter select", ENTER)                    # English (US) leads
    screen.expect("Looking for Wi-Fi networks")
    screen.expect("Choose your Wi-Fi network")
    screen.answer("scan again", b"w", ENTER)
    screen.answer("Work can't be used here", ENTER)
    screen.answer("scan again", ENTER)
    screen.answer("Hold Tab", b"short", ENTER)
    screen.answer("this one has 5", CTRL_U, b"wrongpass", ENTER)
    screen.answer("Couldn't connect to Home", ENTER)
    screen.answer("Hold Tab", b"goodpass1", ENTER)
    screen.expect("Connected. Getting the installer ready")
    screen.exits()
    assert (screen.dir / "keyboard").read_text() == "English (US)\n"
    assert "goodpass1" not in (screen.dir / "setup.log").read_text(), "the password is in the log"


def no_wifi_adapter(screen):
    screen.answer("choose · Enter select", ENTER)
    screen.expect("No Wi-Fi adapter found")
    screen.exits(1)


def questions(screen):
    """Mistakes corrected, back from the review, then yes."""
    screen.answer("Enter select", ENTER)                             # Portuguese leads
    screen.answer("Hostname", b"My PC", ENTER)
    screen.answer("Use lowercase letters", CTRL_U, b"box", ENTER)
    screen.answer("Username", b"me", ENTER)
    screen.answer("Password", b"one", ENTER)
    screen.answer("Confirm password", CTRL_U, b"two", ENTER)
    screen.answer("don't match", b"pw1", ENTER)
    screen.answer("Confirm password", b"pw1", ENTER)
    screen.answer("Choose the installation drive", ENTER)
    screen.answer("Edit your answers", ENTER)                        # Go back is the default
    screen.answer("Choose your keyboard layout", ENTER)              # each answer kept
    screen.answer("Hostname", ENTER)
    screen.answer("Username", ENTER)
    screen.answer("Password", ENTER)
    screen.answer("Confirm password", ENTER)
    screen.answer("Choose the installation drive", ENTER)
    screen.answer("Edit your answers", RIGHT)
    screen.answer("Erase Test Drive", ENTER)
    screen.answer("Choose your desktop's look", ENTER)
    screen.expect(f"ANSWERS box me pw1 pt-latin1 {DRIVE} archman")
    screen.exits()


def steps(screen):
    for text in ("First", "Second", "SHARE-OK", "STATUS 7", "trying again (2 of 3)", "KEPT yes", "All done!", "LOG-OK", "BAR-FULL"):
        screen.expect(text)
    screen.exits()
    assert "its own words" not in screen.seen, "a command's own output is on a step's screen"


# The drive picked has to be a block device; it's never opened.
DRIVE = next((str(p) for p in sorted(pathlib.Path("/dev").iterdir()) if p.is_block_device()), None)
LSBLK = f'#!/bin/bash\n[[ $* == *PATH* ]] && echo "{DRIVE} 10G disk Test Drive"\n'
WIFI = dict(busctl=BUSCTL, iwctl=IWCTL, curl=CURL, rfkill=NOTHING, loadkeys=NOTHING)
TESTS = {
    wifi: (["bash", "setup.sh", "wifi"], WIFI),
    no_wifi_adapter: (["bash", "setup.sh", "wifi"], dict(WIFI, busctl=NOTHING)),
    questions: (["bash", "-c", QUESTIONS], dict(lsblk=LSBLK, loadkeys=NOTHING, findmnt="#!/bin/bash\nexit 1\n")),
    steps: (["bash", "-c", STEPS], {}),
}


def attempt(test):
    if test is questions and not DRIVE:
        return "skip  questions (no block device here)", True
    screen = Screen(*TESTS[test])
    try:
        test(screen)
        return f"ok    {test.__name__}", True
    except AssertionError as error:
        return f"FAIL  {test.__name__}: {error}", False
    finally:
        screen.close()


if __name__ == "__main__":
    with concurrent.futures.ProcessPoolExecutor() as pool:
        results = list(pool.map(attempt, TESTS))
    print("\n".join(line for line, _ in results))
    sys.exit(not all(passed for _, passed in results))
