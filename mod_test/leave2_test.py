"""The co-op left with a plant in hand, in the middle of the actions of another player, on two PCs: by the guest, then by the
host. Once the tool is closed nothing may stay previewed, and the building tools must still work without the co-op.
    python leave2_test.py   (a game running through the lobby; the co-op is over afterwards)"""
import sys, time
from tlib import *
from water_test import ground
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
HAND = """local ok,err=pcall(function() local M=require('Editors.Scenery.ModeChangeRequestScenery') local m=M:new() m:Init()
 m:StartPlacingNewOnTerrainProp('Plant_Candelabra_Aloe_Medium_01', nil, false) m:PerformModeChange() end) return tostring(ok)..' '..tostring(err)"""
BP = """local ok,err=pcall(function() local M=require('Editors.Blueprint.ModeChangeRequestBlueprintPlacement') local m=M:new() m:Init()
 m:PlaceBlueprintFromPath('/run/Blueprints/HabitatProps/SHL_Rock_Small_01.blueprint') m:PerformModeChange() end) return tostring(ok)..' '..tostring(err)"""
CLOSE = """local ok,err=pcall(function() local M=require('Editors.Scenery.ModeChangeRequestSelectModePanel') local m=M:new() m:Init(false)
 m:PerformModeChange() end) return tostring(ok)..' '..tostring(err)"""
def previews(pc, want, sec=15):
    """waits until a preview is open (or none is), then looks again 3 s later: it must stay so"""
    t = time.time()
    while time.time() - t < sec:
        if val(pc, 'tostring(api.undo.IsPreviewingChangeList())') == want:
            time.sleep(3)
            return val(pc, 'tostring(api.undo.IsPreviewingChangeList())') == want
        time.sleep(1)
    return False
def place(pc, x, z):
    lua(pc, "MPZ.tLan={sOp='PLACE',sName='Plant_Candelabra_Aloe_Medium_01',x=%s,y=%s,z=%s} return dofile('%st_lan1.lua')" % (x, ground(pc, x, z), z, D), 4); time.sleep(6)
def series(pc, x, z, n=160):
    """edits of the ground put in the queue of that PC as if another player sent them, one after the other"""
    return lua(pc, "if not MPZ.Link.tPeers[1] then MPZ.Link.tPeers[1]={bHello=true, tLastRx=1e12} end MPZ.bNoTerBatch=true local q=MPZ.Coop.tInject "
               "for i=1,%d do local v=string.format('v%%.3f,%%.3f,%%.3f',%s+(i%%40)*0.5,%s,%s) q[#q+1]='TERRAIN|b1~b0~b0~b0~b0~i0~b0|AddPushPullWithLakeSupportToChangeList|z~z~'..v..'~n6~n-0.05~i0|h|||' "
               "if i%%4==0 then q[#q+1]='CKPT' end end return 'ok'" % (n, x, ground(pc, x, z), z), 4)[0]
x, z = 200.0, -20.0
for pc in (1, 2): lua(pc, HAND, 6)
time.sleep(6)
for pc in (1, 2): check('PC%d has a plant in hand' % pc, previews(pc, 'true'))
place(1, x + 40, z); place(2, x + 44, z)   # each game takes the preview of its tool away for that, and gives it back
for pc in (1, 2): check('PC%d: the tool has its preview back after an action of the other player' % pc, previews(pc, 'true', 30), val(pc, "'given back '..tostring(MPZ.Coop.tStats.nSusp or 0)"))
for pc, who in ((2, 'guest'), (1, 'host')):
    series(pc, x, z); time.sleep(2)
    left = val(pc, '#MPZ.Coop.tInject')
    r = lua(pc, "return MPZ.Link.Stop()", 5)[0]; time.sleep(3)
    check('the %s leaves the co-op in the middle of the actions of another player' % who, left.isdigit() and int(left) > 0 and val(pc, 'tostring(MPZ.bSession)') == 'false', '%s still waiting, %s' % (left, r))
    r = lua(pc, CLOSE, 5)[0]
    check('the %s closes the tool: nothing stays previewed' % who, previews(pc, 'false'), r)
    r = lua(pc, BP, 5)[0]
    check('the %s takes a blueprint in hand: the tool has its preview' % who, previews(pc, 'true'), r)
    lua(pc, CLOSE, 5); check('... and closes it: nothing stays previewed', previews(pc, 'false'))
    check('the game of the %s holds' % who, alive(pc))
    if not alive(pc): break
sys.exit(0 if summary(time.time()) else 1)
