"""A guest is in the hub while the host builds on, and comes back to a long list of changes (the real link.lua and coop.lua, the game closed): nothing is
done to its zoo in the first three seconds, nor while it places its new animals; then the changes are done one at a time.   python hubback_test.py"""
import os, sys
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
import random_test as R
src = open(os.path.join(HERE, 'simulated', 'random_test.py'), encoding='utf8').read()
body = src[src.index('def run('):src.index("if __name__ == '__main__'")]
a, b = body.index("        cfg = 'PLAY"), body.index("        setall('PLAY = nil')")
body = (body[:a] + "        T = scene(G, frames)\n" + body[b:]).replace('return dict(', 'return dict(t=T, ').replace('def run(seed, secs, undos, hot, crash, share=0, flaky=0)', 'def run(seed, scene)')
exec(body, R.__dict__)
BUILD = ('PLACE', 'PARTS', 'MOVE', 'DELETE', 'UNDO', 'REDO')
def scene(place, chat):
    def f(G, frames):
        g = G[1]
        g.execute('''TICKS = {} local f0 = MPZ.log MPZ.log = function(s) TICKS[#TICKS + 1] = nFrame .. " " .. s return f0(s) end MPZ.Lobby = MPZ.Lobby or {}
          CHATS = {} local f = MPZ.Lobby.OnFrame MPZ.Lobby.OnFrame = function(a, k) if a[1] == "CHAT" then CHATS[#CHATS + 1] = nFrame end if f then return f(a, k) end end
          MPZ.Link.InHub = function() return true end''')
        frames(20); G[0].execute('PLAY, UNDOS = 0.5, true'); frames(2400); G[0].execute('PLAY = nil'); frames(100)
        g.execute('BACK = nFrame MPZ.Link.InHub = function() return false end')
        if place: g.execute('api.world.GetWorldAPIs().ModeHelperComponent.GetCurrentMode = function() return PLACING and { tSelectedAnimals = PLACING } or {} end PLACING = { "a1" }')
        t0 = g.eval('BACK')
        if chat: frames(100); G[0].execute('MPZ.Coop.N.send_to(1, "CHAT|Host|hello")')
        if place: frames(200 - 100 * bool(chat)); g.execute('PLACING = nil')
        frames(3000)
        L = [(int(x.split(' ', 1)[0]) - t0, x.split(' ', 1)[1]) for x in g.globals().TICKS.values()]
        f.did = [(t, s.split('begins ')[1].split(' ')[0]) for t, s in L if 'begins ' in s and t > 0]
        f.did = [x for x in f.did if x[1] in BUILD]; f.settled = [(t, s) for t, s in L if 'settled after' in s and t > 0]; f.chat = [t - t0 for t in g.globals().CHATS.values()]
    return f
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)))
for seed in (1, 2, 3):
    for place in (0, 1):
        s = scene(place, 1); r = R.run(seed, s); nm = 'seed %d, %s: ' % (seed, 'ten seconds to place its animals' if place else 'nothing to place')
        t = [x[0] for x in s.did]; first = 200 if place else 60   # (20 frames a second)
        check(nm + '%d changes wait, none is done before the player is settled' % len(t), len(t) > 10 and min(t) >= first and s.settled, (t[:5], s.settled))
        check('... then one at a time, with a rest between two', all(b - a >= 8 for a, b in zip(t, t[1:]) if a < t[0] + 200), t[:20])
        check('... the chat goes on meanwhile', s.chat and s.chat[0] < 115, s.chat)
        check('... all three end with the same zoo, nobody loads it again', not any(r['diff']) and not r['crashes'] and r['state'] == ['idletrue'] * 3 and list(r['loads']) == [0, 0], (r['diff'], r['state'], r['crashes'][:2], r['loads']))
print('%d / %d' % (ok, n)); sys.exit(ok != n)
