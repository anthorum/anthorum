# Compares a Repo map (tylog repo-map --out) with graphify extract --code-only.
# Usage: python3 -I graphify_parity.py map.json graphify-out/graph.json [N misses to show]
import json, sys, collections, re
CODE = {'dart','python','rust','javascript','typescript','go','kotlin','java','swift','c','cpp','csharp','ruby','php','lua','gdscript','shell','powershell'}
def compare(ours_path, gf_path, show=12):
    m = json.load(open(ours_path)); g = json.load(open(gf_path))
    lang = {f['path']: f['lang'] for f in m['files']}
    code = {p for p, l in lang.items() if l in CODE}
    nodes = {n['id']: n for n in g['nodes']}
    def is_file(n):
        sf = n.get('source_file') or ''
        return sf and (sf == n['label'] or sf.endswith('/' + n['label'])) and n.get('source_location') == 'L1'
    # imports
    gimp = set()
    for e in g['edges']:
        if e['relation'] not in ('imports', 'imports_from', 're_exports', 'exports'): continue
        s, t = nodes.get(e['source']), nodes.get(e['target'])
        if not s or not t: continue
        sf, tf = s.get('source_file'), t.get('source_file')
        if sf and tf and sf != tf and sf in code and tf in lang and is_file(t):
            gimp.add((sf, tf))
    oimp = set()
    for f in m['files']:
        if f['path'] not in code: continue
        for t in f.get('imports', []):
            if t.endswith('/'):
                for p in lang:
                    if p.startswith(t) and '/' not in p[len(t):]: oimp.add((f['path'], p))
            else: oimp.add((f['path'], t))
    # declarations
    def norm(label):
        return re.sub(r'\(.*\)$', '', label.strip()).lstrip('.')
    gdef = set()
    for e in g['edges']:
        s, t = nodes.get(e['source']), nodes.get(e['target'])
        if not s or not t: continue
        sf = t.get('source_file')
        if sf not in code: continue
        if e['relation'] in ('contains', 'defines') and is_file(s):
            if (t.get('metadata') or {}).get('kind') in ('bash_entrypoint',): continue
            gdef.add((sf, norm(t['label'])))
        elif e['relation'] == 'method' and lang.get(sf) == 'python' and is_file(nodes.get(e['source'], {})) is False:
            gdef.add((sf, norm(s['label']) + '.' + norm(t['label'])))
    odef = set()
    for f in m['files']:
        if f['path'] in code:
            for k, n, line in f.get('defs', []): odef.add((f['path'], n))
    def stats(a, b, name):
        both = a & b
        by = collections.defaultdict(lambda: [0, 0, 0])
        for x in a: by[lang[x[0]]][0] += 1
        for x in b: by[lang[x[0]]][1] += 1
        for x in both: by[lang[x[0]]][2] += 1
        out = [f'{name}: graphify {len(a)}, ours {len(b)}, both {len(both)}, '
               f'recall {len(both)/max(1,len(a)):.0%}, precision {len(both)/max(1,len(b)):.0%}']
        for l, (ga, ob, bo) in sorted(by.items(), key=lambda kv: -kv[1][0]):
            out.append(f'  {l:11} graphify {ga:6} ours {ob:6} recall {bo/max(1,ga):4.0%} precision {bo/max(1,ob):4.0%}')
        return out, a - b, b - a
    return stats(gimp, oimp, 'imports'), stats(gdef, odef, 'declarations')
if __name__ == '__main__':
    import random
    (io, im, ix), (do, dm, dx) = compare(sys.argv[1], sys.argv[2])
    print('\n'.join(io)); print('\n'.join(do))
    if len(sys.argv) > 3:
        random.seed(1)
        for name, s in [('missed imports', im), ('extra imports', ix), ('missed defs', dm), ('extra defs', dx)]:
            print('--', name); [print('  ', x) for x in random.sample(sorted(s), min(int(sys.argv[3]), len(s)))]
