"""Needs MPZoo\\token.txt (any text) before the game starts: it opens the mod's console. Delete it afterwards.
Real-game check of MPZoo on one PC: a console client and scripted guests (stdlib only).
  py realgame_test.py lua "<code>" [wait]     run Lua in the game, print the answer
  py realgame_test.py luafile <file> [wait]   the same from a file
  py realgame_test.py wait [seconds]          wait until the game answers
  py realgame_test.py saves                   list saves: number, zoo, save name, date, mode
  py realgame_test.py quick <n> <mode> <expected zoo name>   the short check; guests stay until finished, everything goes to guests.log"""
import socket, struct, sys, time, os, re, threading
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME = os.environ.get("PZ2") or r"G:\SteamLibrary\steamapps\common\Planet Zoo 2"   # the game's folder
VER = re.search(r'"([^"]+)"', open(os.path.join(GAME, "MPZoo", "version.lua")).read()).group(1)
try: sys.stdout.reconfigure(errors="replace")
except Exception: pass
os.makedirs(os.path.join(HERE, "logs"), exist_ok=True); LOG = open(os.path.join(HERE, "logs", "guests.log"), "a", encoding="utf8")
T0 = time.time()
def say(*a):
    s = "%6.1f " % (time.time() - T0) + " ".join(str(x) for x in a)
    print(s, flush=True); LOG.write(s + "\n"); LOG.flush()
def frame(b): return struct.pack("<I", len(b)) + b
def lua(code, wait=6):
    tok = open(os.path.join(GAME, "MPZoo", "token.txt")).read().strip()
    try: s = socket.create_connection(("127.0.0.1", 47801), timeout=4)
    except OSError as e: return "NO GAME " + str(e)
    try:
        s.sendall(frame((tok + "\n" + code).encode("utf8"))); s.settimeout(0.25); t = time.time(); d = b""
        while time.time() - t < wait:
            try:
                c = s.recv(65536)
                if not c: break
                d += c
            except socket.timeout: pass
            m = re.findall(rb"cmd\.lua -> (\w+) : ([^\n]*)\n", d)
            if m: return ("" if m[-1][0] == b"true" else "LUA ERROR ") + m[-1][1].decode("utf8", "replace").strip()
            m = re.search(rb"cmd\.lua compile error[^\n]*", d)
            if m: return m.group().decode("utf8", "replace")
    except OSError as e: return "NO REPLY " + str(e)
    finally: s.close()
    return "NO REPLY"
def val(x, wait=6): return lua("return tostring(%s)" % x, wait)
def ui(*a): return lua("MPZ.Lobby.OnUi(%s) return 'ok'" % '..'.join(['"%s"' % x if i == 0 else '"\\31%s"' % x for i, x in enumerate(a)]))
SAVES = """local t={} for _,s in ipairs(MPZ.Lobby.Saves()) do t[#t+1]=s.i..' | '..s.park..' | '..s.save..' | '..tostring(s.date)..' | '..s.mode..' | auto='..tostring(s.auto) end return table.concat(t,' ## ')"""

