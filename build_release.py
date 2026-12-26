"""Builds the MPZoo release archive: release/MPZoo-<version>.zip
  python build_release.py
Steps: native library (MSVC), content pack (Cobra Tools if third_party/cobra-tools is there, else the prebuilt mod/pack),
launcher (dotnet build, .NET Framework 4.8), then the archive:
  MPZoo.exe, README.txt, LISEZMOI.txt, LICENSE.txt
  files/game/mpzoo.dll                         -> next to PlanetZoo2.exe
  files/game/MPZoo/*.lua                       -> the mod's Lua files
  files/game/Win64/ovldata/MPZoo/Main.ovl ...  -> the content pack that starts the mod
Nothing of the game is in the archive."""
import os, re, shutil, subprocess, sys, zipfile
ROOT = os.path.dirname(os.path.abspath(__file__))
J = lambda *a: os.path.join(ROOT, *a)
# the Lua files the game loads at run time (the other files of mod_test/dev are test and probe scripts)
LUA = ['boot', 'link', 'session', 'coop', 'partset', 'anim', 'speed', 'simsync', 'staffsync', 'ratingsync', 'animalsync', 'setsync', 'zonesync', 'toursync', 'gamesync', 'healthsync', 'fencesync', 'skysync', 'exhibit', 'driftsync', 'gene', 'careersync', 'menu', 'lobby', 'report', 'ui', 'version']
def run(cmd, **kw):
    print('>', cmd if isinstance(cmd, str) else ' '.join(cmd)); r = subprocess.run(cmd, **kw)
    if r.returncode: sys.exit('FAILED: %s' % (cmd,))
version = re.search(r'"([^"]+)"', open(J('mod_test', 'dev', 'version.lua')).read()).group(1)
print('MPZoo', version)
# 1. checks that need no game: every Lua file compiles, no development path is left in what ships
try:
    import lupa
    L = lupa.LuaRuntime(); chk = L.eval('function(s, n) local f, e = load(s, n) return e end')
    for n in LUA:
        e = chk(open(J('mod_test', 'dev', n + '.lua'), encoding='utf8').read(), n)
        if e: sys.exit('Lua error: %s' % e)
except ImportError: print('lupa not installed: Lua syntax not checked')
for n in LUA:
    src = open(J('mod_test', 'dev', n + '.lua'), encoding='utf8').read()
    for i, line in enumerate(src.splitlines(), 1):
        if re.search(r'[A-Z]:[\\/]{1,2}\w', line) and 'global.MPZ_DLL or' not in line and not line.lstrip().startswith('--'):
            sys.exit('%s.lua:%d holds a path of the development PC: %s' % (n, i, line.strip()[:120]))
out = subprocess.run([sys.executable, J('mod_test', 'offline_test.py')], capture_output=True, text=True, encoding='utf8', errors='replace', env=dict(os.environ, PYTHONIOENCODING='utf-8:replace')).stdout
m = re.search(r'(\d+) / (\d+) reussis', out)
if not m or m.group(1) != m.group(2): sys.exit('offline tests failed:\n' + out[-1500:])
print('offline tests', m.group(0))
out = subprocess.run([sys.executable, J('mod_test', 'menu_test.py')], capture_output=True, text=True, encoding='utf8', errors='replace', env=dict(os.environ, PYTHONIOENCODING='utf-8:replace')).stdout
m = re.search(r'(\d+) / (\d+) reussis', out)
if not m or m.group(1) != m.group(2): sys.exit('menu tests failed:\n' + out[-1500:])
print('menu tests', m.group(0))
out = subprocess.run([sys.executable, J('mod_test', 'lobby_test.py')], capture_output=True, text=True, encoding='utf8', errors='replace', env=dict(os.environ, PYTHONIOENCODING='utf-8:replace')).stdout
m = re.search(r'(\d+) / (\d+) reussis', out)
if not m or m.group(1) != m.group(2): sys.exit('lobby tests failed:\n' + out[-1500:])
print('lobby tests', m.group(0))
# 2. native library
obj = J('release', 'obj'); os.makedirs(obj, exist_ok=True)
bat = os.path.join(obj, 'cl.bat')
vs = None
for y in ('18', '2022'):
    for ed in ('Community', 'Professional', 'Enterprise', 'BuildTools'):
        p = r'C:\Program Files\Microsoft Visual Studio\%s\%s\VC\Auxiliary\Build\vcvars64.bat' % (y, ed)
        if os.path.exists(p) and not vs: vs = p
