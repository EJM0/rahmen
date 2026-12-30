#!/usr/bin/env python3
"""End-to-end tests: drive the prompt in real pseudo terminals.

Run with:  python3 tests/test_rahmen.py
Uses only the standard library and a temporary HOME.
"""
import fcntl, os, platform, pty, re, select, shutil, struct, subprocess, tempfile, termios, time, unittest
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ZSH = shutil.which("zsh")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b[=>]")
RED, YELLOW, CYAN, GREEN = "255;138;128", "255;215;64", "132;255;255", "102;255;166"
CTRL_C, CTRL_Z = "\x03", "\x1a"


def git(cwd, *args, check=True):
    env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull}
    for who in ("AUTHOR", "COMMITTER"):
        env |= {f"GIT_{who}_NAME": "test", f"GIT_{who}_EMAIL": "test@example.invalid"}
    subprocess.run(["git", *args], cwd=cwd, env=env, check=check, capture_output=True)


def terminal(cwd, home, keys=(), cols=100, env=None, config=""):
    """Start zsh with the theme, send keys, return the raw output."""
    zdot = Path(tempfile.mkdtemp(dir=home))
    (zdot / ".zshrc").write_text(f"{config}\nsource {ROOT}/rahmen.plugin.zsh\n")
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(cwd)
        os.execve(ZSH, ["zsh", "-d", "-i"], {
            "HOME": str(home), "ZDOTDIR": str(zdot), "PATH": os.environ["PATH"], "USER": "tester",
            "LANG": "en_US.UTF-8" if platform.system() == "Darwin" else "C.UTF-8",
            "TERM": "xterm-256color", "COLORTERM": "truecolor", **(env or {})})
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, cols, 0, 0))
    out = b""

    def read(seconds):
        nonlocal out
        end = time.time() + seconds
        while time.time() < end:
            if select.select([fd], [], [], 0.02)[0]:
                try:
                    out += os.read(fd, 65536)
                except OSError:
                    return

    read(2)
    for key in keys:
        os.write(fd, key.encode())
        read(1)
    os.close(fd)
    os.waitpid(pid, 0)
    return out.decode(errors="replace")


def last_prompt(raw):
    return ANSI.sub("", raw[raw.rindex("┏"):])


