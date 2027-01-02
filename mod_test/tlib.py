"""Helpers shared by the unattended tests (autotest2.py, night.py): talk to the two games through the mod, no mouse or keyboard."""
import subprocess, sys, os, time, re
HERE = os.path.dirname(os.path.abspath(__file__)); IP = __import__('lanconf').PC2; D = "H:/Planete zoo 2/mod_test/dev/"
RES = []
ONE = int(os.environ.get('MPZ_ONLY_PC', '0'))   # 2: a test of one game runs with the game of PC 2 (solo_test.py, guest_test.py), and PC 1 is left free
ENV = dict(os.environ, PYTHONIOENCODING='utf-8:replace')   # child scripts print game text: never let an odd character stop them
try: sys.stdout.reconfigure(errors='replace')   # a stray character in a game's output must never stop an unattended run
except Exception: pass
def sh(a, timeout=None):
    try: return subprocess.run(a, capture_output=True, text=True, encoding='utf8', errors='replace', timeout=timeout, env=ENV).stdout
    except subprocess.TimeoutExpired as e: return (e.stdout or '') if isinstance(e.stdout, str) else 'TIMEOUT'
def lua(pc, code, wait=5):
    r = lua1(pc, code, wait)
    return lua1(pc, code, wait) if r[0] == 'NO REPLY' and 'Permission denied' in r[1] else r   # the game could not read the command: it did not run
def lua1(pc, code, wait):
    pc = ONE or pc
    out = sh([sys.executable, os.path.join(HERE, 'repl.py')] + (['@' + IP] if pc == 2 else []) + [code, str(wait)], timeout=wait + 20)
    m = re.findall(r'cmd\.lua -> (\w+) : (.*)', out)
    return (m[-1][1].strip() if m and m[-1][0] == 'true' else ('LUA ERROR ' + m[-1][1] if m else 'NO REPLY')), out
def val(pc, expr, wait=4): return lua(pc, 'return tostring(%s)' % expr, wait)[0]
def both(expr): return val(1, expr), val(2, expr)
def test_save(pc=1, name='test animaux', old=False):
    """the number, in the game's list, of the newest sandbox save of the test zoo: a career or another zoo saved since must not
    be taken (seen on 23/12/2026: after a career test, "save 1" was the career and a dozen tests failed). old: the first one
    ever saved, for the tests whose animals must behave as they did then (on 26/12/2026 a newer save had no animal that gets out). The saves the game makes by itself are left out: after
    a long test they are the zoo that test filled (seen on 26/12/2026: 5081 parts instead of 3154, a path and 71 plants where two tests build)"""
    r = val(pc, "(function() local hud=require('StartScreen.Shared.BaseStartScreenMode').GetCurrentMode().startScreenHUD if not hud.tAvailableSaves then hud:CacheSaveData() end local nBest=0 for i,tok in ipairs(hud.tAvailableSaves or {}) do local ok,d=pcall(function() return hud.parkLoadSaveManager:GetFlatSaveDataTableForSave(tok,i,1) end) if ok and type(d)=='table' and tostring(d.uiParkName):lower():find('%s',1,true) and d.sGameMode=='Sandbox' and api.save.GetSaveType(tok)~=api.save.GetIdentForSaveID(api.save.ID_ZooAutosave) then nBest=i if not %s then return i end end end return nBest end)()" % (name, 'true' if old else 'false'), 6)
    if not r.isdigit() or r == '0': print('   (no save of the zoo "%s" found on PC%d: the first one is taken) %s' % (name, pc, r[:80])); return '1'
    return r
def check(name, ok, detail=''):
    RES.append((name, bool(ok), detail)); print('%-4s %-56s %s' % ('PASS' if ok else 'FAIL', name, detail), flush=True); return bool(ok)
def alive(pc): return val(pc, "'up'", 3) == 'up'
PARTS = "(function() local P,n,s=api.world.GetWorldAPIs().placement,0,0 for id=1,30000 do local x=P:GetPartResourceName(id) if x then x=x:lower() n=n+1 for i=1,#x do s=(s+x:byte(i)*i)%1000000007 end end end return n..'/'..s end)()"
STATS = "(function() local s=MPZ.Coop.tStats return s.nOk..'/'..s.nRefused..'/'..s.nError end)()"
def same_parts(name):
    a, b = both(PARTS); return check(name, a == b and '/' in a, 'PC1 %s  PC2 %s' % (a, b))
def act(pc, what, pre=''):
    lua(pc, "%s MPZ.tLan={%s} return dofile('%st_lan1.lua')" % (pre, what, D), 4); time.sleep(2)
def summary(t0):
    n = sum(1 for _, ok, _ in RES if ok); print('\n%d / %d reussis en %d s' % (n, len(RES), time.time() - t0)); return n == len(RES)