if not vs: sys.exit('Visual Studio (C++ tools) not found')
open(bat, 'w', newline='\r\n').write('@echo off\ncall "%s" >nul 2>&1\ncd /d "%s"\ncl /nologo /O2 /LD /W3 /D_CRT_SECURE_NO_WARNINGS "%s" /Fe:mpzoo.dll /Fo:mpzoo.obj\n' % (vs, obj, J('mod_test', 'src', 'mpzoo.c')))
open(bat, 'a', newline='\r\n').write('if errorlevel 1 exit /b 1\ncl /nologo /O2 /LD /W3 /D_CRT_SECURE_NO_WARNINGS "%s" /Fe:mpzgene.dll /Fo:mpzgene.obj\n' % J('mod_test', 'src', 'mpzgene.c'))
run(['cmd.exe', '/c', bat])
# 3. content pack
ovl = J('mod', 'pack', 'MPZoo', 'Main.ovl'); cobra = J('third_party', 'cobra-tools', 'ovl_tool_cmd.py')
if os.path.exists(cobra):
    run([sys.executable, cobra, 'new', '-g', 'Planet Coaster 2', '-i', J('mod', 'pack_src', 'Main'), '-o', ovl, '-c', 'OODLE', '-f'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    b = bytearray(open(ovl, 'rb').read()); b[4] = 1; open(ovl, 'wb').write(b)   # the game only loads packs with this byte set
    print('content pack built,', len(b), 'bytes')
elif os.path.exists(ovl): print('Cobra Tools not found: using the prebuilt content pack')
else: sys.exit('no content pack: mod/pack/MPZoo/Main.ovl is missing and Cobra Tools is not in third_party/cobra-tools')
# 4. launcher
run(['dotnet', 'build', J('launcher', 'MPZoo.csproj'), '-c', 'Release', '-v:minimal', '-nologo', '-p:Version=' + re.match(r'[\d.]+', version).group(0)])
out = subprocess.run([sys.executable, J('mod_test', 'report_test.py'), os.path.join(obj, 'mpzoo.dll')], capture_output=True, text=True, encoding='utf8', errors='replace', env=dict(os.environ, PYTHONIOENCODING='utf-8:replace')).stdout
m = re.search(r'(\d+) / (\d+) reussis', out)
if not m or m.group(1) != m.group(2): sys.exit('report tests failed:\n' + out[-1500:])
print('report tests', m.group(0))
exe = r'H:\SteamLibrary\steamapps\common\Planet Zoo 2\PlanetZoo2.exe'; tested = int(re.search(r'nGameTested = (\d+)', open(J('mod_test', 'dev', 'lobby.lua'), encoding='utf8').read()).group(1))
if os.path.exists(exe) and os.path.getsize(exe) != tested: print('WARNING: the game on this PC (%d bytes) is not the one this version says it was tested with (%d): run the tests, then change nGameTested in lobby.lua' % (os.path.getsize(exe), tested))
# 5. archive
dist = J('release', 'dist', 'MPZoo')
if os.path.exists(J('release', 'dist')): shutil.rmtree(J('release', 'dist'))
g = os.path.join(dist, 'files', 'game')
os.makedirs(os.path.join(g, 'MPZoo')); os.makedirs(os.path.join(g, 'Win64', 'ovldata', 'MPZoo'))
shutil.copy(os.path.join(obj, 'mpzoo.dll'), g)
shutil.copy(os.path.join(obj, 'mpzgene.dll'), os.path.join(g, 'MPZoo'))   # (the genes of the animals made for another player's, gene.lua)
for n in LUA: shutil.copy(J('mod_test', 'dev', n + '.lua'), os.path.join(g, 'MPZoo'))
for n in ('Main.ovl', 'Manifest.xml'): shutil.copy(J('mod', 'pack', 'MPZoo', n), os.path.join(g, 'Win64', 'ovldata', 'MPZoo'))
shutil.copy(J('launcher', 'bin', 'Release', 'MPZoo.exe'), dist)
if os.path.exists(J('launcher', 'bin', 'Release', 'MPZoo.exe.config')): shutil.copy(J('launcher', 'bin', 'Release', 'MPZoo.exe.config'), dist)
shutil.copy(J('docs', 'README.txt'), dist); shutil.copy(J('docs', 'LISEZMOI.txt'), dist); shutil.copy(J('LICENSE'), os.path.join(dist, 'LICENSE.txt'))
out = J('release', 'MPZoo-%s.zip' % version)
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for d, _, fs in os.walk(dist):
        for f in sorted(fs):
            p = os.path.join(d, f); z.write(p, 'MPZoo/' + os.path.relpath(p, dist).replace('\\', '/'))
print('BUILD OK:', out, os.path.getsize(out), 'bytes')
