"""Does an action give the same zoo when another player does it?  One real game, one scripted guest.
Each action is done by the host with the calls the game's own tools make, and what the guest is told is kept. The host takes it back, the guest
sends the very same words, and the zoo must look as it did after the host's own action; then the guest takes it back.
  py roundtrip_test.py <save number> <mode> <expected zoo name> [only these words, comma separated] [<n> [old|off|marks|guest] [<frames>]: n changes of a fence in a row]
Same needs as realgame_test.py (token.txt). Nothing is saved: do not save the zoo when the game asks."""
import sys, time, os, re
from realgame_test import *
import realgame_test as R
D = os.path.join(HERE, "dev").replace("\\", "/") + "/"
BUILD = ("PLACE", "PARTS", "MOVE", "DELETE", "BLUEPRINT", "PATH", "DELCHUNK", "DELVOL", "OUTLINE", "TERRAIN", "CKPT", "STAMP", "BARRIER", "FENCEOP", "HANDLES", "CHUNKS", "LAKE", "LAKEOP", "PNAME", "RIDEOP")
class Player(Guest):
    def on(self, f):
        super().on(f)
        c, a = f.split("|")[0], f.split("|")
        if c == "MOVE" and getattr(self, "mine", None) == a[2:12]: self.mine = None; self.send("OK|MOVE|%s|SAME" % a[1]); return   # (its own move, told again: as the mod answers)
        if c in BUILD and c not in ("PLACE", "BLUEPRINT", "CKPT") or c in ("HPRINT", "LPRINT", "UNDO", "REDO"): self.send("OK|" + c)
    def built(self, n): return [x for x in self.got[n:] if x.split("|")[0] in BUILD]
SITE = [0, 0, 0]
def look():
    lua("MPZ.tLook={x=%s,y=%s,z=%s,r=24} return dofile('%st_look.lua')" % (*SITE, D), 20)
    t = open(os.path.join(GAME, "MPZoo", "look_out.txt"), encoding="utf8", errors="replace").read().split("\n")
    return dict(x.split("=", 1) for x in t if "=" in x)
def differ(a, b, slack=0.15):
    """the names of what is not the same, with an example"""
    r = []
    for k in a:
        if k == "cash": continue
        x, y = a[k].split(), b.get(k, "").split()
        if k == "ground" and len(x) == len(y):
            d = [(i, p, q) for i, (p, q) in enumerate(zip(x, y)) if p != q and ("." in (p, q) or abs(float(p) - float(q)) > slack)]
            if d: r.append("ground at %d of %d points, e.g. %s" % (len(d), len(x), d[:3]))
        elif x != y:
            d = sorted(set(x) ^ set(y)); r.append("%s: %d lines, e.g. %s" % (k, len(d), d[:4])) if d else r.append(k + ": as many kinds, not as many times")
    return r
def settled(want, sec=25):
    """the look, once it is as wanted or does not change any more"""
    t = time.time(); x = look()
    while time.time() - t < sec and (want is None or differ(want, x)): time.sleep(2); x = look()
    return x
def act(setup, var, file, n):
    if file: r = lua("%s return dofile('%s%s')" % (setup, D, file), 6)
    else: r = lua(setup + " return 'ok'", 6)
    if r.startswith(("LUA ERROR", "NO ")): return r
    if var:
        ok = until(lambda: not val("MPZ." + var, 3).startswith(("running", "started", "step", "nil", "NO REPLY")), 90, 1)
        r = val("MPZ." + var)
        if not ok or r.startswith(("REFUSED", "ERROR", "refused", "error")): return "not done here: " + r
    last = len(G.got); t = time.time(); q = t
    while time.time() - t < 40 and (time.time() - q < 5 or not G.built(n) and time.time() - t < 15):
        time.sleep(0.5)
        if len(G.built(last)): last = len(G.got); q = time.time()
    return ""
NEXT = [950000]
def theirs(n):
    """the guest names a part of the host by the host's number, and was told of it by its own"""
    return val("(function() local k=MPZ.Link.Guests()[1] for t,m in pairs(MPZ.Coop.IdsOf(k)) do if m==%s then return t end end return %s end)()" % (n, n))
