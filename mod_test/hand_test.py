"""A path that exists, changed with the game's path editing tools: an edge moved, an edge cut and pulled out, the end extended,
a stretch erased with the brush, its corners rounded with the brush and by hand. Each game finds the handles of its own path
under the sender's ray or brush; the paths must come out the same in both games, with undo and redo, without the zoo being
sent again. Then the safety net: the two games made different on purpose, the next change is noticed and the zoo is shared.
    python hand_test.py [pc that plays] [x] [z]"""
import sys, time
from tlib import *
from path2_test import path
def grid(pc, box, step=1.0):
    """rows of cells: '.' or (height, name of the covering). From 0.5 m up the rays stand 7 cm off the round numbers the tests
    build on: a ray on the very edge of a path hits in one game and misses in the other (their paths are 0.03 mm apart)"""
    if step >= 0.2: box = (box[0] + 0.07, box[1] + 0.07, box[2] + 0.07, box[3] + 0.07)
    r = lua(pc, "MPZ.tVp={x0=%s,z0=%s,x1=%s,z1=%s,nStep=%s,y=10} return dofile('%sq_vp.lua')" % (box[0], box[1], box[2], box[3], step, D), 8)[0]
    if '#' not in r: return r
    body, names = r.rsplit('#', 1); names = names.split(',')
    out = []
    for c in body.replace('/', ' ').split():
        if c == '.': out.append(None)
        else: h, n = c.split(':'); out.append((float(h), names[int(n) - 1]))
    return out
def differ(a, b):
    if not isinstance(a, list) or not isinstance(b, list) or len(a) != len(b): return -1
    return sum(1 for x, y in zip(a, b) if (x is None) != (y is None) or (x and (abs(x[0] - y[0]) > 0.15 or x[1] != y[1])))
def same(name, box, step=1.0, sec=30):
    t = time.time(); n = differ(grid(1, box, step), grid(2, box, step))
    while n != 0 and time.time() - t < sec: time.sleep(3); n = differ(grid(1, box, step), grid(2, box, step))
    return check(name, n == 0, '%d cell(s) differ' % n)
