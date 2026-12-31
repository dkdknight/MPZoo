"""Offline test of FENCEFIX (coop.lua): the host tells a guest how the fences at some places look, and the guest makes them the same: what is missing is
built, what is too many goes with the posts nobody uses, height, kind and gate are put right. Uses the zoo of fence_three_test.py.    python fencefix_test.py"""
import sys
from fence_three_test import game
(H, h), (G, g) = game(0, 3), game(1, 3); ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)[:600]), flush=True)
SQUARE = 'put(0, 0, 4, 0, "Wood") put(4, 0, 4, 4, "Wood") put(4, 4, 0, 4, "Wood") put(0, 4, 0, 0, "Wood", "Gate")'
ALLPOS = '0,0,0;4,0,0;4,0,4;0,0,4'
def told(name, host, guest, pos=ALLPOS):   # the host tells, the guest takes it: the same afterwards, and nothing left over
    H.execute('clear() ' + host); G.execute('clear() ' + guest); m = h.truth(pos); r = g.take(m)
    bad = list(g.BAD.values()); check(name, r.startswith('OK|') and g.state() == h.state() and not bad, (r, bad, g.state(), h.state()))
    G.execute('SENT = {}'); r = g.take(m); check('... told again: nothing to do', r == 'OK|FENCEFIX|0', (r, list(g.LOG.values())[-1:]))
told('a square with its gate, nothing of it here', SQUARE, '')
told('two panels missing', SQUARE, 'put(0, 0, 4, 0, "Wood") put(0, 4, 0, 0, "Wood", "Gate")')
told('the gate missing', SQUARE, SQUARE.replace(', "Gate"', ''))
told('a gate that the host does not have', SQUARE.replace(', "Gate"', ''), SQUARE)
told('another kind of gate', SQUARE, SQUARE.replace('Gate', 'OtherGate'))
told('a panel of another kind', SQUARE, SQUARE.replace('Wood', 'Glass', 1))
told('a panel that is higher at one end', SQUARE + ' high(0, 0, 5)', SQUARE)
told('... and drawn the other way round', 'put(0, 0, 4, 0, "Wood") high(0, 0, 5)', 'put(4, 0, 0, 0, "Wood")', '0,0,0;4,0,0')
told('the other way round, the same height: nothing to do', 'put(0, 0, 4, 0, "Wood")', 'put(4, 0, 0, 0, "Wood")', '0,0,0;4,0,0')
told('a panel too many, with a post of its own', SQUARE, SQUARE + ' put(4, 4, 9, 4, "Wood")')
told('a panel too many, with a gate', SQUARE, SQUARE + ' put(4, 4, 9, 4, "Wood", "Gate")')
told('nothing at the host', '', SQUARE)
told('a post alone at the host', 'lone(0, 0)', '', '0,0,0'); told('a post alone here', '', 'lone(0, 0)', '0,0,0')
told('a panel here that lost its post', SQUARE, SQUARE + ' unpost(4, 0)')
H.execute('clear() ' + SQUARE); G.execute('clear() ' + SQUARE + ' put(20, 20, 24, 20, "Wood")'); g.take(h.truth('0,0,0;4,0,0')); check('a fence elsewhere is left alone', '20,0,20>24,0,20' in g.state(), g.state())
H.execute('clear() ' + SQUARE); G.execute('clear() ' + SQUARE)
# a piece is replaced that somebody else has moved or taken away meanwhile (the guest's message, made in a zoo where it still stood)
def late(name, before, by_host, change, more=''):
    G.execute('clear() ' + before + ''); G.execute('one("%s")' % change); m = [x[2] for x in g.SENT.values()][0]
    H.execute('clear() ' + before + ' ' + by_host); want = h.state(); H.execute('SENT = {}'); h.recv(1, m); r = h.SENT[1][2]
    check(name, h.state() == want and '|odd' in r and not list(h.BAD.values()), (r, h.state(), want))
    for x in list(h.SENT.values()):
        if x[2].startswith('FENCEFIX') and x[1] == 1: g.recv(1, x[2])
    check('... the same at the guest', g.state() == h.state(), (g.state(), h.state()))
ONE = 'put(0, 0, 8, 0, "Wood")'
late('split, and taken away meanwhile: it does not come back in halves', ONE, 'one("panel")', 'split')
late('split, and its post moved meanwhile: only the moved one stands', ONE, 'one("move")', 'split')
late('split, and taken away meanwhile, joined to others', SQUARE.replace(', "Gate"', ''), 'one("panel")', 'split')
H.execute('clear() put(0, 0, 4, 0, "Wood") put(4, 0, 8, 0, "Wood")'); want = h.state()
gone = 'BARRIER|||||tnEntityID=i7;nHabitatID=i5;sPropName=sGate;vDir=v0,0,1;vPos=v22,0,0|||||||sQ20,0,0>24,0,0~tidoAttachedProp=i7;nEntityID=i8;nLeftHabitatID=i5;nWorldHeightEnd=n2;nWorldHeightStart=n2;sBoundaryType=sWood;vBasePosEnd=v24,0,0;vBasePosStart=v20,0,0|s5=LQ20,0,0>24,0,0'
r = h.recv(1, gone) or h.SENT[1][2]; check('a gate put back in a fence somebody has taken away: no error, nothing made', r.startswith('OK|') and r.endswith('|odd') and h.state() == want and not list(h.BAD.values()), (r, h.state()))
H.execute('clear() ' + SQUARE); G.execute('clear() ' + SQUARE)
for bad in ('FENCEFIX|x\x1dy\x1dz|', 'FENCEFIX|x|a>b', 'FENCEFIX', 'FENCEFIX|||x,y', 'FENCEFIX|||1,2,3|tvPos=sx'):
    r = g.take(bad); check('damaged message: ' + repr(bad[:24]), g.state() == h.state(), r)