def fresh(m):
    m = re.sub(r"^(MOVE\|)(\d+)", lambda x: x.group(1) + theirs(x.group(2)), m)
    if m.startswith("DELETE|"): m = re.sub(r"(\d+)(~)", lambda x: theirs(x.group(1)) + x.group(2), m)
    m = re.sub("(MOVE\x1d)(\\d+)", lambda x: x.group(1) + theirs(x.group(2)), m)
    def one(x): NEXT[0] += 1; return x.group(1) + str(NEXT[0])
    if m.startswith("PLACE|"): return re.sub(r"^(PLACE\|)\d+", one, m)
    return re.sub("(PLACE\x1d)\\d+", one, m)
def tell(m, sec=60):
    n = len(G.got); c = m.split("|")[0]; G.mine = m.split("|")[2:12] if c == "MOVE" else None; G.send(m)
    if c == "CKPT": time.sleep(1); return "OK"
    until(lambda: any(x.startswith(("OK|" + c, "REFUSED|" + c, "ERROR|" + c)) for x in G.got[n:]), sec, 0.3)
    r = [x for x in G.got[n:] if x.startswith(("OK|" + c, "REFUSED|" + c, "ERROR|" + c))]
    return r[0] if r else "no answer"
def step(name, setup, var, file, keep=False):
    if ONLY and not any(w in name for w in ONLY): return
    say("---", name); n, z = len(G.got), G.zoos; f0 = look()
    r = act(setup, var, file, n)
    if r: check(name + ": done by the host", False, r); return
    m = G.built(n); check(name + ": told to the guest", m and G.zoos == z, [x[:160] for x in m] or [x[:120] for x in G.got[n:]][:6])
    if G.zoos != z or any(x.startswith("RESYNC|BEGIN") for x in G.got[n:]): check(name + ": without sending the whole zoo", False); until(lambda: G.zoos > z and not G.busy, 120); return
    if not m: return
    f1 = settled(None, 0); say("   it changed:", differ(f0, f1), "money", f0.get("cash"), "->", f1.get("cash"))
    if not differ(f0, f1): say("   NOTE nothing this test looks at has changed")
    n2 = len(G.got); lua("api.undo.Undo() return 'ok'"); time.sleep(3)
    fb = settled(f0); check(name + ": the host takes it back", not differ(f0, fb), differ(f0, fb))
    u = [x for x in G.got[n2:] if x.startswith("UNDO|")]
    bad = []
    for x in m:
        a = tell(fresh(x))
        if not a.startswith("OK"): bad.append(x[:80] + " => " + a[:160])
    check(name + ": accepted from the guest", not bad, bad); time.sleep(2)
    f2 = settled(f1); check(name + ": the same zoo as when the host did it", not differ(f1, f2), differ(f1, f2))
    if u and not bad:
        a = tell(u[-1]); f3 = settled(f0); check(name + ": the guest takes it back", a.startswith("OK") and not differ(f0, f3), [a[:120]] + differ(f0, f3))
    if G.zoos != z: check(name + ": no reload afterwards", False); until(lambda: not G.busy, 60)
    if keep:
        r = act(setup, var, file, len(G.got)); say("   done again and kept", r)
def ground(x, z): return float(val("(function() local V=require('Vector3') local _,d=api.world.GetWorldAPIs().voxelterrain:RayCastAll(V:new(%s,500,%s),V:new(0,-1,0),1000) return 500-tonumber(tostring(d)) end)()" % (x, z)))
def flat(x, z):
    """height of a flat free place, or None"""
    r = val("(function() local V=require('Vector3') local vt=api.world.GetWorldAPIs().voxelterrain local a,b=1e9,-1e9 for i=-4,4 do for j=-4,4 do local ok,id,d=pcall(function() return vt:RayCastAll(V:new(%s+i*6,500,%s+j*6),V:new(0,-1,0),1000) end) if not ok or not id then return 'none' end local h=500-tonumber(tostring(d)) a=math.min(a,h) b=math.max(b,h) end end return a..' '..b end)()" % (x, z)).split()
    try: return float(r[0]) if float(r[1]) - float(r[0]) < 0.6 else None
    except (ValueError, IndexError): return None
