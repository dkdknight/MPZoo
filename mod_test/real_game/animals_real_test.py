"""Animals brought from the hub, in the real game on one PC (a real host, two scripted guests). The zoo it starts from must be a COPY, with a habitat that
takes the animals; no zoo is saved,
but the game writes the planet hub's file (SANDBOX-*.planethb: money spent, animals in storage) by itself: keep a copy and put it back with the game closed. Answers: is an animal in a crate lost by a load, does a zoo that lacks animals get refused, is the host's own put back, does a
second player's send wait. Same preparation as realgame_test.py.   py animals_real_test.py <save number> <mode> <expected zoo name>"""
import sys, time
import realgame_test as R
from realgame_test import *
HUB = r"""local h=api.world.GetScript(api.world.GetActive()):GetHUD() h:OnOpenAnimalMarket() return 'hub'"""
BACK = r"""local hud=require('StartScreen.Shared.BaseStartScreenMode').GetCurrentMode().startScreenHUD hud.bActivateForegroundWorld=true return 'back'"""
PLACE_ARR = r"""local W=api.world.GetWorldAPIs() local m=W.ModeHelperComponent:GetCurrentMode(require('Editors.Shared.BaseEditMode').GetModeHelperEntity())
if type(m)~='table' or type(m.tSelectedAnimals)~='table' then return 'no placement mode' end
for _,h in ipairs(W.habitat:GetHabitats()) do local ok,r=pcall(m.DestinationSelected,m,h,nil) if ok and r then return 'placed in '..tostring(h) end end
return 'no habitat took it'"""
BUY0 = r"""pcall(api.planetHub.MarketUIRequestData) return 'requested'"""
BUY = r"""local P=api.planetHub local n=0 for i=0,10 do if pcall(P.MarketUIBuyAnimal, 'animal_'..i) then n=n+1 end end return 'buy asked '..n"""
BUYJS = r"""MPZ.N.js_push([==[ (function(){ var it = document.querySelectorAll('.MarketAnimalListItem_root'); for (var i = 0; i < it.length; i++) if (/Adopt/.test(it[i].textContent || '')) { engine.trigger('AnimalMarket_SendToZoo', 'animal_' + i); window.__mpzOut.push('logSENT animal_' + i); return; } window.__mpzOut.push('logSENT none'); })() ]==]) return 1"""
LIST = """(function() local W=api.world.GetWorldAPIs() local r={} for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do
local t=W.animals:GetAnimalTransportData(e) r[#r+1]=tostring(W.animals:EntityIDToAnimalGUID(e))..' '..tostring(W.animals:GetSpecies(e))..' box='..tostring(W.animals:IsAnimalBoxed(e))..' job='..tostring(type(t)=='table' and t.bHasTransportJob) end
table.sort(r) return #r..' animals: '..table.concat(r,' ; ') end)()"""
def guids(s): return set(re.findall(r"[0-9a-f]{8}-[0-9a-f-]{27}", s))
def world(want, sec): return until(lambda: want in val("api.world.GetActive()", 3), sec, 2)
def ready(sec=240): return until(lambda: val("MPZ.bSession and MPZ.Link.sState == 'idle'", 4) == "true", sec, 3)
def buy(place=True):
    lua(HUB, 5); check("the hub opens", world("startscreen", 90)); time.sleep(8)
    lua(BUY0, 5); time.sleep(4); say(lua(BUY, 8)); time.sleep(6); lua(BUYJS, 5)
    check("back in the zoo", until(lambda: "startscreen" not in val("api.world.GetActive()", 3), 120, 2)); time.sleep(8)
    if place: say("placement:", lua(PLACE_ARR, 6)); time.sleep(1)
    s = val(LIST, 8); say(s); return s
