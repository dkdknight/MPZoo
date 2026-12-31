"""Each time the zoo is sent again is written down with its reason and how many that makes per hour (link.lua). No game.
  python reload_test.py"""
import os, re, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'link.lua'), encoding='utf8').read()
L = LuaRuntime(unpack_returned_tuples=True)
part = src[src.index('M.Reload = function'):src.index('-- Only the player who needs the zoo loads it')]
L.execute("""local global, pcall, string = _G, pcall, string
M, LOG, T = {}, {}, 0 local function L(s) LOG[#LOG + 1] = s end local function now() return T end
""" + part + " WHY = whyOf")
g = L.globals(); ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
def last(): return L.eval('LOG[#LOG]')
g.M.Reload(None); check('a player who arrives is not a reload', 'arrives' in last() and L.eval('M.tReload.n') == 0, last())
g.T = 1800; g.M.Reload('guest 1: the zoos differ: paths 3/4'); check('a reload, with its reason and the rate', last().startswith('RELOAD 1 after 30 min of play (2.0 per hour), 1 for this reason: guest 1: the zoos differ'), last())
g.T = 3600; g.M.Reload('guest 2: the zoos differ: paths 5/9'); check('the same reason with other numbers is counted together', '2 for this reason' in last() and '(2.0 per hour)' in last(), last())
check('a reason from another game cannot break the message', g.WHY('a|b\nc' + 'x' * 500) == ('a b c' + 'x' * 500)[:160] and g.WHY(None) == 'no reason given', g.WHY('a|b\nc'))
check('every place that asks for the zoo says why', not re.findall(r'\.Resync\(\)', re.sub(r'--.*', '', ''.join(open(os.path.join(HERE, 'dev', f), encoding='utf8').read() for f in ('link.lua', 'driftsync.lua', 'lobby.lua', 'coop.lua')))))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
