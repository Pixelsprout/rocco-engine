"""PROTOTYPE client for runner.roc. usage: client.py <scenario>... (default: all)"""
import json, os, re, signal, socket, subprocess, sys, threading, time
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
WIN = os.name == "nt"; EXE = os.environ.get("RUNNER") or os.path.join(HERE, "runner.exe" if WIN else "runner.bin")
PONG = os.path.join(ROOT, "examples", "pong", "pong.exe" if WIN else "pong_linux.bin" if sys.platform == "linux" else "pong.bin")
FAKE = [sys.executable, os.path.join(HERE, "fake.py")]
FAKE_GAME = "FAKE_GAME" in os.environ
POLL = os.environ.get("POLL_MS", "1")
PREFIX = os.environ.get("GAME_PREFIX", "").split()
GAME = FAKE + ["serve"] if FAKE_GAME else [*PREFIX, PONG]

def alive(pid):
    if WIN:
        out = subprocess.run(["tasklist", "/FI", f"PID eq {pid}", "/NH"], capture_output=True, text=True).stdout
        return str(pid) in out
    out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(out) and not out.startswith("Z")

class Run:
    def __init__(self, build=None, game=None, launch=None, token=None, **popen):
        words = [POLL, os.path.join(ROOT, "examples", "pong"), *(build or FAKE + ["sleep"]), "--", *(game or FAKE + ["sleep"])]
        self.proc = subprocess.Popen([*(launch or [EXE]), *words], cwd=ROOT, stdout=subprocess.PIPE, stderr=popen.pop("stderr", None), text=True, **popen)
        line = self.proc.stdout.readline().split()
        assert line and line[0] == "READY", line
        self.sock = socket.create_connection(("127.0.0.1", int(line[1])))
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.file = self.sock.makefile("r", encoding="utf-8"); self.events = []; self.replies = []
        self.cond = threading.Condition(); threading.Thread(target=self.read, daemon=True).start()
        self.send(token or line[2])
    def read(self):
        try:
            for line in self.file:
                if 'QUICKACK' in os.environ: self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_QUICKACK, 1)
                now = time.time(); value = json.loads(line)
                with self.cond:
                    (self.replies if "reply" in value else self.events).append((now, value)); self.cond.notify_all()
        except (OSError, ValueError): pass
        with self.cond: self.events.append((time.time(), {"event": "closed"})); self.cond.notify_all()
    def send(self, word): self.sock.sendall((word + "\n").encode())
    def ask(self, word, timeout=20):
        with self.cond: n = len(self.replies)
        t = time.perf_counter(); self.send(word)
        with self.cond:
            assert self.cond.wait_for(lambda: len(self.replies) > n, timeout), f"no reply to {word}"
        return (time.perf_counter() - t) * 1000, self.replies[n][1]
    def wait(self, test, timeout=60):
        with self.cond:
            assert self.cond.wait_for(lambda: any(test(v) for _, v in self.events), timeout), f"timeout; last {self.events[-3:]}"
            return next(v for _, v in self.events if test(v))
    def end(self, who): return self.wait(lambda v: v["event"] == "end" and v["from"] == who)
    def text(self, who): return "".join(v["text"] for _, v in self.events if v["event"] == "output" and v["from"] == who)
    def pid(self, word): return int(self.ask(word)[1]["value"].split()[1])
    def pings(self, until):
        got = []
        while not until(len(got)): got.append(self.ask("ping")[0]); time.sleep(0.01)
        return got

def show(name, got):
    got = sorted(got); at = lambda q: got[min(len(got) - 1, int(len(got) * q))]
    print(f"  {name}: n={len(got)} p50={at(.5):.2f} p99={at(.99):.2f} max={got[-1]:.2f} ms", flush=True)

def ended(run, who): return any(v["event"] == "end" and v["from"] == who for _, v in run.events)

