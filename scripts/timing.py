"""Summarize a placed and routed design, preserving the raw JSON beside it."""
from collections import Counter
import json
from pathlib import Path
import re
import sys

target = sys.argv[1]
report = json.loads(Path(f'build/{target}.json.report').read_text())
mhz = min(item['achieved'] for item in report['fmax'].values())
print(f'PnR {target} Fmax={mhz:.3f} MHz')
for key, item in report['utilization'].items():
    if item['used']:
        print(f"PnR {key} {item['used']}/{item['available']}")
for path in report['critical_paths']:
    parts = Counter()
    for step in path['path']:
        parts[step['type']] += step['delay']
    print('PnR path', path['from'], path['to'], dict(parts))
if target == 'core':
    ns = float(re.search(r'cpu_ns=([\d.]+)', Path('build/8/bench.log').read_text())[1])
    for clocks in (46, 38):
        print(f'PnR clocks={clocks} CPU={ns} ns break_even={1000*clocks/ns:.3f} MHz '
              f'ideal_at_Fmax={1000*clocks/mhz:.3f} ns')