class Prompt(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.home = home = Path(cls.tmp.name).resolve() / "home"
        (home / "a/b/c/d").mkdir(parents=True)
        base = home / "repos"
        base.mkdir()
        git(base, "init", "-q", "--bare", "origin.git")

        def clone(name):
            git(base, "clone", "-q", "origin.git", name)
            return base / name

        seed = clone("seed")
        git(seed, "checkout", "-q", "-b", "main")
        (seed / "f").write_text("a\n")
        git(seed, "add", "f"); git(seed, "commit", "-qm", "a"); git(seed, "push", "-qu", "origin", "main")
        git(base / "origin.git", "symbolic-ref", "HEAD", "refs/heads/main")
        clean, changed, ahead, conflict = map(clone, ("clean", "changed", "ahead", "conflict"))
        (changed / "f").write_text("b\n")
        (ahead / "f").write_text("b\n"); git(ahead, "commit", "-qam", "b")
        git(conflict, "checkout", "-q", "-b", "other")
        (conflict / "f").write_text("x\n"); git(conflict, "commit", "-qam", "x")
        git(conflict, "checkout", "-q", "main")
        (conflict / "f").write_text("y\n"); git(conflict, "commit", "-qam", "y")
        git(conflict, "merge", "other", check=False)
        long, evil = base / "long", base / "evil"
        long.mkdir(); evil.mkdir()
        git(long, "init", "-q", "-b", "feature/a-really-long-branch-name-that-keeps-going")
        git(evil, "init", "-q", "-b", "x$(touch${IFS}PWNED)%F{red}")
        cls.evil = evil
        cls.menu, managed = home / "menu", home / "managed"
        cls.menu.mkdir(); managed.mkdir()
        (managed / ".zshrc").write_text("# Von rahmen-setup erzeugt\n")
        jobs = {
            "clean": (clean,), "changed": (changed,), "ahead": (ahead,), "conflict": (conflict,),
            "long": (long,), "evil": (evil, ["\r"]),
            "path": (home / "a/b/c/d",),
            "error": (home, ["false\r"]),
            "ctrl_c": (home, ["echo hello", CTRL_C]),
            "ctrl_z": (home, ["sleep 60\r", CTRL_Z]),
            "local": (home,),
            "ssh": (home, (), 100, {"SSH_CONNECTION": "1 2 3 4"}),
            "user": (home, (), 100, None, "RAHMEN_USER=1"),
            "never": (home, (), 100, None, "RAHMEN_USER=0"),
            # l = next color, Enter = save
            "menu": (cls.menu, ["rahmen-setup\r", "l", "\r"], 100, {"HOME": str(cls.menu)}),
            "managed": (managed, ["rahmen-setup\r", "q"], 100, {"HOME": str(managed)}),
            "info": (home, ["echo one\r", "rahmen-info 1\r"]),
        }
        with ProcessPoolExecutor(4) as pool:
            runs = {k: pool.submit(terminal, v[0], home, *v[1:]) for k, v in jobs.items()}
            cls.out = {k: f.result() for k, f in runs.items()}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def git_state(self, name, color, text):
        self.assertIn(text, last_prompt(self.out[name]))
        self.assertIn(f"\x1b[38;2;{color}m", self.out[name][self.out[name].rindex("┏"):])

    def test_git_clean(self): self.git_state("clean", GREEN, "main ≡")
    def test_git_changed(self): self.git_state("changed", YELLOW, "~1")
    def test_git_ahead(self): self.git_state("ahead", CYAN, "↑1")
    def test_git_conflict(self): self.git_state("conflict", RED, "MERGE main")

    def test_long_branch_is_shortened(self):
        self.assertRegex(last_prompt(self.out["long"]), r"feature/a-real\w*…")
        self.assertNotIn("branch-name", last_prompt(self.out["long"]))

    def test_branch_name_is_never_executed(self):
        self.assertIn("x$(touch${IFS}PWNED)%F{red}", last_prompt(self.out["evil"]))
        self.assertFalse((self.evil / "PWNED").exists())

    def test_long_path_is_shortened(self): self.assertIn("[~/…/c/d]>", last_prompt(self.out["path"]))
    def test_exit_code(self): self.assertIn("[x1 ERROR]", last_prompt(self.out["error"]))

    def test_ctrl_c_shrinks_old_and_rebuilds_new_prompt(self):
        self.assertRegex(ANSI.sub("", self.out["ctrl_c"]), r"\d\d:\d\d > echo hello")
        self.assertIn("[x130 INT]", last_prompt(self.out["ctrl_c"]))

    def test_paused_job(self): self.assertIn("[✦1]", last_prompt(self.out["ctrl_z"]))

    def test_user_only_when_useful(self):
        self.assertRegex(last_prompt(self.out["local"]), r"┏\[[^\]@]+\]\r")
        self.assertNotRegex(ANSI.sub("", self.out["clean"]), r"┏\[[^\] ]+\]")  # not even briefly
        self.assertTrue(last_prompt(self.out["never"]).startswith("┏\r"))
        self.assertRegex(last_prompt(self.out["ssh"]), r"┏\[[^\]@]+@[^\]]+\]")
        self.assertRegex(last_prompt(self.out["user"]), r"┏\[[^\]@]+\]")

    def test_setup_command_changes_the_look_at_once(self):
        self.assertIn("Aussehen ändern", ANSI.sub("", self.out["menu"]))
        self.assertIn("RAHMEN_COLOR='#7AA2F7'", (self.menu / ".zsh/rahmen/config.zsh").read_text())
        self.assertIn("\x1b[38;2;122;162;247m[", self.out["menu"][self.out["menu"].rindex("┏"):])
        self.assertFalse((self.menu / ".zshrc").exists())

    def test_setup_command_reopens_the_full_setup(self):
        self.assertIn("Setup 1/4", ANSI.sub("", self.out["managed"]))

    def test_info(self): self.assertIn("[OK]", ANSI.sub("", self.out["info"]))


class Setup(unittest.TestCase):
    @unittest.skipUnless(platform.system() == "Darwin", "setup is macOS only")
    def test_dry_run_keeps_user_lines_and_changes_nothing(self):
        with tempfile.TemporaryDirectory() as home:
            home = Path(home)
            files = {
                ".zprofile": 'eval "$(/opt/homebrew/bin/brew shellenv)"\nexport MINE=1\n',
                ".zshrc": "alias hi='echo hi'\n",
                ".zsh_plugins.txt": "# Von rahmen-setup erzeugt\nmattmc3/ez-compinit\nEJM0/rahmen\nme/my-plugin kind:defer\n",
            }
            for name, text in files.items():
                (home / name).write_text(text)
            run = subprocess.run([ZSH, "-f", ROOT / "rahmen-setup.zsh", "--dry-run", "--yes"],
                                 env={**os.environ, "HOME": str(home)}, capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            stage = Path(re.search(r"^\s*(/\S*rahmen-setup\.\w+)", run.stdout, re.M)[1])
            try:
                profile = (stage / ".zprofile").read_text()
                self.assertEqual(profile.count("brew shellenv"), 1)
                self.assertIn("export MINE=1", profile)
                plugins = (stage / ".zsh_plugins.txt").read_text()
                self.assertIn("me/my-plugin kind:defer", plugins)
                self.assertEqual(plugins.count("ez-compinit"), 1)
                self.assertEqual(plugins.count("EJM0/rahmen"), 1)
                self.assertIn("alias hi=", (stage / ".zsh/local.zsh").read_text())
            finally:
                shutil.rmtree(stage)
            for name, text in files.items():
                self.assertEqual((home / name).read_text(), text)
            self.assertEqual({p.name for p in home.iterdir()}, set(files))


if __name__ == "__main__":
    unittest.main(verbosity=2)
