"""What the host sends on to the other guests when a guest moved a selection, without the game: the numbers of the parts are the
host's own, marked to be put in each guest's numbers, whether the selection holds paths or not.      python forward_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
i = src.index('local function forward('); fn = src[i:src.index('\nend\n', i) + 5]
L = lupa.LuaRuntime(unpack_returned_tuples=True); OUT = []; RES = []
L.execute('MPZ = { Link = { sRole = "host" } } bLink = true tForward = { PARTS = true, CHUNKS = true, PLACE = true, MOVE = true } peers = function() return { 1, 2 } end pid = function(s) return "\\1" .. s .. "\\2" end')
L.globals().out = lambda s, k=None: OUT.append((s, k)); L.execute(fn.replace('local function forward', 'function forward'))
L.execute('function go(s, res, k) local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end forward(a, res, k) end')
def go(s, res): OUT.clear(); L.globals().go(s, res, 1); return list(OUT)
def check(n, c, i=''): RES.append(c); print('%s %-70s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
place = '\x1d'.join(['PLACE', '900', 'Plant', '1', '2', '3', '0', '0', '1', '0', '1', '0', '1']); move = '\x1d'.join(['MOVE', '55', '1', '2', '3', '0', '0', '1', '0', '1', '0', '1']); ride = '\x1d'.join(['RIDE', '1,2,3', '0,0,0,0,0,1,0,1,0,1', '0'])
items = '\x1e'.join([place, move, ride]); want = '\x1e'.join([place.replace('900', '77'), move.replace('55', '\x0355\x04'), ride])
r = go('PARTS|' + items, 'OK|PARTS|900:77'); check('a selection of parts: the numbers of the host', r == [('PARTS|' + want, 1)], r)
head = 'CHUNKS|1,2,3;4,5,6|0|' + '|'.join('0' * 10) + '|0'
assert head.count('|') == 13
r = go(head + '|' + items, 'OK|PARTS|900:77'); check('with pieces of path: the same', r == [(head + '|' + want, 1)], r)
r = go(head, 'OK|CHUNKS|2'); check('pieces of path alone: as they came', r == [(head, 1)], r)
g = 'PLACE|900|Wall|1|2|3|0|0|1|0|1|0|1|T0G12:55,56'; w = g.replace('900', '77').replace(':55,56', ':\x0555\x06,\x0556\x06')
r = go(g, 'OK|PLACE|900|77'); check('a wall of a group: the parts that name the group have the number of each guest', r == [(w, 1)], r)
r = go('PARTS|' + g.replace('|', '\x1d'), 'OK|PARTS|900:77'); check('... in a selection as well', r == [('PARTS|' + w.replace('|', '\x1d'), 1)], r)
g = g.replace(':55,56', 'N'); r = go(g, 'OK|PLACE|900|77'); check('... a group just made: as it came', r == [(g.replace('900', '77'), 1)], r)
m = 'MOVE|55|1|2|3|0|0|1|0|1|0|1|TG12:56'; r = go(m, 'OK|MOVE|55'); check('... a part moved to another group', r and r[0][0].endswith('|TG12:\x0556\x06'), r)
r = go(head + '|' + items, 'REFUSED|CHUNKS|x'); check('refused here: nothing goes on', r == [], r)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
