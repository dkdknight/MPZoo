"""The three benches of the release in one session, as release_test.py runs them, on the development files: the logs of both games are kept.
  python benches_test.py   (a session running)"""
import os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__)); n = k = 0
for s in ('autotest.py', 'autotest2.py', 'autotest3.py'):
    print('==', s, flush=True)
    p = subprocess.Popen([sys.executable, os.path.join(HERE, s)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding='utf8', errors='replace')
    for l in p.stdout:
        if re.match(r'(PASS|FAIL) ', l): n += 1; k += l.startswith('PASS'); print(l.rstrip(), flush=True)
    if p.wait() not in (0, 1): n += 1; print('FAIL %s stopped with code %s' % (s, p.returncode), flush=True)
print('%d / %d reussis' % (k, n)); sys.exit(0 if n and k == n else 1)
