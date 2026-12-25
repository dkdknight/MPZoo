"""Two PCs: the track of a ride built, closed, cut, extended, moved and removed by each player, with undo and redo: the same pieces in
the other game each time, and the zoo never sent again.      python rides3_test.py"""
import sys, time
from tlib import *
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print('%s %-66s %s' % ('PASS' if cond else 'FAIL', name, info), flush=True)
    if not cond and not (alive(1) and alive(2)): print('     a game stopped: PC1 %s, PC2 %s' % (alive(1), alive(2))); print('%d / %d reussis' % (ok, n)); sys.exit(1)
    if not cond: settled()
def settled():   # (what failed has the zoo sent again: nothing is built before both games are back in it. A game that was still loading stopped)
    time.sleep(3); t0, k = time.time(), 0
    while time.time() - t0 < 150 and k < 3:
        k = k + 1 if all('session=true' in str(val(p, 'MPZ.Link.State()')) for p in (1, 2)) else 0
        time.sleep(1.5)
def both(c, t=5): return val(1, c, t), val(2, c, t)
PRINT = "(function() local r={} for _,n in pairs(api.world.GetWorldAPIs().rides:GetAllRides() or {}) do local h=api.track.GetTrackHolder(n) r[#r+1]=tostring(MPZ.SetSync.RideKey(n))..' '..api.track.GetRideType(h)..' '..MPZ.TrackMsg.Print(h)..' free='..#(api.track.GetFreeEnds(h) or {}) for _,e in pairs(api.world.GetWorldAPIs().rides:GetStationsForRide(n) or {}) do r[#r]=r[#r]..' ['..MPZ.TrackMsg.Gates(e)..']' end end table.sort(r) return #r..': '..table.concat(r,' / ') end)()"
def same(name, old, sec=14, bEditor=None):   # (bEditor: that game shows the next piece already; what counts is said by the prints the games send each other)
    t0 = time.time(); a = b = ''
    while time.time() - t0 < sec:
        a, b = both(PRINT)
        if bEditor and [a, b][2 - bEditor] != old: time.sleep(2); a = b = [a, b][2 - bEditor]; break
        if a == b and a != old: break
        time.sleep(0.7)
    check(name, a == b and a != old, '%.1f s  %s%s' % (time.time() - t0, a[:150], '' if a == b else '  |  ' + b[:150])); return a
def do(pc, s, sec=20):
    lua(pc, "MPZ.tTrackDo={%s} return dofile('%st_track.lua')" % (s, D), 4); t0 = time.time(); r = ''
    while time.time() - t0 < sec:
        time.sleep(0.8); r = val(pc, 'tostring(MPZ.sTrack)')
        if r != 'running': return r
    return r
def gate(pc, s, sType, dx=0, dz=0, sec=20, gap=40):
    lua(pc, "MPZ.tGateDo={s='%s',sType='%s',nGap=%d,dx=%g,dz=%g} return dofile('%st_gate.lua')" % (s, sType, gap, dx, dz, D), 4); t0 = time.time(); r = ''
    while time.time() - t0 < sec:
        time.sleep(0.8); r = val(pc, 'tostring(MPZ.sGate)')
        if r != 'running': return r
    return r
def undo(pc, s):
    for _ in range(10):
        r = lua(pc, "if api.undo.IsBusy() then return 'busy' end if not api.undo.Can%s() then return 'nothing' end local ok,e=pcall(api.undo.%s) return tostring(ok)" % (s, s), 6)[0]
        if r != 'busy': return r
        time.sleep(0.5)
def ed(pc, s): return lua(pc, "MPZ.tEd={s='%s'} return dofile('%st_editor.lua')" % (s, D), 5)[0]
def state(pc, want, sec=12):
    t0 = time.time(); r = ''
    while time.time() - t0 < sec:
        r = ed(pc, 'state')
        if r.startswith(want): break
        time.sleep(0.6)
    return r
def built(pc):
    ed(pc, 'build'); t0 = time.time(); r = ''
    while time.time() - t0 < 20:
        time.sleep(0.7); r = val(pc, 'tostring(MPZ.sEd)')
        if r != 'running': break
    return r
WAY = "(function() local r={} for _,n in pairs(api.world.GetWorldAPIs().rides:GetAllRides() or {}) do r[#r+1]=MPZ.TrackMsg.Way(n) end return table.concat(r,' ') end)()"
def close(a, b):
    try: return a != '' and all(abs(float(x) - float(y)) < 0.02 for x, y in zip(a.split(','), b.split(',')))
    except ValueError: return False
def build(pc, loop):
    for x, z in ((-420, -250), (-420, -400), (330, -250), (250, -420)):
        lua(pc, "MPZ.tRide={sType='Steam_Train',x=%d,z=%d,bLoop=%s} return dofile('%st_ride.lua')" % (x, z, loop, D), 4)
        for _ in range(40):
            time.sleep(0.8); r = val(pc, 'tostring(MPZ.sRide)')
            if r != 'running': break
        if r.startswith('DONE'): break
    return r
