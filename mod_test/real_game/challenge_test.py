"""A zoo with little money, played as a challenge: one real game, one scripted guest. Money, loans, prices, staff, pause, time.
  py challenge_test.py <save number> <mode> <expected zoo name>      (needs as realgame_test.py; nothing is saved)"""
import sys, time, os, re
from realgame_test import *
class Player(Guest):
    sim = None
    def on(self, f):
        if f.startswith("SIM|"): self.sim = f.split("|")
        super().on(f)
P = "api.world.GetWorldAPIs().park"; M = "api.world.GetWorldAPIs().money"; S = "api.world.GetWorldAPIs().staff"
def cash(): 
    try: return float(val("string.format('%.2f',tonumber(tostring(" + M + ":GetCash())))"))
    except ValueError: return -1e9
def tell(m, c=None, sec=25):
    c = c or m.split("|")[0]; n = len(G.got); G.send(m)
    until(lambda: any(re.match("(OK|REFUSED|ERROR)\\|" + c, x) for x in G.got[n:]), sec, 0.3)
    r = [x for x in G.got[n:] if re.match("(OK|REFUSED|ERROR)\\|" + c, x)]; return r[0] if r else "no answer"
def heard(n, start, sec=8): until(lambda: any(x.startswith(start) for x in G.got[n:]), sec, 0.3); return [x for x in G.got[n:] if x.startswith(start)]
def agree(what, sec=8):
    ok = until(lambda: G.sim and abs(float(G.sim[3]) - cash()) < 400, sec); check(what, ok, (G.sim, cash()))
