#!/usr/bin/env python3
"""Turn D-MESH field-trial logs into a results table.

Copy two files from the SENDER iPhone (Files -> On My iPhone -> D-MESH) into one folder:
  dmesh_trials.csv          one row per test message (label, index, send time, battery)
  dmesh_delivery_log.json   the app's delivery log (CREATED / FORWARDED / DELIVERED events)

Then run:  python3 analyze_trials.py path/to/that/folder
Latency here is round-trip: send -> rescue station -> ACK back on the sender, timed on one clock.
"""
import csv, json, statistics, sys
from collections import defaultdict
from pathlib import Path

folder = Path(sys.argv[1] if len(sys.argv) > 1 else '.')
trials = list(csv.DictReader(open(folder / 'dmesh_trials.csv'), restkey='_extra'))
for t in trials:  # files started by older builds have no forcedVia header; the value sits in the extra column
    if not t.get('forcedVia') and t.get('_extra'):
        t['forcedVia'] = t['_extra'][0]
log = json.load(open(folder / 'dmesh_delivery_log.json'))
# Optional: only messages sent at or after a time on the trial day, e.g.  python3 analyze_trials.py <folder> 14:45
if len(sys.argv) > 2 and trials:
    import datetime as _dt
    first = _dt.datetime.fromtimestamp(int(trials[0]['sentAtMs']) / 1000)
    hh, mm = map(int, sys.argv[2].split(':'))
    since = first.replace(hour=hh, minute=mm, second=0).timestamp() * 1000
    trials = [t for t in trials if int(t['sentAtMs']) >= since]

delivered = {}
for e in log:
    if str(e.get('event', '')).lower() == 'delivered':
        mid = e['messageId']
        if mid not in delivered or e['timestamp'] < delivered[mid]['timestamp']:
            delivered[mid] = e

by_label = defaultdict(list)
for t in trials:
    by_label[t['label']].append(t)

def pct(xs, q):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(q * (len(xs) - 1))))]

order = ['NORELAY', '1HOP', '2HOP', '3HOP']
rows = []
for label in sorted(by_label, key=lambda l: order.index(l) if l in order else 99):
    ts = by_label[label]
    lat, hops = [], []
    for t in ts:
        d = delivered.get(t['messageId'])
        if d:
            lat.append(d['timestamp'] - int(t['sentAtMs']))
            hops.append(d.get('hopCount', 0))
    batt = [(int(t['sentAtMs']), float(t['batteryAtSend'])) for t in ts if t['batteryAtSend']]
    drain = ''
    if len(batt) >= 2 and batt[-1][0] > batt[0][0]:
        hours = (batt[-1][0] - batt[0][0]) / 3.6e6
        drain = f"{(batt[0][1] - batt[-1][1]) * 100 / hours:.1f}%/h"
    rows.append([label, len(ts), len(lat), f"{100 * len(lat) / len(ts):.0f}%",
                 f"{statistics.median(lat):.0f}" if lat else '-', f"{pct(lat, .9):.0f}" if lat else '-',
                 f"{statistics.mean(hops):.1f}" if hops else '-', drain or '-'])

head = ['Trial', 'Sent', 'Delivered', 'Delivery rate', 'Median RTT (ms)', 'p90 RTT (ms)', 'Mean hops', 'Battery drain']
widths = [max(len(str(r[i])) for r in rows + [head]) for i in range(len(head))]
line = lambda r: ' | '.join(str(c).ljust(w) for c, w in zip(r, widths))
print(line(head)); print('-+-'.join('-' * w for w in widths))
for r in rows: print(line(r))

# --- By the path messages actually took (needs app builds from 15 Nov 2026 onward; -1 = unknown) ---
by_path = defaultdict(list)
for t in trials:
    d = delivered.get(t['messageId'])
    forced = ' (forced)' if t.get('forcedVia') else ''
    key = 'not delivered' if not d else ('unknown' if d.get('hopCount', -1) < 0 else
          ('direct' if d['hopCount'] == 0 else f"{d['hopCount']} relay" + ('s' if d['hopCount'] > 1 else '') + forced))
    by_path[key].append(d['timestamp'] - int(t['sentAtMs']) if d else None)
print('\nBy actual path:')
for key in sorted(by_path, key=lambda k: (k == 'not delivered', k == 'unknown', k)):
    lat = [x for x in by_path[key] if x is not None]
    extra = f"  median RTT {statistics.median(lat):.0f} ms, p90 {pct(lat, .9):.0f} ms" if lat else ''
    print(f"  {key:14s} {len(by_path[key]):4d} messages{extra}")

with open(folder / 'dmesh_results.csv', 'w', newline='') as f:
    csv.writer(f).writerows([head] + rows)
print(f"\nSaved {folder / 'dmesh_results.csv'}")
