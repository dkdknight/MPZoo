"""report_stats.py on a small log made here: two starts of the game, one of them stopped abruptly, over midnight.   python report_stats_test.py"""
import sys
import report_stats as R
LOG = """[23:50:00.000] boot.lua start, thread 1
[23:50:00.001] mod version 0.5.15, console -> 0
[23:51:00.000] SESSION start role=host version=0.5.15 park=Z
[23:52:00.000] LINK RELOAD for a player who arrives (1)
[23:52:00.000] LINK send to 1 RESYNC|BEGIN|Sandbox|a player joins, or the host asked -> 54
[23:52:40.000] LINK recv RESYNC|DONE
[00:02:40.000] LINK RELOAD 1 after 10 min of play (6.0 per hour), 1 for this reason: guest 1: the zoos differ
[00:02:40.000] LINK send to 1 RESYNC|BEGIN|Sandbox|guest 1: the zoos differ -> 54
[00:02:40.000] LINK send to 2 RESYNC|BEGIN|Sandbox|guest 1: the zoos differ -> 54
[00:03:20.000] LINK recv RESYNC|DONE
[00:08:20.000] STATE cash=1
[07:00:00.000] boot.lua start, thread 1
[07:00:00.001] mod version 0.5.15, console -> 0
[07:01:00.000] SESSION start role=host version=0.5.15 park=Z
[07:02:00.000] LINK send to 1 RESYNC|BEGIN|Sandbox|a player joins, or the host asked -> 54
[07:02:30.000] LINK peer 1 lost (silent)
[07:05:00.000] LINK everything is stopped, the game may close""".split("\n")
r = R.table("x", "me", LOG, True); w = r[0]; ok = n = 0
for k, v in dict(version="0.5.15", launches=2, open_min=23.3, world_min=21.3, together_min=15.0, reloads=1, reloads_per_h=4.0, loads=3, crashes=1, lost=1, unfinished=1, load_s=40, counter_min=10).items():
    n += 1; ok += w[k] == v; print("PASS" if w[k] == v else "FAIL", k, w[k], "" if w[k] == v else "expected %s" % v)
n += 1; c = len(r) == 1; ok += c; print("PASS" if c else "FAIL", "one line for the version")
print("%d / %d reussis" % (ok, n)); sys.exit(0 if ok == n else 1)