def delay():
    build = os.environ.get("BUILD", "roc scripts/build.roc game pong").split()
    run = Run(build=build, game=GAME)
    run.pings(lambda n: n >= 5); show("idle", run.pings(lambda n: n >= 200))
    run.ask("build"); got = run.pings(lambda n: ended(run, "build")); show("build runs", got)
    times = [t for t, v in run.events if v["event"] == "output"]; end = [t for t, v in run.events if v["event"] == "end"][0]
    print(f"  build output chunks at {[round(end - t, 2) for t in times]} s before its end: {run.end('build')}")
    print("  " + run.text("build").strip().replace("\n", "\n  "))
    print("  start", run.ask("start")[1]); run.wait(lambda v: v["event"] == "bridge open"); time.sleep(1)
    a = run.ask("pause")[1]["value"]; time.sleep(.3); b = run.ask("pause")[1]["value"]; run.ask("play")
    show("game runs", run.pings(lambda n: n >= 200)); c = run.ask("pause")[1]["value"]; run.ask("play")
    print(f"  steps: pause {a}, still {b} after 0.3 s, {c} after play")
    with run.cond: run.events = []
    run.ask("build"); show("game and build run", run.pings(lambda n: ended(run, "build")))
    print("  longest turn since last ping", run.ask("ping")[1]["value"], "us")
    print("  stop", run.ask("stop")[1], run.end("game")); print("  game said:", repr(run.text("game")[:300])); run.send("bye"); run.proc.wait(10)

def lines():
    run = Run(build=FAKE + ["lines", "200"]); run.ask("build"); run.end("build")
    late = [(t - float(s)) * 1000 for t, v in run.events if v["event"] == "output" for s in re.findall(r"T (\S+)", v["text"])]
    show("line delay", late); chunks = sum(v["event"] == "output" for _, v in run.events); print(f"  {len(late)} lines in {chunks} chunks"); run.send("bye")
    run = Run(build=FAKE + ["burst", "200000"]); t = time.time(); run.ask("build"); show("ping in a burst", run.pings(lambda n: ended(run, "build")))
    print(f"  burst of 200000 lines: {run.end('build')}, {run.text('build').count(chr(10))} lines in {time.time() - t:.2f} s"); run.send("bye")

def ends():
    for args in (["exit", "0"], ["exit", "3"], ["fault"]):
        run = Run(game=FAKE + args); run.ask("start"); print(f"  {args}: {run.end('game')} {run.text('game')!r}"); run.send("bye")
    run = Run(game=GAME); pid = run.pid("start"); run.wait(lambda v: v["event"] == "bridge open")
    if not WIN and not PREFIX:
        os.kill(pid, signal.SIGSEGV); print("  pong, SIGSEGV:", run.end("game"), repr(run.text("game")[-200:]))
    run.send("bye")
    run = Run(game=["no-such-program"]); print("  no program:", run.ask("start")[1]); run.send("bye")
    run = Run(token="wrong"); print("  wrong token:", run.wait(lambda v: v["event"] in ("refused", "closed"))); run.proc.kill()

def left(name, run, pids, t0):
    try: code = run.proc.wait(8)
    except subprocess.TimeoutExpired: code = "STILL RUNS"
    took = time.time() - t0; time.sleep(.5); still = [k for k, p in pids.items() if alive(p)]
    print(f"  {name}: runner {code} in {took:.2f} s, left over: {still or 'none'}", flush=True)
    for p in pids.values():
        try: os.kill(p, signal.SIGTERM)
        except OSError: pass
    if run.proc.poll() is None: run.proc.kill()

def cpu_seconds(run):
    if WIN:
        import ctypes; from ctypes import wintypes
        t = [wintypes.FILETIME() for _ in range(4)]
        ctypes.windll.kernel32.GetProcessTimes(wintypes.HANDLE(int(run.proc._handle)), *map(ctypes.byref, t))
        return sum((x.dwHighDateTime << 32 | x.dwLowDateTime) / 1e7 for x in t[2:])
    m, sec = subprocess.run(["ps", "-o", "time=" if sys.platform == "darwin" else "cputimes=", "-p", str(run.proc.pid)], capture_output=True, text=True).stdout.strip().rpartition(":")[::2]
    return (int(m) if m else 0) * 60 + float(sec)

