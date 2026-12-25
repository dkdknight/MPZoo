"""The names the files of the mod share, without the game: nothing is put in MPZ.Coop before coop.lua makes that table (no session could start in a
game just launched, 25/12/2026), what the other files ask of it exists, and no function of coop.lua is defined twice.   python names_test.py"""
import os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def check(n, c, i=''): RES.append(bool(c)); print('%s %-78s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
def read(p): return open(p, encoding='utf8').read().replace('\r\n', '\n')
def code(s): return re.sub(r'--[^\n]*', '', s)
dev = os.path.join(HERE, 'dev'); lua = re.search(r'\bLUA = [\[(](.*?)[\])]', read(os.path.join(HERE, '..', 'build_release.py')), re.S).group(1)
files = [f for f in re.findall(r"'(\w+)'", lua) if os.path.exists(os.path.join(dev, f + '.lua'))]; check('the files of the mod are found', len(files) > 15 and 'coop' in files, files)
src = {f: code(read(os.path.join(dev, f + '.lua'))) for f in files}; c = src['coop']; made = re.search(r'^MPZ\.Coop = \{', c, re.M).start()
early = [l for l in c[:made].split('\n') if re.match(r'(MPZ\.Coop\.|local \w+ = MPZ\.Coop\.)', l)]; check('nothing is put in MPZ.Coop before it is made', not early, early)
known = set(re.findall(r'(\w+) =', c[made:c.index('\n', made)])) | set(x for f in src.values() for l in re.findall(r'(MPZ\.Coop\.\w+(?:, *[\w.]+)*) =[^=]', f) for x in re.findall(r'MPZ\.Coop\.(\w+)', l))
asked = {(f, x) for f, s in src.items() for x in re.findall(r'MPZ\.Coop\.(\w+)', s)}; lost = sorted('%s: %s' % x for x in asked if x[1] not in known); check('what is asked of MPZ.Coop exists', not lost, lost)
d = re.findall(r'^(HD\.\w+|H\.\w+) = function', c, re.M); twice = sorted({x for x in d if d.count(x) > 1}); check('no function of coop.lua is defined twice', not twice, twice)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
