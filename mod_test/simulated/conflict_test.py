"""Offline test: three players who place, move, delete AND undo on the same few objects at the same time (random_test.py, its hardest mix).
py conflict_test.py [first seed] [how many]"""
import sys
import random_test as R
a, n = (int(sys.argv[1]) if len(sys.argv) > 1 else 1), (int(sys.argv[2]) if len(sys.argv) > 2 else 50)
ok = loads = 0
for s in range(a, a + n):
    r = R.run(s, 120, 1, 6, 0); good = not any(r['diff']) and not r['crashes'] and all(x == 'idletrue' for x in r['state'])
    ok += good; loads += sum(r['loads'])
    if not good: print('FAIL seed %d: loads %s %s' % (s, r['loads'], (r['crashes'][:2], [len(d) for d in r['diff']], r['state'])), flush=True)
print('%d / %d, zoo loads %d' % (ok, n, loads)); sys.exit(ok != n)
