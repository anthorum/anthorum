# Compares a Repo map's Dart declarations and imports with the Dart analyzer's parse (dart_gold).
# Usage: python3 -I dart_parity.py map.json gold.json <repo dir> [N misses to show]
import json, sys, os, re, random, collections
ours = json.load(open(sys.argv[1])); gold = json.load(open(sys.argv[2])); root = sys.argv[3]
files = {f['path']: f for f in ours['files']}
pk = {}
for p in files:
    if p.endswith('pubspec.yaml'):
        m = re.search(r'^name:\s*(\w+)', open(os.path.join(root, p)).read(), re.M)
        if m: pk[m.group(1)] = os.path.dirname(p)
def res(src, uri):
    if uri.startswith('dart:'): return None
    if uri.startswith('package:'):
        pkg, _, rest = uri[8:].partition('/')
        if pkg not in pk: return None
        t = os.path.normpath(os.path.join(pk[pkg], 'lib', rest))
    elif ':' in uri: return None
    else: t = os.path.normpath(os.path.join(os.path.dirname(src), uri))
    return t if t in files else None
gi, oi, gd, od, gv = set(), set(), set(), set(), set()
for p, g in gold.items():
    f = files.get(p)
    if not f or f['lang'] != 'dart': continue
    for u in g['uris']:
        t = res(p, u)
        if t and t != p: gi.add((p, t))
    for d in g['defs']:
        (gv if d.startswith('var:') else gd).add((p, d.replace('var:', '')))
    for t in f.get('imports', []): oi.add((p, t))
    for k, n, l in f.get('defs', []): od.add((p, n))
def st(a, b, name):
    both = a & b
    print(f'{name}: gold {len(a)}, ours {len(b)}, both {len(both)}, recall {len(both)/max(1,len(a)):.1%}, precision {len(both)/max(1,len(b)):.1%}')
    return a - b, b - a
mi, xi = st(gi, oi, 'imports')
md, xd = st(gd, od, 'declarations (no top-level variables)')
print(f'top-level variables (not extracted): {len(gv)}, of them in ours {len(gv & od)}')
random.seed(2)
for n, s in [('missed imports', mi), ('extra imports', xi), ('missed defs', md), ('extra defs', xd)]:
    print('--', n, len(s)); [print('  ', x) for x in random.sample(sorted(s), min(int(sys.argv[4]) if len(sys.argv)>4 else 0, len(s)))]
