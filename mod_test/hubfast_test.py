"""One PC only: the host comes back from the planet hub and opens it again at once, with or without an animal bought there and left in storage (issues 20 and 21:
the game of the host stopped one to three seconds after each such visit). The trips are driven inside the game, so that the time before the hub opens again is exact.
  MPZ_ONLY_PC=2 python hubfast_test.py [steps]    (the game on its main menu)
  steps: one per trip, "stay/again" in seconds, with a "b" when one animal is bought and left in storage; by default those of STEPS"""
import os, re, sys, time
sys.path.insert(0, os.environ.get('MPZ_TESTS') or os.path.dirname(os.path.abspath(__file__)))
from tlib import *
src = open(os.path.join(HERE, 'multi_test.py'), encoding='utf8').read().split('# 1. lobby with three players')[0]
exec(src[src.index('import socket'):])
STEPS = sys.argv[1:] or ['5/1', '5/1.5', '5/2', '5/0.7', '5/2.5', 'b20/8', 'b20/1', 'b20/1.5', 'b20/2', '5/0.2', '5/1.2', '5/1']
g = Fake('Script')
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), '')); time.sleep(2); g.connect(); g.pump(2)
page(1, ('start',)); dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 240, g)
check('la partie demarre', dt is not None, r)
if dt is None: sys.exit('no session')
g.pump(8)
lua(1, "local m=api.world.GetWorldAPIs().money m:SetUnlimitedCash(false) m:SetCash(5000000) m:SetConservationCredits(100000) return 1", 3)
DRIVE = """local S = { %s } local T = { n = 1, sPhase = 'zoo', t = 0, sDone = '' } MPZ.tHubFast = T
local now = api.time.GetTotalTimeUnscaled
local L = function(s) MPZ.log('HUBFAST ' .. T.n .. ' ' .. s) end
local quiet = function() return not api.game.IsInWorldSwitch() end
if not MPZ.fnHubFast then MPZ.fnHubFast = MPZ.Link.Tick end
T.t = now()
MPZ.Link.Tick = function()
  local x = S[T.n]
  if x then
    local ok, err = pcall(function()
      local w = tostring(api.world.GetActive())
      if T.sPhase == 'zoo' and w == 'sandbox' and quiet() and now() - T.t >= (T.nAgain or 0) then
        L(string.format('opens the hub %%.2f s after the return, stay %%s, buy %%s', now() - T.t, x[1], tostring(x[3])))
        T.sPhase = 'going' api.world.GetScript('sandbox'):GetHUD():OnOpenAnimalMarket() T.t = now()
      elseif T.sPhase == 'going' and w == 'sandbox' and quiet() and now() - T.t > 1.2 then   -- (asked while the screen still fades: the game forgets it)
        L('asks again') api.world.GetScript('sandbox'):GetHUD():OnOpenAnimalMarket() T.t = now()
      elseif T.sPhase == 'going' and w ~= 'sandbox' and quiet() then T.sPhase, T.t, T.nBuy = 'hub', now(), 0 L('in the hub')
      elseif T.sPhase == 'hub' then
        local d = now() - T.t
        if x[3] and T.nBuy == 0 and d > 5 then T.nBuy = 1 pcall(api.planetHub.MarketUIRequestData)
        elseif x[3] and T.nBuy == 1 and d > 9 then T.nBuy = 2
          for i = 0, 10 do local okB, b = pcall(api.planetHub.MarketUIBuyAnimal, 'animal_' .. i) L('buys animal_' .. i .. ' -> ' .. tostring(okB) .. ' ' .. tostring(b)) if okB then break end end
        elseif d > x[1] then
          T.sPhase = 'back' L('leaves the hub')
          require('StartScreen.Shared.BaseStartScreenMode').GetCurrentMode().startScreenHUD.bActivateForegroundWorld = true
        end
      elseif T.sPhase == 'back' and w == 'sandbox' and quiet() then
        L('in the zoo again') T.nAgain, T.t, T.sPhase, T.n = x[2], now(), 'zoo', T.n + 1
      end
    end)
    if not ok and err ~= T.err then T.err = err L('error ' .. tostring(err)) end
  end
  return MPZ.fnHubFast()
end return 'driven'"""
def lu(x): b = x.startswith('b'); s, a = x.lstrip('b').split('/'); return '{%s,%s,%s}' % (s, a, 'true' if b else 'false')
print(lua(1, DRIVE % ','.join(lu(x) for x in STEPS), 4)[0], STEPS, flush=True)
t = tl = time.time(); last = '1'; quietN = 0
while time.time() - tl < 75:
    try: g.pump(2)
    except (ConnectionError, OSError): pass
    r = val(1, "MPZ.tHubFast.n .. ' ' .. MPZ.tHubFast.sPhase .. ' ' .. tostring(MPZ.tHubFast.err)", 3)
    if re.match(r'\d+ ', r):
        quietN = 0
        if r.split()[0] != last: tl = time.time(); print('   %4d s  %s' % (tl - t, r), flush=True)
        last = r.split()[0]
        if int(last) > len(STEPS): break
    else:
        quietN += 1
        if quietN >= 6: break
done = int(last) - 1
check('%d allers-retours, le jeu tourne toujours' % len(STEPS), done == len(STEPS), 'arrete pendant le passage %s (%s)' % (last, STEPS[min(done, len(STEPS) - 1)]))
if done == len(STEPS):
    g.pump(8); r = val(1, 'MPZ.Link.State()'); check('la session continue', 'state=idle session=true' in r and 'hold=false' in r, r)
    lua(1, "MPZ.Link.Tick = MPZ.fnHubFast MPZ.fnHubFast = nil return 1", 3)
sys.exit(0 if summary(t) else 1)
