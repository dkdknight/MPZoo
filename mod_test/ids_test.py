"""Checks of the pairing of parts between two games (dev/coop.lua, IDS), without the game: numbers reshuffled by a load, parts on top of each other,
parts only one side has, a big zoo. Run: python ids_test.py"""
import os, random, sys, time, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(src[src.index('local function listText(t)'):src.index('MPZ.CoopIds = {')] + """
function run(host, mine)
  local function tab(s) local t = {} for id, n, x, y, z in s:gmatch("(%d+),(%w+),([^,;]+),([^,;]+),([^,;]+)") do t[#t + 1] = { id = tonumber(id), s = n, x = tonumber(x), y = tonumber(y), z = tonumber(z) } end return t end
  local text = listText(tab(host))
  local r, lost = pairParts(text:match("^(.-)|"), text:match("|(.*)$"), tab(mine))
  local o = {} for k, v in pairs(r) do o[#o + 1] = k .. ":" .. tostring(v) end
  return table.concat(o, " "), lost, #text
end""")
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
def text(t): return ';'.join('%d,%s,%.4f,%.4f,%.4f' % p for p in t)
def run(host, mine):
    r, lost, size = L.globals().run(text(host), text(mine)); return dict((int(a), None if b == 'false' else int(b)) for a, b in (x.split(':') for x in r.split())), lost, size
r, lost, _ = run([(1, 'coach', 0, 0, 0), (2, 'gate', 5, 0, 5), (3161, 'tour', 26, 2.25, -404)], [(1, 'coach', 0, 0, 0), (2, 'tour', 26, 2.25, -404), (7, 'gate', 5, 0, 5)])
check('le cas vu en jeu : la piece 3161 est la 2 de l\'autre', r == {1: 1, 2: 7, 3161: 2} and lost == 0, r)
r, lost, _ = run([(1, 'a', 1, 0, 1), (2, 'a', 1, 0, 1), (3, 'b', 1, 0, 1)], [(3, 'a', 1, 0, 1), (1, 'b', 1, 0, 1), (9, 'a', 1, 0, 1)]); check('pieces au meme endroit : chacune la sienne', r[3] == 1 and {r[1], r[2]} == {3, 9}, r)
r, lost, _ = run([(1, 'a', 1, 0, 1), (2, 'toilet', 20, 2.25, -404)], [(1, 'a', 1, 0, 1), (2, 'a', 20, 2.25, -404)]); check('piece que l\'autre jeu n\'a pas gardee : aucun numero, pas un faux', r == {1: 1, 2: None} and lost == 1, r)
r, lost, _ = run([(1, 'a', 0.0999, 0, 0.2999), (2, 'a', 0.9, 3, 1)], [(4, 'a', 0.1001, 0, 0.3001), (5, 'a', 0.9, 0, 1)]); check('arrondi a la limite d\'une case ; hauteur differente refusee', r == {1: 4, 2: None}, r)
r, lost, _ = run([(1, 'PlantFox', 1, 0, 1), (2, 'PLSign', 5, 0, 5)], [(1, 'plantfox', 1, 0, 1), (8, 'plsign', 5, 0, 5)]); check('d\'autres majuscules dans l\'autre jeu : la meme piece (issue 23)', r == {1: 1, 2: 8} and lost == 0, (r, lost))
random.seed(1); names = ['part%d' % i for i in range(300)]
zoo = [(i + 1, random.choice(names), random.uniform(-600, 600), random.uniform(0, 30), random.uniform(-600, 600)) for i in range(20000)]
ids = list(range(1, 20001)); random.shuffle(ids); other = [(ids[i],) + p[1:] for i, p in enumerate(zoo)]; random.shuffle(other)
t = time.time(); r, lost, size = run(zoo, other); dt = time.time() - t
check('20 000 pieces entierement renumerotees', lost == 0 and all(r[i + 1] == ids[i] for i in range(20000)), lost); check('... en moins de 2 s, moins de 2 Mo', dt < 2 and size < 2e6, (dt, size)); print('   %.2f s, %d Ko' % (dt, size // 1024))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
