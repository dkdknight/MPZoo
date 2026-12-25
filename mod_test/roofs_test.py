"""The roofs of the habitats, without the game: what the tool asks a change list is told by the name of the habitat, a roof that only follows its
fence is not, and nothing of a change list is kept once it is told, or once the zoo is left.      python roofs_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []; s = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read().replace('\r\n', '\n')
def check(n, c, i=''): RES.append(bool(c)); print('%s %-86s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''HD, C, MPZ, bStop, bRemote, GONE = {}, {}, {}, false, false, 0
f9 = function(x) return string.format("%.9g", x) end
enc = function(v) if type(v) ~= "table" then return type(v):sub(1, 1) .. tostring(v) end local r = {} for k, x in pairs(v) do r[#r + 1] = tostring(k) .. "=" .. enc(x) end table.sort(r) return "t" .. table.concat(r, ";") end
ROOF, DATA = { [105] = 205 }, { [205] = { sRoofType = "Net", nSagFactor = 0.5, tFlexiColours = { 7 } } }
W = { habitat = { GetHabitats = function() return { 105, 106 } end, GetHabitatIDFromEntityID = function(_, e) return e - 100 end },
  habitatboundary = { GetRoof = function(_, e) return ROOF[e] end, GetRoofChangeListData = function(_, e) return DATA[e] end, GetRoofHabitat = function(_, e) return e - 200 end } }
api = { world = { GetWorldAPIs = function() return W end } }
IDX = { AddRoof = function() return "added" end, ChangeRoof = function() end, RemoveRoof = function() end, Clear = function() end,
  GetHabitatEntityIDsForChangedRoofs = function(b) return b.tC or {} end, GetRemovedRoofEntityIDs = function(b) return b.tR or {} end, GetRemovedAttachableProps = function() return {} end }
function list(t) return setmetatable(t or {}, { __index = IDX, __gc = function() GONE = GONE + 1 end }) end
NAMES = { [5] = "h5", [6] = "h6" }''')
i = s.index('HD.tRoofs, HD.tRoofHook = {}, nil\n'); j = s.index('-- what the numbers of the habitats are in every game'); L.execute(s[i:j])
i = s.index('  if HD.tRoofHook then for k, f in pairs(HD.tRoofHook)'); end1 = s[i:s.index('\n', i)]; end2 = '  HD.tRoofs, C.roofs = {}, nil'; assert end2 in s
def told(): return L.eval('(function() local t = HD.roofList(B, NAMES) HD.roofForget(B) return t and HD.roofText(t) end)()')
L.execute('B = list() C.roofs(B) R = B:AddRoof(6, { sRoofType = "Net", nSagFactor = 0.2, tFlexiColours = { x = 3 } })'); r = told()
check('a roof laid: its data and its colours, by the name of its habitat', r == 'tdfxsx=n3;dnSagFactor=n0.2;dsRoofType=sNet;h=sh6;k=sA' and L.eval('R') == 'added', r)
L.execute('B = list() B:AddRoof(6, { sRoofType = "Net" }) B:Clear() B:RemoveRoof(5)'); r = told(); check('what was asked before the list was emptied is forgotten', r == 'th=sh5;k=sR', r)
L.execute('B = list({ tC = { [205] = 105 } })'); r = told(); check('a roof that only follows its fence: nothing to tell, no zoo asked for', r == '', r)
L.execute('B = list({ tC = { [205] = 105 } }) T = HD.roofList(B, NAMES) DATA[205].nSagFactor = 0.9'); r = L.eval('HD.roofText(T)'); check('a roof the game changed by itself: its new data', 'nSagFactor=n0.9' in r and 'k=sC' in r, r)
L.execute('B = list({ tR = { 205 } })'); r = told(); check('a roof taken away with a selection', r == 'th=sh5;k=sR', r)
L.execute('B = list({ tR = { 299 } })'); check('... one of a habitat nobody knows: the zoo goes instead', L.eval('HD.roofList(B, NAMES) == nil'))
L.execute('bRemote = true B = list() B:AddRoof(6, {}) bRemote = false'); check('what another player did is not noted', L.eval('#HD.tRoofs') == 0)
L.execute('for i = 1, 9 do B = list() B:AddRoof(6, {}) end'); check('lists that were never made: only the last ones are kept', L.eval('#HD.tRoofs') <= 4)
L.execute('B, T = nil, nil ' + end1.replace('HD.tRoofHook = nil end', 'HD.tRoofHook = nil end') + '\n' + end2); L.execute('collectgarbage() collectgarbage()')
n = L.eval('GONE'); L.execute('collectgarbage()'); check('the session ends: every change list is let go, and the functions of the game are its own again', n == 16 and L.eval('list():AddRoof(1) == "added" and #HD.tRoofs == 0'), n)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