def fence(x, y, z, s):
    P = [(x - s, z - s), (x + s, z - s), (x + s, z + s), (x - s, z + s)]; V = [(1, 0), (0, 1), (-1, 0), (0, -1)]
    posts = "~".join("tnEntityID=i-%d;nWorldHeight=n%s;sBoundaryType=sBrick_Red;vDir=v%d,0,%d;vPos=v%s,%s,%s" % (i + 1, y + 2, V[i][0], V[i][1], p[0], y, p[1]) for i, p in enumerate(P))
    pan = []
    for i in range(4):
        a, b = P[i], P[(i + 1) % 4]
        pan.append("tnEntityID=i-%d;bHabitatWall=b1;nBoundaryExtraFlags=i0;nHeightAngleEnd=n0;nHeightAngleStart=n0;nMaxDurability=n100;nDurability=n100;nPanelMode=i0;nRandomUVLengthOffset=n1.5;nSmoothness=n1;nWindowCutDistFromBase=n0.35;nWindowCutDistFromTop=n0.35;nWorldHeightEnd=n%s;nWorldHeightStart=n%s;sBoundaryType=sBrick_Red;vBasePosEnd=v%s,%s,%s;vBasePosStart=v%s,%s,%s;vDirEnd=v%d,0,%d;vDirStart=v%d,0,%d;idoStartControlPost=i-%d;idoEndControlPost=i-%d"
            % (i + 11, y + 2, y + 2, b[0], y, b[1], a[0], y, a[1], V[i][0], V[i][1], V[i][0], V[i][1], i + 1, (i + 1) % 4 + 1))
    return "BARRIER|%s|%s||" % (posts, "~".join(pan))