def main(n, mode, zoo):
    global G
    row = [x for x in lua(SAVES, 10).split(" ## ") if x.startswith("%s |" % n)]
    if not row or zoo.lower() not in row[0].lower(): say("save", n, "is not", zoo, row); return
    say("autosave suspended:", lua("MPZ.cTestSave=api.save.CreateSaveSuspensionControl() MPZ.cTestSave:SuspendAutosave(api.player.GetGameOwner(), nil, 'wait') return 'ok'"))
    lua("MPZ.Lobby.Host(%s, nil, '%s') MPZ.Link.sPassword='' return 'ok'" % (n, mode), 10)
    if not until(lambda: val("MPZ.Link.sRole") == "host", 20): say("no lobby"); return
    G = Player("Robot One", "robot1", 8); G.start(); time.sleep(3); G.send("LOBBY|READY|1"); time.sleep(2); ui("start")
    check("the zoo loads", until(lambda: G.zoos > 0 and not G.busy, 400, 3)); time.sleep(8); say("mode played:", val("MPZ.Link.GameMode()"))
    lua(M + ":SetUnlimitedCash(false) " + M + ":SetCash(50000) return 'ok'"); time.sleep(3)
    check("the guest is told: 50 000, not unlimited", G.sim and abs(float(G.sim[3]) - 50000) < 500 and G.sim[4] == "0", G.sim)
    # prices
    a0 = val(P + ":GetParkEntranceAdultTicketPrice()"); k = len(G.got); lua(P + ":SetParkEntranceAdultTicketPrice(1500) return 'ok'"); m = heard(k, "SET|park|SetParkEntranceAdultTicketPrice")
    check("ticket price of the host: told", m, G.got[k:][:4]); r = tell("SET|park|SetParkEntranceAdultTicketPrice|-|n1700")
    v = val(P + ":GetParkEntranceAdultTicketPrice()"); check("ticket price of the guest: set", r.startswith("OK") and v.startswith("1700"), (r, a0, v))
    r = tell("SET|park|SetParkOpenForGuests|-|b0"); v0 = val(P + ":IsParkOpenForGuests()"); tell("SET|park|SetParkOpenForGuests|-|b1"); v1 = val(P + ":IsParkOpenForGuests()")
    check("the zoo closed and opened by the guest", (v0, v1) == ("false", "true"), (r, v0, v1))
    # loans
    offers = [x.split("=") for x in val("(function() local on,r={},{} for _,l in pairs(%s:GetActiveLoansList()) do on[l.sLoanOfferID]=1 end for _,o in pairs(%s:GetLoanOffersList()) do if not on[o.sNameID] then r[#r+1]=o.sNameID..'='..tostring(o.nTotalLoan) end end table.sort(r) return table.concat(r,' ') end)()" % (M, M)).split() if "=" in x]
    say("loans offered:", offers)
    if offers:
        o, amount = min(offers, key=lambda x: float(x[1])); amount = float(amount); c0 = cash(); r = tell("SET|money|TakeLoanOffer|-|s" + o); time.sleep(2); c1 = cash()
        check("a loan the guest takes: paid once into the shared cash", r.startswith("OK") and 0.8 * amount < c1 - c0 < 1.2 * amount, (r, c0, c1, amount)); agree("... and both see it")
        r = tell("SET|money|SetLoanRepaymentAmount|%s|n0" % o); say("repayment:", r)
        lua(M + ":SetCash(%d) return 'ok'" % (amount * 3)); time.sleep(1.5); c0 = cash(); r = tell("SET|money|RepayLoan|" + o); time.sleep(2); c1 = cash()
        check("the guest pays it back", r.startswith("OK") and c0 - c1 > 0.7 * amount, (r, c0, c1)); say("closing:", tell("SET|money|CompletePaidLoan|" + o))
    lua(M + ":SetCash(50000) return 'ok'"); time.sleep(2)
    # staff
    at = val("(function() local r='0,3,0' for _,e in pairs(%s:GetParkEntrances() or {}) do local p=api.world.GetWorldAPIs().transform:CalculateWorldPosition(e) r=string.format('%%.2f,%%.2f,%%.2f',p:GetX(),p:GetY(),p:GetZ()) break end return r end)()" % P); say("entrance:", at)
    n0 = val("#(%s:GetAllStaffEntities() or {})" % S); r = tell("STAFF|HIRE|gtest-1|Keeper|%s|sRobot Keeper" % at, "STAFF"); time.sleep(3); n1 = val("#(%s:GetAllStaffEntities() or {})" % S)
    check("a keeper the guest hires", r.startswith("OK") and n1.isdigit() and int(n1) == int(n0) + 1, (r, n0, n1))
    e = "MPZ.StaffSync.Entity('gtest-1')"
    if r.startswith("OK"):
        k = len(G.got); lua("%s:SetStaffUIName(%s,'Boss Keeper') return 'ok'" % (S, e)); check("renamed by the host: told", heard(k, "STAFF|CALL|staff|SetStaffUIName|gtest-1"), G.got[k:][:4])
        r = tell("STAFF|CALL|staff|SetSalary|gtest-1|n900", "STAFF"); check("paid otherwise by the guest", r.startswith("OK"), r)
        r = tell("STAFF|CALL|staff|FireStaffMember|gtest-1|", "STAFF"); time.sleep(3); say("staff after the dismissal:", val("#(%s:GetAllStaffEntities() or {})" % S)); check("dismissed by the guest", r.startswith("OK"), r)
    # money that runs out
    lua(M + ":SetCash(100) return 'ok'"); time.sleep(1.5); x, y, z = (float(v) for v in at.split(",")); ok = False
    for d in (25, -25, 45, -45, 70):
        r = tell("PLACE|7001|PL_Wall_Plaster_01_Round_4x4|%.2f|%.2f|%.2f|0|0|1|0|1|0|1" % (x + d, y + 0.3, z + d)); ok = r.startswith("OK")
        if ok: break
    time.sleep(2); c = cash(); check("built by the guest with the last money: built here too, and paid", ok and -2000 < c < 100, (r, c)); agree("... the same cash for both")
    # pause and speed
    k = len(G.got); r1 = tell("SPEED|1|1"); t0 = G.sim and G.sim[1]; time.sleep(4); t1 = G.sim and G.sim[1]; r2 = tell("SPEED|0|3"); time.sleep(6); t2 = G.sim and G.sim[1]
    check("paused by the guest, then faster", r1.startswith("OK") and r2.startswith("OK") and abs(float(t1) - float(t0)) < 1.5 < float(t2) - float(t1), (r1, r2, t0, t1, t2))
    lua(M + ":SetCash(50000) return 'ok'"); time.sleep(45); agree("after a while at speed: the same cash for both"); say("cash after 45 s at speed:", cash()); tell("SPEED|0|1")
    lua(P + ":SetParkEntranceAdultTicketPrice(%s) return 'ok'" % a0)
    check("the zoo was never sent again", G.zoos == 1, G.zoos); check("the game still answers", val("'up'") == "up"); say("RESULT %d / %d" % (sum(RES), len(RES)))
    G.send("BYE|left"); time.sleep(1); G.stop = True
if __name__ == "__main__": main(*sys.argv[1:4])
