"""The HUD of a zoo is not kept alive once that zoo is left (dev/speed.lua), the game closed.   python speed_test.py"""
import os
from lupa.lua53 import LuaRuntime
L=LuaRuntime(); L.execute('''
HM={ChangeSimulationSpeedSettings=function(s,p,n) s.bPaused=p s.nTimeScaleIndex=n end,OnAdvanceWhileRunning=function() end,UpdateDisplay=function() end}
SENT={} CUR=nil
MPZ={log=function() end,Coop={H={},N={send=function(s) SENT[#SENT+1]=s return 1 end}}}
api={world={GetActive=function() return 1 end,GetScript=function() return {GetHUD=function() return CUR end} end}}
require=function() return HM end''')
s=open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'dev', 'speed.lua'), encoding='utf8').read()
L.globals().S=s
L.execute('''local f=assert(load(S)) f()
function hud() return setmetatable({}, {__index=HM,__gc=function() GONE=true end}) end
CUR=hud() CUR:OnAdvanceWhileRunning() assert(MPZ.Speed.hud==CUR)
CUR:ChangeSimulationSpeedSettings(false,2) assert(SENT[1]=="SPEED|0|2")
CUR=nil collectgarbage() collectgarbage() assert(GONE and MPZ.Speed.hud==nil)
f() local a=hud() a:OnAdvanceWhileRunning() CUR=hud() assert(MPZ.Coop.H.SPEED({"SPEED","1","3"})=="OK|SPEED|1|3") assert(CUR.bPaused and not a.bPaused)
MPZ.Speed.hud=nil MPZ.Speed.nGen=MPZ.Speed.nGen+1 print("speed ok",MPZ.Speed.nGen)''')