def main(n, mode, zoo):
    global G
    row = [x for x in lua(SAVES, 10).split(" ## ") if x.startswith("%s |" % n)]
    if not row or zoo.lower() not in row[0].lower(): say("save", n, "is not", zoo, row); return
    say("autosave suspended:", lua("MPZ.cTestSave=api.save.CreateSaveSuspensionControl() MPZ.cTestSave:SuspendAutosave(api.player.GetGameOwner(), nil, 'wait') return 'ok'"))
    lua("MPZ.Lobby.Host(%s, nil, '%s') MPZ.Link.sPassword='' return 'ok'" % (n, mode), 10)
    if not until(lambda: val("MPZ.Link.sRole") == "host", 20): say("no lobby"); return
    G = Player("Robot One", "robot1", 8); G.start(); time.sleep(3); G.send("LOBBY|READY|1"); time.sleep(2); ui("start")
    check("the zoo loads", until(lambda: G.zoos > 0 and not G.busy, 400, 3)); until(lambda: G.list, 40); time.sleep(8)
    parts = [x.split(",") for x in G.list.partition("|")[2].split(";") if x.count(",") == 4]
    names = G.list.partition("|")[0].split(";")
    P = [(float(p[2]), float(p[4])) for p in parts]; say(len(P), "parts in the zoo")
    if not P: P = [(0, 0)]
    cx, cz = sorted(p[0] for p in P)[len(P) // 2], sorted(p[1] for p in P)[len(P) // 2]
    C = [(cx + i * 30, cz + j * 30) for i in range(-9, 10) for j in range(-9, 10)]
    C = [c for c in C if min((c[0] - p[0]) ** 2 + (c[1] - p[1]) ** 2 for p in P) > 42 ** 2]; C.sort(key=lambda c: (c[0] - cx) ** 2 + (c[1] - cz) ** 2)
    say(len(C), "free places to look at")
    item = next((names[int(p[1]) - 1] for p in parts if re.search("Rock|ROCK|Plant|PL_", names[int(p[1]) - 1])), "Plant_Candelabra_Aloe_Large_01")
    for x, z in C[:120]:
        y = flat(x, z)
        if y is None: continue
        SITE[:] = [x, y, z]
        lua("MPZ.nLanPart=nil MPZ.tLan={sOp='PLACE',sName='%s',x=%s,y=%s,z=%s} return dofile('%st_lan1.lua')" % (item, x, y, z, D), 6); time.sleep(4)
        if val("MPZ.nLanPart and api.world.GetWorldAPIs().placement:GetPartResourceName(MPZ.nLanPart) or 'no'") != "no":
            lua("api.undo.Undo() return 'ok'"); time.sleep(3); break
    else: say("no free flat place found"); return
    x, y, z = SITE; say("building at", SITE, "with", item)
    lan = lambda op, dx=0: "MPZ.tLan={sOp='%s',sName='%s',x=%s,y=%s,z=%s}" % (op, item, x + dx, y, z - 18)
    step("object placed", lan("PLACE"), None, "t_lan1.lua", True)
    step("object moved", lan("MOVE", 4), None, "t_lan1.lua")
    step("object deleted", lan("DELETE"), None, "t_lan1.lua")
    step("three objects at once", "MPZ.tGroup={sOp='PLACE',sName='%s',n=3,x=%s,y=%s,z=%s}" % (item, x - 14, y, z - 18), "sGroup", "t_group.lua")
    msg = open(os.path.join(HERE, "dev", "t_path_msg.txt")).read().strip()
    step("path laid", "MPZ.tPath={sMsg=[[%s]],x0=%s,z0=%s,x1=%s,z1=%s,nAct=1}" % (msg, x - 14, z, x + 14, z), "sPath", "t_path2.lua", True)
    step("path widened by its end", "MPZ.tHand={sType='Expand',x=%s,y=%s,z=%s,mx=4}" % (x + 13.4, y + 4, z), "sHand", "t_hand.lua")
    step("piece of path erased", "MPZ.tHand={sType='DeletePaths',tPts={{%s,%s,%s},{%s,%s,%s}},nRadius=1,nHeight=3}" % (x, y + .1, z, x + 1, y + .1, z), "sHand", "t_hand.lua")
    step("ground raised", "MPZ.tTer={x=%s,y=%s,z=%s,nRadius=5,nStrength=0.5}" % (x + 16, y, z + 16), "sTerState", "t_ter.lua")
    step("ground stroke", "MPZ.tStroke={x=%s,y=%s,z=%s,n=6,nStep=1.5,nRadius=5,nStrength=0.6}" % (x - 18, y, z + 16), "sStroke", "t_stroke.lua")
    step("ground stamp", "MPZ.tStamp={sKind='shape',sId='cube',x=%s,y=%s,z=%s}" % (x, y, z + 16), "sStamp", "t_stamp.lua")
    step("staff building", "MPZ.tFac={sName='fac_staff_keepershut_large',x=%s,y=%s,z=%s}" % (x, y, z + 14), "sFac", "t_fac.lua")
    step("hollow dug", "MPZ.tStroke={x=%s,y=%s,z=%s,n=5,nStep=1.0,nRadius=7,nStrength=-0.7}" % (x + 10, y, z - 14), "sStroke", "t_stroke.lua", True)
    step("water filled in", "MPZ.tWater={sDo='add',x=%s,y=%s,z=%s}" % (x + 12, y - 1, z - 14), "sWater", "t_water.lua")
    step("fence closed", "MPZ.Coop.LocalBarrier('%s')" % fence(x - 6, y, z + 14, 6), None, None, True)
    gate = "MPZ.tGate={sDo='%s',x=%s,y=%s,z=%s,fx=1,fz=0}"
    step("fence gate", gate % ("gate", x - 6, y, z + 8), "sGate", "t_gate.lua", True)
    # a fence as the tool draws it: post after post, closed on the first one, then changed
    fx, fz, S = x - 16, z + 8, 10
    Q = [(fx - S / 2, fz - S / 2), (fx + S / 2, fz - S / 2), (fx + S / 2, fz + S / 2), (fx - S / 2, fz + S / 2)]
    def fen(do, i=0, more=""): a, b = Q[i], Q[(i + 1) % 4]; return "MPZ.tFence={sDo='%s',x0=%s,z0=%s,x1=%s,z1=%s,y=%s%s}" % (do, a[0], a[1], b[0], b[1], y, more)
    step("drawn: first post", fen("post"), "sFence", "t_fence.lua", True)
    for i, w in enumerate(("first panel", "second panel", "third panel", "closing panel")): step("drawn: " + w, fen("panel", i), "sFence", "t_fence.lua", True)
    say("   habitats:", val("(function() local W=api.world.GetWorldAPIs() local r={} for _,e in ipairs(W.habitat:GetHabitats() or {}) do r[#r+1]=tostring(W.habitat:IsHabitatBoundaryComplete(e)) end return table.concat(r,' ') end)()"))
    step("drawn: gate", gate % ("gate", Q[0][0] + 5, y, Q[0][1]), "sGate", "t_gate.lua", True)
    step("drawn: panel raised", fen("raise", 1, ",nHigh=1"), "sFence", "t_fence.lua", True)
    step("drawn: panel of another material", fen("type", 2, ",sType='glass'"), "sFence", "t_fence.lua", True)
    step("drawn: panel curved", fen("curve", 2), "sFence", "t_fence.lua")
    if STRESS:   # the same changes over and over, while the mod reads the wear of the fences as often as it can
        n, how = int(STRESS[0]), STRESS[1] if len(STRESS) > 1 else "new"
        if len(STRESS) > 2: lua("MPZ.nSettle=%d return 'ok'" % int(STRESS[2]))   # frames between the preview and the commit
        if how in ("off", "marks"): lua("MPZ.bMarks=true return 'ok'")
        if how == "off":   # the session of the mod stops and stays stopped: none of its hooks is left on the game
            lua("MPZ.Link.bHold=true MPZ.Link.StopSession('test without the mod') return 'ok'"); time.sleep(8)
            check("the mod's session stays off", val("MPZ.bSession") == "false")
        else: lua("MPZ.FenceSync.nPeriod=0 " + ("MPZ.FenceSync.Still=function() return true end " if how == "old" else "") + "return 'ok'")
        if how == "guest":   # the changes come from the other player: made by the mod itself, one after the other, with undo between them
            M = []
            for do, side, more in (("curve", 1, ""), ("type", 2, ",sType='glass'"), ("raise", 1, ",nHigh=0.5"), ("type", 2, ",sType='Brick_Red'"), ("raise", 1, ",nHigh=-0.5")):
                k = len(G.got); act(fen(do, side, more), "sFence", "t_fence.lua", k); M += [x for x in G.built(k) if x.startswith("BARRIER|")]
            say(len(M), "changes to repeat"); bad = 0; up = True
            for i in range(n):
                a = tell(M[i % len(M)], 20); bad += not a.startswith("OK")
                if i % 3 == 0: lua("api.undo.Undo() return 'ok'"); time.sleep(0.1 * (i % 7))
                up = a != "no answer" or any(val("'up'") == "up" for _ in range(5))
                if not up or i % 50 == 0: say("change", i, a[:80], "game answers:", up)
                if not up: break
            check("the guest's changes are all made", not bad, bad); n = 0
        for i in range(n):
            do, more = (("curve", ""), ("type", ",sType='glass'"), ("raise", ",nHigh=0.5"), ("type", ",sType='Brick_Red'"), ("raise", ",nHigh=-0.5"))[i % 5]
            lua("%s return dofile('%st_fence.lua')" % (fen(do, 2 if i % 2 else 1, more + ",nHold=%d" % (i % 4 * 15)), D), 6)
            until(lambda: val("MPZ.sFence", 3) not in ("running", "NO REPLY"), 20, 0.2); r = val("MPZ.sFence", 3)
            if i % 3 == 0: lua("api.undo.Undo() return 'ok'"); time.sleep(0.6)
            if i % 6 == 0: lua("api.undo.Redo() return 'ok'"); time.sleep(0.6)
            up = any(val("'up'") == "up" for _ in range(5))
            if not up or i % 20 == 0: say("change", i, do, r or "done", "game answers:", up)
            if not up: break
        check("the game holds these changes of a fence (%s)" % how, up)
    step("drawn: panel of another colour", fen("colour", 1), "sFence", "t_fence.lua", True)
    step("drawn: post moved", fen("movepost", 2), "sFence", "t_fence.lua", True)
    step("drawn: panel deleted", fen("delete", 3), "sFence", "t_fence.lua")
    step("fence pillar", gate % ("pillar", x - 6, y, z + 14), "sGate", "t_gate.lua")
    bp = "MPZ.tBp={sPath='/run/Blueprints/Habitats/HAB_Afri_SemiAqua_M.blueprint',x=%s,z=%s,fx=1,fz=0}" % (x + 60, z)
    SITE[0] = x + 60
    step("blueprint placed", bp, "sBp", "t_bp2.lua", True)
    step("blueprint net over it", gate % ("roof", x + 60, y, z), "sGate", "t_gate.lua", True)
    step("blueprint net removed", gate % ("noroof", x + 60, y, z), "sGate", "t_gate.lua")
    SITE[0] = x
    check("the game still answers", val("'up'") == "up"); check("the zoo was never sent again", G.zoos == 1, G.zoos)
    say("RESULT %d / %d" % (sum(RES), len(RES)))
    for i, l in enumerate(open(os.path.join(HERE, "logs", "guests.log"), encoding="utf8").read().split("RESULT")[-2].split("\n")):
        if " FAIL " in l: print("   ", l[:400])
    G.send("BYE|left"); time.sleep(1); G.stop = True
if __name__ == "__main__":
    ONLY = [w.strip() for w in sys.argv[4].split(",")] if len(sys.argv) > 4 else []
    STRESS = sys.argv[5:]
    main(sys.argv[1], sys.argv[2], sys.argv[3])
