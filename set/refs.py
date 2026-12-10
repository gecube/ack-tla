"""Resources whose ReadOne needs a spec field that a reference fills.

On delete the runtime ignores a reference it cannot resolve
(reconciler.go:606); for these resources the field then stays unset and
the generated ReadOne returns NotFound without calling AWS.

usage: python3 set/refs.py WORKDIR > set/refs.md   (WORKDIR as for classify.py,
after classify.py has written WORKDIR/classes.json)
"""
import collections
import json
import os
import re
import sys

W = sys.argv[1]
by = collections.defaultdict(list)
n = 0
for r in json.load(open(f'{W}/classes.json')):
    f = f"{W}/ack/{r['controller']}-controller/pkg/resource/{r['resource']}/references.go"
    if not os.path.exists(f):
        continue
    filled = set(re.findall(r'\bko\.(Spec\.[\w.]+)\s*=\s*', open(f).read()))
    both = [x.split('.', 1)[1] for x in r['fields'] if x in filled]
    if both:
        n += 1
        by[r['controller']].append(f"{r['resource']} ({', '.join(both)})")
print(f'{n} resources in {len(by)} controllers: ReadOne needs a spec field that a reference fills\n')
print('| controller | resources (field) |')
print('|---|---|')
for c in sorted(by):
    print(f"| {c} | {', '.join(by[c])} |")