class Guest(threading.Thread):
    """answers like a player's game would, and keeps what it receives"""
    def __init__(self, name, uid, load=8):
        super().__init__(daemon=True); self.name_, self.uid, self.load = name, uid, load
        self.got, self.parts, self.zoos, self.busy, self.up, self.players, self.answers, self.next, self.list = [], 0, 0, 0, False, "", {}, 900000, ""
        self.stop = False; self.data = b""; self.connect()
    def connect(self):
        self.s = socket.create_connection(("127.0.0.1", 47800), timeout=10); self.s.settimeout(0.05); self.buf = b""; self.lock = threading.Lock(); self.up = True
        size = os.path.getsize(os.path.join(GAME, "PlanetZoo2.exe"))
        self.send("HELLO|%s||%d|%s|%s|%d" % (VER, size, self.name_, self.uid, 1 if self.busy else 0)); self.send("LOBBY|NAME|" + self.name_)
    def send(self, x):
        LOG.write("%6.1f %s >> %s\n" % (time.time() - T0, self.name_, x[:300])); LOG.flush()
        self.raw(x.encode("utf8"))
    def raw(self, b):
        with self.lock: self.s.settimeout(20); self.s.sendall(frame(b)); self.s.settimeout(0.05)
    def cut(self):
        self.up = False
        try: self.s.close()
        except OSError: pass
    def run(self):
        ka = 0
        while not self.stop:
            if not self.up: time.sleep(0.1); continue
            try:
                if time.time() - ka > 3: ka = time.time(); self.raw(b"KA")
                if self.busy and time.time() > self.busy: self.busy = 0; self.send("RESYNC|DONE"); self.send("IDS|ASK")
                try: d = self.s.recv(1 << 18)
                except socket.timeout: continue
                if not d: raise OSError("closed by the game")
                self.buf += d
                while len(self.buf) >= 4:
                    n = struct.unpack("<I", self.buf[:4])[0]
                    if len(self.buf) < 4 + n: break
                    f, self.buf = self.buf[4:4 + n], self.buf[4 + n:]
                    if f[:1] == b"\1": self.parts += len(f) - 1; self.data += f[1:]
                    else: self.on(f.decode("utf8", "replace"))
            except OSError as e:
                if self.up and not self.stop: say(self.name_, "LOST THE CONNECTION:", e)
                self.up = False
    def on(self, f):
        a = f.split("|"); c = a[0]
        if c in ("KA", "ANIM", "SIM", "APOS", "RATING", "PONG"): self.answers[c] = self.answers.get(c, 0) + 1; return
        LOG.write("%6.1f %s << %s\n" % (time.time() - T0, self.name_, f[:300])); LOG.flush()
        self.got.append(f)
        if f.startswith("LOBBY|PLAYERS"): self.players = f
        elif f.startswith("RESYNC|BEGIN"): self.parts = 0; self.data = b""
        elif f.startswith("FILE|END"): self.zoos += 1; self.busy = time.time() + self.load; say(self.name_, "received the zoo:", self.parts, "bytes;", f)
        elif f.startswith("IDS|LIST"): self.list = f[9:]; self.send("IDS|SAME")
        elif c == "PLACE": self.next += 1; self.send("OK|PLACE|%s|%d" % (a[1], self.next))
        elif c == "REFUSED" or c == "ERROR" or c == "BYE": say(self.name_, "<<", f[:200])
    def give(self, zoo):
        """hands a zoo over to the host, as a player's game does after HANDOFF|GO"""
        self.raw(b"FILE|BEGIN|%d" % len(zoo))
        for i in range(0, len(zoo), 60000): self.raw(b"\1" + zoo[i:i + 60000])
        self.raw(b"FILE|END|%d|%d" % (len(zoo), len(zoo)))
    def have(self, start): return [x for x in self.got if x.startswith(start)]
def until(fn, sec, step=0.5):
    t = time.time()
    while time.time() - t < sec:
        if fn(): return True
        time.sleep(step)
    return bool(fn())
RES = []
def check(what, ok, more=""): RES.append(bool(ok)); say("PASS" if ok else "FAIL", what, str(more)[:700])
GUESTS = "(function() local t={} for _,p in ipairs(MPZ.Lobby.State().players or {}) do t[#t+1]=tostring(p.name)..':'..tostring(p.st) end return table.concat(t,', ') end)()"