def hand(pc, t, sec=80):
    lua(pc, "MPZ.tHand={%s} return dofile('%st_hand.lua')" % (t, D), 4)
    r = ''
    for _ in range(sec // 2):
        time.sleep(2); r = val(pc, 'tostring(MPZ.sHand)')
        if r != 'running': break
    return r
def span(pc, x0, z0, x1, z1):
    """where the path starts and ends along a line of rays 0.1 m apart: (first, last) along x or along z"""
    n = int(round(max(abs(x1 - x0), abs(z1 - z0)) / 0.1))
    g = grid(pc, (x0, z0, x1, z1), 0.1)
    if not isinstance(g, list): return None
    on = [i for i, c in enumerate(g) if c]
    if not on: return None
    a, b = (x0, x1) if abs(x1 - x0) > abs(z1 - z0) else (z0, z1)
    return round(a + on[0] * 0.1, 2), round(a + on[-1] * 0.1, 2)
def style(pc): return lua(pc, "return MPZ.Coop.PathStyle()", 6)[0]
def colours(pc, x, z):
    """the whole style of the path under the middle of the painted stretch, as its outline says"""
    return lua(pc, """local v=api.world.GetWorldAPIs().volumes local V=require('Vector3') local _,id=v:Raycast(V:new(%s,6,%s),V:new(0,-1,0)) if not id then return 'nothing' end
local o=v:GetVolumeOutline(id) local s=MPZ.CoopSer.ser local function c(t) local r={} for k,x in pairs(t) do r[#r+1]=tostring(k)..'='..(type(x)=='table' and '{'..c(x)..'}' or type(x)=='userdata' and '?' or s(x)) end table.sort(r) return table.concat(r,',') end
return tostring(o.sOutlineType)..' '..c(o.tOutlineStyle)..' / '..c(o[1].tEdgeStyle)""".replace('\n', ' ') % (x - 7.93, z + 0.13), 6)[0]
def corners(pc, x, z):
    """the corners of the path at that place, with how round each is: a vertical ray does not see the rounding (its hits follow the straight outline)"""
    return lua(pc, """local v=api.world.GetWorldAPIs().volumes local V=require('Vector3') local _,id=v:Raycast(V:new(%s,6,%s),V:new(0,-1,0)) if not id then return 'nothing' end
local o,r=v:GetVolumeOutline(id),{} for _,p in ipairs(o) do r[#r+1]=string.format('%%.2f,%%.2f r%%.2f',p.vPos:GetX(),p.vPos:GetZ(),p.nRadius or 0) end table.sort(r) return table.concat(r,'  ')""".replace('\n', ' ') % (x, z), 6)[0]
def syncs(): return val(1, 'MPZ.Link.nSyncs'), val(2, 'MPZ.Link.nSyncs')
if __name__ == '__main__':
    a = sys.argv[1:]
    pc = int(a[0]) if a else 1
    x, z = (float(a[1]), float(a[2])) if len(a) > 2 else (180.0, -330.0)
    other = 3 - pc
    BOX = (x - 20, z - 6, x + 24, z + 6)
    s0 = syncs()
    r = path(pc, x - 15, z, x + 15, z, 1); print('     PC%d: %s' % (pc, r), flush=True)
    if not check('a path laid by PC%d' % pc, r.startswith('LAID'), r[:90]): sys.exit(1)
    time.sleep(6)
    g0 = grid(pc, BOX)
    check('the path is there', isinstance(g0, list) and sum(1 for c in g0 if c) > 40, str(g0)[:80] if not isinstance(g0, list) else '%d cells of path' % sum(1 for c in g0 if c))
    same('the path is the same in both games', BOX)
    ok0 = int(val(pc, 'MPZ.Coop.tStats.nPathSame or 0') or 0)
    # the path as it really is (its width is the player's setting, not the same on every PC)
    zs, xs = span(pc, x - 5.7, z - 6, x - 5.7, z + 6), span(pc, x - 20, z, x + 20, z)
    if not check('the edges of the path found', bool(zs and xs), '%s %s' % (zs, xs)): sys.exit(1)
    zlo, zhi, xlo, xhi = zs[0], zs[1], xs[0], xs[1]
    print('     the path: x %s to %s, z %s to %s' % (xlo, xhi, zlo, zhi), flush=True)
    # each: name, what the tool does, the box and the step of the grid that shows it
    OPS = (('an edge moved', "sType='SurfaceAndMoveEdge',x=%s,y=6,z=%s,mz=1.5" % (x - 5.7, zhi - 0.4), BOX, 1.0),
           ('an edge cut and pulled out', "sType='SurfaceAndSplitEdge',x=%s,y=6,z=%s,mz=-2" % (x + 4.3, zlo + 0.2), BOX, 0.5),
           ('the end extended', "sType='Expand',x=%s,y=6,z=%s,mx=4" % (xhi - 0.6, z), BOX, 1.0),
           ('a stretch erased with the brush', "sType='DeletePaths',tPts={{%s,2.2,%s},{%s,2.2,%s}},nRadius=1,nHeight=3" % (x + 9, z, x + 10, z), BOX, 1.0),
           ('a corner rounded with the brush', "sType='RoundingPresets',tPts={{%s,2.2,%s}},nRadius=1.2,nHeight=3,tVC={RoundingRadius=1.5}" % (xlo + 0.2, zlo + 0.2), (xlo - 1, zlo - 1, xlo + 3, zlo + 3), 0.2),
           ('a corner rounded by hand', "sType='Rounding',x=%s,y=6,z=%s,mx=1.2,mz=-1.2" % (xlo + 0.3, zhi - 0.3), (xlo - 1, zhi - 3, xlo + 3, zhi + 1), 0.2),
           ('a stretch painted', "sType='Paint',nPaint=3,nRail=2,vCol={0.8,0.1,0.2},tPts={{%s,2.2,%s},{%s,2.2,%s}},nRadius=1,nHeight=3" % (x - 9, z, x - 8, z), BOX, 1.0),
           ('painted again otherwise', "sType='Paint',nPaint=6,tPts={{%s,2.2,%s}},nRadius=1,nHeight=3" % (x - 8, z), BOX, 1.0))
    for i, (name, t, box, step) in enumerate(OPS):
        bR = "'Rounding" in t; at = (xlo + 1.07, z + 0.13); c0 = corners(pc, *at) if bR else ''
        if 'nPaint=6' in t: check('the other player picks a railing', hand(other, "sType='Paint',nRail=3,bOnly=true").startswith('DONE'))   # (it must be given back)
        before = grid(pc, box, step); mine = style(other) if 'Paint' in t else None
        r = hand(pc, t); print('     PC%d: %s' % (pc, r), flush=True)
        if not check('%s by PC%d as the tool does' % (name, pc), r.startswith('DONE'), r[:100]): continue
        time.sleep(5)
        n = differ(before, grid(pc, box, step))
        if bR:
            c = [corners(p, *at) for p in (pc, other)]
            check('%s: a corner is rounder' % name, c[0] != c0 and ' r' in c[0], c[0]); check('%s: just as round in the other game' % name, c[0] == c[1], '' if c[0] == c[1] else c[1])
            lua(pc, "api.undo.Undo() return 1", 3); time.sleep(5); c1 = [corners(p, *at) for p in (pc, other)]; check('%s: as before in both games after the undo' % name, c1 == [c0, c0], '' if c1 == [c0, c0] else c1)
            lua(pc, "api.undo.Redo() return 1", 3); time.sleep(5); c1 = [corners(p, *at) for p in (pc, other)]; check('%s: round again after the redo' % name, c1 == c, '' if c1 == c else c1)
        else: check('%s: the path changed' % name, n > 0, '%d cell(s) changed' % n)
        same('%s: the same in both games' % name, box, step)
        if mine:
            check('%s: the other player keeps the covering they had in hand' % name, mine == style(other) and len(mine) > 40, mine[:60])
            c = [colours(p, x, z) for p in (1, 2)]; check('%s: the same style, colours included' % name, c[0] == c[1] and len(c[0]) > 40, '%d signs  %s' % (len(c[0]), '' if c[0] == c[1] else (c[0][-160:], c[1][-160:])))
        if i == 0:
            lua(pc, "api.undo.Undo() return 1", 3); time.sleep(8)
            check('%s: after the undo, the path as before' % name, differ(before, grid(pc, box, step)) == 0, '%d cell(s)' % differ(before, grid(pc, box, step)))
            same('%s: after the undo, the same in both games' % name, box, step)
            lua(pc, "api.undo.Redo() return 1", 3); time.sleep(8)
            same('%s: after the redo, the same in both games' % name, box, step)
    time.sleep(4)
    same('at the end, the whole path is the same in both games', BOX, 0.5)
    ok1 = int(val(pc, 'MPZ.Coop.tStats.nPathSame or 0') or 0)
    check('the other game looked at its paths after each change and found them the same', ok1 - ok0 >= len(OPS), '%d times for %d changes' % (ok1 - ok0, len(OPS)))
    check('the zoo was not sent again', s0 == syncs(), '%s -> %s' % (s0, syncs()))
    check('no error, nothing refused, the games hold', alive(1) and alive(2) and both('MPZ.Coop.tStats.nError') == ('0', '0') and both('MPZ.Coop.tStats.nRefused') == ('0', '0'), '%s / %s' % (both("MPZ.Coop.tStats.nError"), both("MPZ.Coop.tStats.nRefused")))
    # the safety net: PC `pc` changes its path without telling (tests only), then changes it again
    zs = span(pc, x - 9.7, z - 9, x - 9.7, z + 9)
    lua(pc, "MPZ.bCoopMute=true return 1", 3)
    r = hand(pc, "sType='SurfaceAndMoveEdge',x=%s,y=6,z=%s,mz=2" % (x - 9.7, zs[1] - 0.4)); print('     PC%d, not told to the other: %s' % (pc, r), flush=True)
    lua(pc, "MPZ.bCoopMute=nil return 1", 3); time.sleep(3)
    if not r.startswith('DONE'): check('the safety net could be tried', False, r[:80]); print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES))); sys.exit(1)
    check('the two games made different on purpose', differ(grid(1, BOX), grid(2, BOX)) > 0, '%d cell(s) differ' % differ(grid(1, BOX), grid(2, BOX)))
    s1 = syncs()
    zs = span(pc, x - 9.7, z - 9, x - 9.7, z + 9)
    r = hand(pc, "sType='SurfaceAndMoveEdge',x=%s,y=6,z=%s,mz=1" % (x - 9.7, zs[1] - 0.4)); print('     PC%d: %s' % (pc, r), flush=True)
    t = time.time()
    while time.time() - t < 240 and syncs()[other - 1] == s1[other - 1]: time.sleep(4)
    check('the difference was noticed: the zoo of PC%d was shared' % pc, syncs()[other - 1] != s1[other - 1], '%s -> %s, %s' % (s1, syncs(), val(pc, 'tostring(MPZ.Coop.tStats.nPathDiff)')))
    time.sleep(25)
    same('after that, the paths are the same in both games', BOX, 1.0, 90)
    check('the games hold', alive(1) and alive(2))
    print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
