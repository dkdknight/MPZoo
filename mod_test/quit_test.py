"""What is done when the game closes, how a guest is doing, and the HUD that is not kept (dev/link.lua, dev/speed.lua), without the game.
Run: python quit_test.py"""
import os, re, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
rd = lambda f: open(os.path.join(HERE, 'dev', f), encoding='utf8').read()
src = rd('link.lua'); ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
quit_ = re.search(r'^MPZ\.Quit = function.*?^end$.*?^if not MPZ\.fnGameQuit.*?^end$', src, re.M | re.S).group(0)
status = re.search(r'^M\.Status = function\(k\).*?^end$', src, re.M | re.S).group(0)
def game(role):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''global = _G DID = {} local function d(s) return function(...) local t = { s, ... } for i = 1, #t do t[i] = tostring(t[i]) end DID[#DID + 1] = table.concat(t, " ") end end
      api = { game = { Quit = function(...) DID[#DID + 1] = "GAME " .. table.concat({ ... }, ",") return "bye" end } }
      M = { sRole = %s, StopSession = d("session"), Stop = d("link") }
      MPZ = { log = function() end, N = { send = d("send"), steamnet = d("steamnet"), steam = d("steam") }, Link = M }''' % role)
    L.execute(quit_); return L
for role, word in (('"host"', 'send LOBBY|CLOSED|closed'), ('"guest"', 'send BYE|left')):
    L = game(role); r = L.eval('api.game.Quit("a", "b")'); d = list(L.eval('DID').values())
    check('quitter, %s : prevenu, session et liaison arretees, puis le jeu se ferme' % role, d == [word, 'session the game closes', 'link', 'steamnet 3', 'steamnet 4', 'steam 5 ', 'GAME a,b'] and r == 'bye' and L.eval('MPZ.bQuitting') is True, d)
L = game('nil'); L.eval('api.game.Quit()'); d = list(L.eval('DID').values()); check('quitter seul : aucun message', not any(x.startswith('send') for x in d) and d[-1] == 'GAME ', d)
L = game('"host"'); L.execute('MPZ.N.send = function() error("x") end M.Stop = function() error("y") end MPZ.N.steamnet = nil'); check('quitter : un defaut du mod n\'empeche pas le jeu de se fermer', L.eval('api.game.Quit()') == 'bye' and L.eval('MPZ.bQuitting') is True)
L.execute(quit_); L.execute('DID = {}'); L.eval('api.game.Quit()'); check('le mod charge deux fois : le jeu n\'est ferme qu\'une fois', [x for x in L.eval('DID').values() if x.startswith('GAME')] == ['GAME '], list(L.eval('DID').values()))
L = lupa.LuaRuntime(); L.execute('NOW = 100 function now() return NOW end M = { tPeers = { { bHello = true, tHeard = 99 }, { tHeard = 99 } }, tAway = {}, tNeed = {}, Loading = function() return false end, tDry = 99 }'); L.execute(status)
st = lambda s='': (L.execute(s), L.eval('M.Status(1)'))[1]
r = [st(), st('M.tAway[1] = true'), st('M.tWait = { true }'), st('M.tWait, M.tAway = nil, {} M.tPeers[1].tHeard = 80'), st('M.tDry = 90'), L.eval('M.Status(2)'), L.eval('M.Status(7)')]
check('etats : joue, hub, charge (avant le hub), muet, pas juge quand rien n\'a ete lu, inconnu', r == ['p', 'h', 'l', 's', 'p', 's', 's'], r)
L = lupa.LuaRuntime(); L.execute('''HM = { ChangeSimulationSpeedSettings = function(s, p, i) s.bPaused, s.nTimeScaleIndex = p, i end, OnAdvanceWhileRunning = function() end, UpdateDisplay = function() end }
  NOWHUD = nil MPZ = { log = function() end, Coop = { H = {}, N = { send = function() return 1 end } } } require = function() return HM end
  api = { world = { GetActive = function() return "z" end, GetScript = function() return { GetHUD = function() return NOWHUD end } end } }
  function hud() return setmetatable({}, { __index = HM, __gc = function() FREED = true end }) end''')
L.execute(rd('speed.lua')); L.execute('do local h = hud() h:UpdateDisplay() KNOWN = MPZ.Speed.hud == h end collectgarbage() collectgarbage()')
check('barre du zoo quitte : connue tant qu\'il est la, plus gardee ensuite', L.eval('KNOWN') is True and L.eval('FREED') is True and L.eval('MPZ.Speed.hud') is None)
L.execute('OLD, NOWHUD = hud(), hud() OLD:UpdateDisplay() R = MPZ.Coop.H.SPEED({ "SPEED", "0", "2" })'); check('vitesse recue : pour la barre du zoo present, pas pour celle d\'avant', L.eval('R') == 'OK|SPEED|0|2' and L.eval('NOWHUD.nTimeScaleIndex') == 2 and L.eval('OLD.nTimeScaleIndex') is None, L.eval('R'))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