def quick(n, mode, zoo):
    row = [x for x in lua(SAVES, 10).split(" ## ") if x.startswith("%s |" % n)]
    if not row or zoo.lower() not in row[0].lower(): say("save", n, "is not", zoo, row); return
    say("save:", row[0])
    # nothing may be written over the player's saves during the test
    say("autosave suspended:", lua("MPZ.cTestSave=api.save.CreateSaveSuspensionControl() MPZ.cTestSave:SuspendAutosave(api.player.GetGameOwner(), nil, 'wait') return 'ok'"))
    lua("MPZ.Lobby.Host(%s, nil, '%s') MPZ.Link.sPassword='' return 'ok'" % (n, mode), 10)
    check("the lobby opens", until(lambda: val("MPZ.Link.sRole") == "host", 15))
    A = Guest("Robot One", "robot1", 12); A.start(); time.sleep(3)
    B = Guest("Robot Two", "robot2", 25); B.start(); time.sleep(4)
    s = val(GUESTS); check("both names in the lobby list", "Robot One" in s and "Robot Two" in s, s)
    for g in (A, B): g.send("LOBBY|READY|1")
    time.sleep(2); ui("start"); t = time.time()
    check("the host's zoo loads", until(lambda: val("MPZ.bSession", 4) == "true" or A.zoos > 0, 400, 3), "%.0f s" % (time.time() - t))
    check("guest one receives the zoo", until(lambda: A.zoos > 0, 200)); check("guest two receives the zoo", until(lambda: B.zoos > 0, 120))
    s = val(GUESTS); check("the list says they are loading", s.count(":l") >= 1, s)
    say("guest two's connection drops while it loads, and it comes back"); z = B.zoos; B.cut(); time.sleep(2); B.connect(); time.sleep(5)
    check("no second zoo in the middle of the load", B.zoos == z)
    s = val(GUESTS); check("listed once, not twice", s.count("Robot Two") == 1, s)
    until(lambda: not A.busy and not B.busy, 60); B.send("RESYNC|ASK"); say("guest two finished and asks for the current zoo")
    until(lambda: B.zoos > z and not B.busy, 240); check("guest two gets the current zoo", B.zoos > z)
    time.sleep(12); s = val(GUESTS); check("both are in the zoo", s.count(":p") >= 2 and "Robot One:p" in s and "Robot Two:p" in s, s)
    say("lists the guests got:", A.players, "/", B.players)
    nm, _, ls = A.list.partition("|"); nm = nm.split(";")
    parts = [x.split(",") for x in ls.split(";") if x.count(",") == 4]; parts = [[x[0], nm[int(x[1]) - 1]] + x[2:] for x in parts]; say(len(parts), "parts in the host's list")
    if parts:
        p = next((x for x in parts if re.search("ROCK|Rock|BU_|Wall|SC_", x[1])), parts[len(parts) // 2]); x, y, z_ = (float(v) for v in p[2:5])
        zoosA, zoosB = A.zoos, B.zoos
        def place(g, k, dx): g.send("PLACE|%d|%s|%.3f|%.3f|%.3f|1|0|0|0|1|0|1" % (k, p[1], x + dx, y + 0.5, z_ + dx))
        say("placing copies of", p[1], "near", x, y, z_); place(A, 1, 3); time.sleep(5)
        check("a guest's part is accepted", A.have("OK|PLACE|1|"), [m for m in A.got if "PLACE|1" in m][:2]); check("and shown to the other guest", any(p[1] in m for m in B.have("PLACE|")), B.have("PLACE|")[:1])
        for i in range(10): place(A, 10 + i, 4 + i * .7); place(B, 30 + i, -4 - i * .7); time.sleep(.3)
        until(lambda: len(A.have("OK|PLACE|")) >= 11 and len(B.have("OK|PLACE|")) >= 10, 30)
        check("both build quickly at the same time", len(A.have("OK|PLACE|")) >= 11 and len(B.have("OK|PLACE|")) >= 10, "%d and %d accepted" % (len(A.have("OK|PLACE|")), len(B.have("OK|PLACE|"))))
        time.sleep(20); check("nobody had to load the zoo again", A.zoos == zoosA and B.zoos == zoosB, "%d %d" % (A.zoos - zoosA, B.zoos - zoosB))
    say("guest one leaves"); A.send("BYE|left"); time.sleep(1); A.stop = True; A.cut(); time.sleep(4)
    s = val(GUESTS); check("gone from the list", "Robot One" not in s and "Robot Two:p" in s, s)
    check("the game still answers", val("'up'") == "up")
    say("RESULT %d / %d. Guest two stays 60 s more." % (sum(RES), len(RES))); time.sleep(60); B.send("BYE|left"); time.sleep(1); B.stop = True
if __name__ == "__main__":
    c = sys.argv[1]
    if c == "lua": print(lua(sys.argv[2], float(sys.argv[3]) if len(sys.argv) > 3 else 8))
    elif c == "luafile": print(lua(open(sys.argv[2], encoding="utf8").read(), float(sys.argv[3]) if len(sys.argv) > 3 else 30))
    elif c == "wait": print("up" if until(lambda: val("'up'", 3) == "up", float(sys.argv[2]) if len(sys.argv) > 2 else 240, 3) else "the game does not answer")
    elif c == "saves": print(lua(SAVES, 15).replace(" ## ", "\n"))
    elif c == "quick": quick(sys.argv[2], sys.argv[3], " ".join(sys.argv[4:]))