# what can be undone: a change that is not whole in every game is settled for everybody, any other stays as it was
def cleared(x): r = x.CLEARED; x.CLEARED = 0; return r
G.execute('clear() ' + SQUARE + ' one("kind")'); m = [x[2] for x in g.SENT.values()][0]; H.execute('clear() ' + SQUARE); cleared(h); cleared(g); h.NOW += 100
h.recv(1, m); told_ = [x[2] for x in h.SENT.values() if x[2].startswith('FENCEFIX')]; check('one player alone changes a fence: nobody is told how it looks, the undo stays', not told_ and cleared(h) == 0, told_)
h.NOW += 100; H.execute('one("raise")'); theirs = [x[2] for x in h.SENT.values()][0]; H.execute('SENT = {}'); g.recv(1, theirs); h.recv(1, m); told_ = [x[2] for x in h.SENT.values() if x[2].startswith('FENCEFIX')]; r = g.take(told_[0]) if told_ else None
check('two at once: everybody is told, the guest makes it so and forgets what could be undone', len(told_) == 2 and r.startswith('OK|FENCEFIX|posts') and cleared(h) == 0 and cleared(g) == 1 and g.state() == h.state(), (told_, r))
H.execute('clear()'); h.NOW += 100; h.recv(1, m); check('not whole at the host: it forgets too', cleared(h) == 1)
H.execute('clear() ' + SQUARE + ' STUBBORN = true'); h.NOW += 100; G.execute('clear() ' + SQUARE + ' one("panel")'); m = [x[2] for x in g.SENT.values()][0]; h.recv(1, m)
check('the host\'s game refuses it: left to the player who did it, as before', any(x[2].startswith('REFUSED|BARRIER') for x in h.SENT.values()) and not any('FENCEFIX' in x[2] for x in h.SENT.values()))
H.execute('STUBBORN = false'); r = h.take(told_[0]) if told_ else ''; check('a guest does not tell the host how it looks', r.startswith('REFUSED'), r)
# what FENCEFIX cannot say (a roof, more places than it holds), or what does not help: the one player concerned gets the zoo (the real functions)
import os
from lupa.lua53 import LuaRuntime
C = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'dev', 'coop.lua'), encoding='utf8').read()
def cut(a, b): i = C.index(a); return C[i:C.index(b, i)]
R = LuaRuntime(unpack_returned_tuples=True); R.execute('''NOW, ZOO, tInj = 0, {}, {} api = { time = { GetTotalTimeUnscaled = function() return NOW end } } MPZ = { Coop = { tInject = tInj } }
local L = function() end HD = { uncovered = function(s, k) ZOO[#ZOO + 1] = tostring(k) end }
''' + cut('HD.fencePos = function(s)', '-- What the fence tool of this player has selected') + '''
SAID = function(s, k) HD.sKey = "a:1" HD.fenceTold(s, true) HD.sKey = nil return HD.fenceSaid(k, "a:1") end
AFTER = function(s, res) ZOO = {} while #tInj > 0 do table.remove(tInj) end NOW = NOW + 100 local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end HD.fenceAfter(2, a, res) return table.concat(ZOO, ","), #tInj end
ODD = function() HD.fenceOdd(2, "1,2,3") return table.concat(ZOO, ","), #tInj end''')
r = R.globals(); F1 = 'BARRIER|tvPos=v10,0,5|||||'
check('a fence a guest could not make: it is told how it looks', r.SAID(F1, 2) is True)
check('... with a roof, or without a place: not by that way', r.SAID(F1 + '|roof|||', 2) is False and r.SAID('BARRIER|||||||||', 2) is False)
check('... nor with more than 400 places', r.SAID('BARRIER|' + '~'.join('tvPos=v%d,0,5' % i for i in range(500)) + '|||||', 2) is False)
check('what a guest asked and the host could not make: everybody is told', r.AFTER(F1, 'ERROR|BARRIER|x') == ('', 1), r.AFTER(F1, 'ERROR|BARRIER|x'))
check('... with a roof: that guest gets the zoo, nobody else', r.AFTER(F1 + '|roof|||', 'ERROR|BARRIER|x') == ('2', 0))
check('... made as it was asked, roof or not: nothing', r.AFTER(F1 + '|roof|||', 'OK|BARRIER|posts=1') == ('', 0))
R.execute('ZOO = {}'); a, b = r.ODD(), r.ODD(); check('a repair that is not whole: once more, then that guest gets the zoo', a == ('', 1) and b == ('2', 1), (a, b))
print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
