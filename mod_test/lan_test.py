"""Automatic two-PC build test: each game plays local-player actions, then both states are compared.
python lan_test.py [pc2 ip]"""
import subprocess, sys, os, time, re
here=os.path.dirname(os.path.abspath(__file__)); ip=sys.argv[1] if len(sys.argv)>1 else __import__('lanconf').PC2
T="H:/Planete zoo 2/mod_test/dev/t_lan1.lua"
def lua(pc, code, wait=5):
    a=[sys.executable,os.path.join(here,'repl.py')]+(['@'+ip] if pc==2 else [])+[code,str(wait)]
    out=subprocess.run(a,capture_output=True,text=True,encoding='utf8',errors='replace').stdout
    return [l for l in out.splitlines() if ' LAN ' in l or 'cmd.lua' in l or ' COOP ' in l]
def act(pc, what, pre=''):
    t=time.time(); r=lua(pc, "%s MPZ.tLan={%s} return dofile('%s')"%(pre,what,T), 4)
    res=[l.split(' LAN ',1)[1] for l in r if ' LAN ' in l]
    print('PC%d %-62s -> %s'%(pc, what[:62], res[-1] if res else 'NO RESULT')); time.sleep(1.5); return res
def val(pc, expr): 
    r=lua(pc,'return tostring(%s)'%expr,4); return r[-1].split(' : ',1)[1] if r else None
find="local function f(p) for mine,peer in pairs(MPZ.Coop.IdsOf(1)) do if peer==p then return mine end end end "
act(1,"sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); a1=int(val(1,'MPZ.nLanPart'))
act(2,"sOp='PLACE',sName='FAC_Guest_Toilet',x=60,y=2.25,z=-470"); b2=int(val(2,'MPZ.nLanPart'))
act(1,"sOp='PLACE',sName='FAC_Guest_Toilet',x=80,y=2.25,z=-420"); c1=int(val(1,'MPZ.nLanPart'))
act(1,"sOp='MOVE',x=84,y=2.25,z=-424")
act(2,"sOp='MOVE',x=22,y=2.25,z=-384", find+"MPZ.nLanPart=f(%d)"%a1)     # PC2 moves the part PC1 placed
act(1,"sOp='DELETE'", find+"MPZ.nLanPart=f(%d)"%b2)                        # PC1 deletes the part PC2 placed
act(2,"sOp='DELETE'", find+"MPZ.nLanPart=f(%d)"%c1)                        # PC2 deletes a part PC1 placed and moved
print('stale delete sent by PC1 ->', lua(1,"MPZ.Coop.N.send('DELETE|999999') return 'sent'",3)[-1].split(' : ')[-1]); time.sleep(2)
for pc in (1,2): print('PC%d stats:'%pc, val(pc,"(function() local s=MPZ.Coop.tStats return 'sent='..s.nSent..' recv='..s.nRecv..' ok='..s.nOk..' refused='..s.nRefused..' error='..s.nError end)()"))
print(subprocess.run([sys.executable,os.path.join(here,'compare.py'),ip],capture_output=True,text=True,encoding='utf8',errors='replace').stdout)