s0 = val(2, 'MPZ.Link.nSyncs'); e0 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
u = both(PRINT)[0]; none = u
for pc in (1, 2):
    who = 'PC%d' % pc
    r = build(pc, 'false'); check('%s places a station' % who, r.startswith('DONE'), r[:160]); u = same('... the same ride in both games', u); st = u
    r = gate(pc, 'N', 'Entrance', 5, 3); check('%s gives it a way in' % who, r.startswith('DONE'), r[:160]); u = same('... the same way in', u)
    r = gate(3 - pc, 'N', 'Exit', 5, -3); check('the other player a way out', r.startswith('DONE'), r[:160]); u = same('... the same way out', u)
    r = gate(pc, 'M', 'Entrance', 5, 0); check('%s moves the way in' % who, r.startswith('DONE'), r[:160]); u = same('... moved in both games', u)
    r = gate(pc, 'D', 'Exit'); check('%s deletes the way out' % who, r.startswith('DONE'), r[:160]); u = same('... deleted in both games', u); st = u
    r = gate(pc, 'T', 'Entrance', 5, 3, gap=40 if pc == 1 else 3); check('%s moves the way in with the tool, in two changes' % who, r.startswith('DONE'), r[:160]); u = same('... moved in both games', u); time.sleep(1.5)
    undo(pc, 'Undo'); u = same('... one undo takes both back', u); check('... as before it', u == st, u[:120])
    undo(pc, 'Redo'); u = same('... done again', u); st = u
    r = do(pc, "s='extend',n=4"); check('%s makes the station longer' % who, r.startswith('DONE'), r[:160]); u = same('... the same track', u); undo(pc, 'Undo'); u = same('... undone', u)
    r = do(pc, "s='add'"); check('%s adds a piece' % who, r.startswith('DONE'), r[:160]); u = same('... the same track', u); one = u
    undo(pc, 'Undo'); u = same('... undone', u); check('... as before it', u == st, u[:120])
    undo(pc, 'Redo'); u = same('... done again', u); check('... as after it', u == one, u[:120])
    r = do(pc, "s='add',nUndo=2"); check('%s adds a piece and takes it back at once' % who, r.startswith('DONE'), r[:160]); time.sleep(4); r = both(PRINT); check('... as before it in both games', r[0] == r[1] == one, r)
    r = do(pc, "s='move',x=6,z=-5"); check('%s moves the ride' % who, r.startswith('DONE'), r[:160]); u = same('... the same place', u)
    r = do(pc, "s='remove'"); check('%s removes the ride' % who, r.startswith('DONE'), r[:160]); u = same('... removed in both games', u); check('... nothing left of it', u == none, u[:120])
    # the track editor of the game, open on the ride
    r = build(pc, 'false'); u = same('%s: another station' % who, u); check('... placed', r.startswith('DONE'), r[:160])
    ed(pc, 'open'); r = state(pc, 'open preview=true'); check('... its track editor open, the next piece shown', r.startswith('open preview=true'), r); print('     in the other game: ' + both(PRINT)[2 - pc][:120], flush=True)
    for i in (1, 2):
        r = built(pc); check('... piece %d built with the editor' % i, r.startswith('DONE'), r[:160]); u = same('... the same track', u, bEditor=pc)
    r = do(3 - pc, "s='add'"); check('... a piece added by the other player meanwhile', r.startswith('DONE'), r[:160]); u = same('... the same track', u)
    r = state(pc, 'closed'); check('... the editor left it', r.startswith('closed'), r)
    ed(pc, 'open'); r = state(pc, 'open preview=true'); check('... opened again', r.startswith('open'), r)
    undo(3 - pc, 'Undo'); u = same('... undone by the other player', u); check('... both games hold', alive(1) and alive(2)); ed(pc, 'close'); state(pc, 'closed')
    r = do(pc, "s='select',x=8,z=-6,a=0.5"); check('%s moves and turns the ride with a selection' % who, r.startswith('DONE'), r[:160]); u = same('... the same place', u); w = both(WAY); check('... turned the same way', close(*w), w)
    r = do(pc, "s='demolish'"); check('%s demolishes the ride with the brush' % who, r.startswith('DONE'), r[:160]); u = same('... removed in both games', u); check('... nothing left of it', u == none, u[:120])
    r = build(pc, 'true'); check('%s builds a closed track' % who, r.startswith('DONE'), r[:160]); u = same('... the same closed track', u)
    r = do(3 - pc, "s='del',i=4"); check('... a piece of it removed by the other player', r.startswith('DONE'), r[:160]); u = same('... the same track', u)
    r = do(pc, "s='remove'"); check('... then the ride', r.startswith('DONE'), r[:160]); u = same('... removed in both games', u)
time.sleep(4); e1 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
s1 = val(2, 'MPZ.Link.nSyncs'); check('the zoo was not sent again', s0 == s1, (s0, s1)); check('no error, nothing refused, the games hold', e0 == e1 and alive(1) and alive(2), (e0, e1))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