def main(n, mode, zoo):
    row = [x for x in lua(SAVES, 10).split(" ## ") if x.startswith("%s |" % n)]
    if not row or zoo.lower() not in row[0].lower(): say("save", n, "is not", zoo, row); return
    say("save:", row[0], "autosave suspended:", lua("MPZ.cTestSave=api.save.CreateSaveSuspensionControl() MPZ.cTestSave:SuspendAutosave(api.player.GetGameOwner(), nil, 'wait') return 'ok'"))
    lua("MPZ.Lobby.Host(%s, nil, '%s') MPZ.Link.sPassword='' return 'ok'" % (n, mode), 10); until(lambda: val("MPZ.Link.sRole") == "host", 15)
    A = Guest("Robot One", "robot1", 5); A.start(); B = Guest("Robot Two", "robot2", 5); B.start(); time.sleep(4)
    for g in (A, B): g.send("LOBBY|READY|1")
    time.sleep(2); ui("start"); check("everybody has the zoo", until(lambda: A.zoos and B.zoos and not A.busy and not B.busy, 400, 2)); ready()
    old = A.data; say("start:", val(LIST, 8), "the guest got", len(old), "bytes")
    # 0. one animal, all the way home, so that the next one makes a group with one at home and one in its crate (seen on 26/12/2026: one of two came across)
    buy(); check("the first animal gets home", until(lambda: " 0 " not in " %s " % val(LIST, 8).split(" ")[0] and "box=true" not in val(LIST, 8) and "job=true" not in val(LIST, 8), 480, 5), val(LIST, 8))
    time.sleep(30); until(lambda: not A.busy and not B.busy, 90); ready()
    # 1. an animal in a crate, another at home: is it in the zoo a guest gets?
    s = buy(); n0 = A.zoos
    check("the game tells that it is in a crate or on its way", "box=true" in s or "job=true" in s, s)
    # a zoo written now, kept for step 4
    say("a zoo saved with the crate:", lua("MPZ.T=coroutine.create(function() return MPZ.Lobby and api.game.GetEnvironment():RequireInterface('Interfaces.IParkLoadSaveManager'):SaveParkToFile('/run/MPZoo/crate.bin') end) coroutine.resume(MPZ.T) return coroutine.status(MPZ.T)", 8))
    for _ in range(40):
        if lua("if coroutine.status(MPZ.T) ~= 'dead' then coroutine.resume(MPZ.T) end return coroutine.status(MPZ.T)", 3) == "dead": break
    time.sleep(1); check("the guests do not get the zoo while it is in its crate", A.zoos == n0, A.zoos - n0)
    check("out of its crate within 8 minutes", until(lambda: "box=true" not in val(LIST, 8) and "job=true" not in val(LIST, 8), 480, 5), val(LIST, 8))
    check("then the guests get it", until(lambda: A.zoos > n0, 120)); until(lambda: not A.busy and not B.busy, 60); ready()
    have = guids(val(LIST, 8)); say("the host has", have); new = A.data
    # 2. a guest is in the hub first: the host's send is held
    A.send("HANDOFF|HUB|1|" + ",".join(have)); time.sleep(3); s = buy(False)
    check("the host's send is held while a guest has the turn", guids(s) == have and "nil" not in val("MPZ.Link.bKept"), (s, val("MPZ.Link.bKept")))
    A.send("HANDOFF|HUB|0"); time.sleep(3)
    # 3. a guest whose zoo lacks the new animal: refused
    A.send("HANDOFF|ASK|" + "0" * 8); check("a zoo that lacks animals is refused", until(lambda: A.have("HANDOFF|KEEP"), 20) and not A.have("HANDOFF|GO"), A.have("HANDOFF")[-3:])
    # 4. a guest that claims to have it, and sends a zoo without it (the one of the start): the host's own is put back
    def handoff(data):
        A.got = []; A.send("HANDOFF|ASK|" + ",".join(have))
        if not until(lambda: A.have("HANDOFF|GO"), 60): return False
        A.give(data); time.sleep(15); return ready(300)
    check("a zoo without the animal: the game is back", handoff(old)); time.sleep(5); s = val(LIST, 8)
    check("... with the host's animals", have <= guids(s), s); check("... and that player is told", A.have("HANDOFF|ABORT"), A.have("HANDOFF"))
    until(lambda: not A.busy and not B.busy, 90); ready()
    # 5. the zoo written with the crate, loaded: does the animal come out of it?
    crate = open(os.path.join(GAME, "MPZoo", "crate.bin"), "rb").read(); lua("MPZ.Link.tKeep=nil return 1")
    say("the zoo saved with the crate, handed over (no list compared after it):", len(crate), "bytes")
    A.got = []; A.send("HANDOFF|ASK|" + ",".join(have)); until(lambda: A.have("HANDOFF|GO"), 60); lua("MPZ.Link.tKeep=nil return 1"); A.give(crate); time.sleep(15); ready(300)
    s = val(LIST, 8); say("FINDING an animal saved in its crate is", "KEPT" if have <= guids(s) else "LOST", "by a load:", s)
    say("the last lines of the hub's storage:", lua(HUB, 5)); world("startscreen", 90); time.sleep(6)
    say(lua("local r={} for k,v in pairs(api.planetHub) do if type(k)=='string' and k:find('Storage') and k:find('Get') then r[#r+1]=k end end table.sort(r) return table.concat(r,' ')", 8)); lua(BACK, 5)
    until(lambda: "startscreen" not in val("api.world.GetActive()", 3), 90, 2)
    # 6. a clean end
    check("the game still answers", val("'up'") == "up")
    for g in (A, B): g.send("BYE|left"); g.stop = True
    say("RESULT %d / %d" % (sum(R.RES), len(R.RES)))
main(sys.argv[1], sys.argv[2], " ".join(sys.argv[3:]))
