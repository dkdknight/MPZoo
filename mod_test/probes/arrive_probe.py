"""What the real game allows for an animal to appear in another player's zoo WITHOUT a load of the zoo. One game, one zoo opened as host (a COPY; nothing is
saved over it), no guest. Answers, one by one:
 1 names: every function the game offers on animals, facilities, the planet hub and the zoo database (one that writes genes or an animal's record?)
 2 record: what can be read of an animal (genes, grades, age, sex, colour morph, name)
 3 unknown: CreateAnimalInTradeCentreFromGUID with an id this game does not know (what a guest would get for the host's new animal)
 4 twin: CreateAnimalInHabitatAtTransform, then how far the new one can be made like the first (name, look), what differs, what it costs
 5 again: can the twin be boxed and removed like any animal, does the game still answer
Same preparation as realgame_test.py.   py arrive_probe.py <save number> <mode> <expected zoo name>   Steps 3 and 4 may crash the game: it is a test."""
import os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "real_game"))
from realgame_test import *
FIRST = "local H=W.animalsDataHelpers local e for _,x in pairs(H:GetAllAnimalEntities(H.AnimalListType_Habitat)) do if W.animals:IsAlive(x) then e=x break end end if not e then return 'no animal' end "
DUMP = """local function D(v,d) d=d or 0 if type(v)~='table' then return tostring(v) end if d>3 then return '..' end local r={} for k,x in pairs(v) do r[#r+1]=tostring(k)..'='..D(x,d+1) end table.sort(r) return '{'..table.concat(r,',')..'}' end """
READ = DUMP + """local function R(e) local A,r=W.animals,{} for _,f in ipairs({'EntityIDToAnimalGUID','GetSpecies','GetName','GetGender','GetAge','GetAgeStatus','GetAgeQuarterForUI','GetGenes','GetGeneticGrades','GetColourMorphString','GetAppearanceColourValue','GetAppearancePatternValue','GetAssignedHabitatEntityID','GetCurrentLocationType','IsInfertile','GetWelfare'}) do
local ok,v=pcall(function() return A[f](A,e) end) r[#r+1]=f..'='..(ok and D(v) or 'ERR '..tostring(v):sub(1,60)) end return table.concat(r,'\\n') end """
W = "local W=api.world.GetWorldAPIs() "
def names():
    for api in ("animals", "facilities", "franchise", "habitat", "park", "animalsDataHelpers"):
        say(api, lua(W + "local r,s={},W.%s local n=0 while type(s)=='table' and n<4 do for k,v in pairs(s) do if type(v)=='function' then r[#r+1]=tostring(k) end end local m=getmetatable(s) s=m and m.__index n=n+1 end table.sort(r) return table.concat(r,' ')" % api, 8))
    say("planetHub", lua("local r={} for k,v in pairs(api.planetHub) do r[#r+1]=tostring(k) end table.sort(r) return table.concat(r,' ')", 8))
def main(n, mode, zoo):
    row = [x for x in lua(SAVES, 10).split(" ## ") if x.startswith("%s |" % n)]
    if not row or zoo.lower() not in row[0].lower(): say("save", n, "is not", zoo, row); return
    lua("MPZ.cTestSave=api.save.CreateSaveSuspensionControl() MPZ.cTestSave:SuspendAutosave(api.player.GetGameOwner(), nil, 'wait') return 'ok'")
    lua("MPZ.Lobby.Host(%s, nil, '%s') MPZ.Link.sPassword='' return 'ok'" % (n, mode), 10); until(lambda: val("MPZ.Link.sRole") == "host", 15); time.sleep(2); ui("start")
    check("the zoo is open", until(lambda: val("MPZ.bSession", 4) == "true", 400, 3)); time.sleep(5)
    cash = lambda: val("api.world.GetWorldAPIs().money:GetCash()", 4)
    names()
    say("record of an animal:\n" + lua(W + READ + FIRST + "return R(e)", 8))
    say("unknown id:", lua(W + "MPZ.pt=api.entity.CreateRequestCompletionToken() local ok,r=pcall(function() return W.facilities:CreateAnimalInTradeCentreFromGUID('12345678-1234-1234-1234-123456789abc', MPZ.pt) end) return tostring(ok)..' '..tostring(r)", 8)); time.sleep(4)
    check("the game still answers after an unknown id", val("1", 6) == "1")
    c0 = cash()
    say("twin:", lua(W + DUMP + FIRST + """local A=W.animals local h=A:GetAssignedHabitatEntityID(e) local ok,r=pcall(function() return W.facilities:CreateAnimalInHabitatAtTransform(h, A:GetGender(e), A:GetAgeStatus(e)==0 and 0 or 1, A:GetSpecies(e), W.transform:GetTransform(e)) end)
MPZ.ptw=ok and r and r.nEntityID MPZ.ptk=ok and r and r.completionToken return tostring(ok)..' '..D(r)""", 10))
    until(lambda: val("MPZ.ptk and api.entity.HaveRequestsCompleted(MPZ.ptk)", 4) == "true", 60, 2); time.sleep(3)
    say("cash before and after:", c0, cash()); say("the twin as made:\n" + lua(W + READ + "return R(MPZ.ptw)", 8))
    say("made alike:", lua(W + FIRST + """local A,r=W.animals,{} for _,p in ipairs({{'SetName','GetName'},{'SetAppearanceColourValue','GetAppearanceColourValue'},{'SetAppearancePatternValue','GetAppearancePatternValue'}}) do
local ok,v=pcall(function() local x=A[p[2]](A,e) A[p[1]](A,MPZ.ptw,x) return x end) r[#r+1]=p[1]..' '..tostring(ok)..' '..tostring(v) end return table.concat(r,'; ')""", 8)); time.sleep(2)
    say("the twin afterwards:\n" + lua(W + READ + "return R(MPZ.ptw)", 8))
    say("boxed, then removed:", lua(W + "local A=W.animals local a=pcall(A.BoxAnimal,A,MPZ.ptw) local b=pcall(A.UnboxAnimal,A,MPZ.ptw) local c=pcall(A.RemoveAnimal,A,MPZ.ptw) return tostring(a)..tostring(b)..tostring(c)", 8)); time.sleep(5)
    check("the game still answers", val("1", 6) == "1")
if __name__ == "__main__": main(sys.argv[1], sys.argv[2], " ".join(sys.argv[3:]))