def cpu():
    run = Run()
    for name in ("no game", "game plays", "game paused"):
        if name == "game plays": run.proc.kill(); run = Run(game=GAME); run.ask("start"); run.wait(lambda v: v["event"] == "bridge open")
        if name == "game paused": run.ask("pause")
        a = cpu_seconds(run); time.sleep(4); print(f"  {name}: {(cpu_seconds(run) - a) / 4 * 100:.0f}% of one core")
    run.send("bye"); run.proc.wait(10)

def orphans():  # a game that ends with its Driver, or with its stdin
    for mode in ("bridge", "eof"):
        run = Run(game=FAKE + [mode]); pid = run.pid("start"); time.sleep(.5)
        t0 = time.time(); run.proc.kill(); left(f"kill -9, game ends with its {mode}", run, {"game": pid}, t0)

def crashes():
    for _ in range(12):
        run = Run(build=FAKE + ["tree"], game=GAME, stderr=subprocess.DEVNULL)
        pids = {"build": run.pid("build"), "game": run.pid("start")}
        run.wait(lambda v: "KID" in v.get("text", "")); pids["build's child"] = int(re.search(r"KID (\d+)", run.text("build"))[1])
        run.wait(lambda v: v["event"] == "bridge open"); t0 = time.time(); run.send("crash"); left("crash", run, pids, t0)

def console(run, how):  # a helper joins the Runner's own console, so the test does not stop itself
    act = "k.GenerateConsoleCtrlEvent(0, 0)" if how != "close" else "ctypes.windll.user32.PostMessageW(k.GetConsoleWindow(), 0x10, 0, 0)"
    code = f"import ctypes, time; k = ctypes.windll.kernel32; k.FreeConsole(); print('attach', k.AttachConsole({run.proc.pid})); k.SetConsoleCtrlHandler(None, 1); print('sent', {act}); time.sleep(.2)"
    out = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True); print("   ", out.stdout.split(), out.stderr[-200:])

def stops():
    launches = {"binary": None}
    if "ROC_RUN" in os.environ: launches = {}; launches["roc run"] = ["roc", "spikes/runner/runner.roc"]
    for kind, launch in launches.items():
        ways = {"bye": lambda r: r.send("bye"), "client leaves": lambda r: (r.sock.shutdown(2), r.sock.close()), "crash": lambda r: r.send("crash"), "kill -9" if not WIN else "TerminateProcess": lambda r: r.proc.kill()}
        if WIN: ways["Ctrl+C"] = lambda r: console(r, "GenerateConsoleCtrlEvent"); ways["console closes"] = lambda r: console(r, "close")
        else:
            ways["SIGTERM"] = lambda r: r.proc.terminate()
            ways["Ctrl+C in a terminal"] = "ctrl-c"; ways["terminal closes"] = "close"
        for name, act in ways.items():
            extra = {"creationflags": subprocess.CREATE_NEW_CONSOLE} if WIN else {}; master = None
            if isinstance(act, str):
                import pty, fcntl, termios
                master, slave = pty.openpty()
                extra = dict(stdin=slave, stderr=slave, start_new_session=True, preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
            run = Run(build=FAKE + ["tree"], game=GAME, launch=launch, **extra)
            if master: os.close(slave)
            pids = {"build": run.pid("build"), "game": run.pid("start")}
            run.wait(lambda v: "KID" in v.get("text", "")); pids["build's child"] = int(re.search(r"KID (\d+)", run.text("build"))[1])
            run.wait(lambda v: v["event"] == "bridge open"); t0 = time.time()
            if act == "ctrl-c": os.write(master, b"\x03")
            elif act == "close": os.close(master)
            else: act(run)
            left(f"{kind}, {name}", run, pids, t0)

if __name__ == "__main__":
    for name in sys.argv[1:] or ["delay", "lines", "ends", "stops", "orphans", "cpu"]:
        print(f"== {name} (poll {POLL} ms, {sys.platform})", flush=True); globals()[name]()
