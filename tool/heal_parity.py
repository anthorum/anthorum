"""Parity of `tylog heal` against the Python planners (Wave 59). Prints counts only."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import app_paths  # noqa: E402

DETECTORS = ['empty-target', 'journal-date', 'literal-code', 'case-only', 'md-path', 'anchor', 'redirect',
             'same-name', 'create-page', 'needs-import', 'drop-link']


def _edits(plan, groups=None):
    return {(r['path'], r['old'], r['new']) for r in plan.get('repairs', [])
            if groups is None or r.get('group') in groups}


def python_tuples(detector, index, read_text, redirects=None):
    """Set of (path, old, new) the Python planner gives for [detector] (create-page: (title,))."""
    import dead_link_repair as repair
    import plain_names

    if detector in ('empty-target', 'case-only', 'md-path', 'anchor', 'redirect', 'drop-link'):
        plan = repair.plan_repairs(index, read_text, redirects or {})
        if detector == 'empty-target':
            return _edits(plan, {'empty'})
        if detector == 'case-only':
            return _edits(plan, {'case_only'})
        if detector == 'md-path':
            return _edits(plan, {'md_path'})
        if detector == 'anchor':
            return _edits(plan, {'anchor'})
        if detector == 'redirect':
            return _edits(plan, {'dead_id'})
        plan['_problems'] = index.get('problems', [])
        return _edits(repair.plan_drops(plan, read_text, ['suffix_id', 'dead_id']), {'dropped'})
    if detector == 'journal-date':
        return _edits(plain_names.plan_dates(index, read_text))
    if detector == 'literal-code':
        return _edits(plain_names.plan_literal(index, read_text, ['code', 'junk']))
    if detector == 'same-name':
        mapping = plain_names.same_page_map(index, read_text)
        return _edits(plain_names.plan_map(index, read_text, mapping))
    if detector == 'needs-import':
        return {(p.get('subject', ''), p.get('message', '')[len(repair.MARKER):], '')
                for p in index.get('problems', [])
                if p.get('code') == 'broken-link' and p.get('message', '').startswith(repair.MARKER)
                and plain_names.kind(p.get('message', '')[len(repair.MARKER):]) == 'iade_assets'}
    if detector == 'create-page':
        from dead_link_repair import MARKER
        rows = plain_names.rows(index, read_text)
        same = plain_names.same_page_map(index, read_text)
        excluded = {'damaged', 'iade_assets', 'journal_date', 'code', 'junk'}
        names = [r['name'] for r in rows if r['kind'] not in excluded and r['name'] not in same]
        return {(item['title'],) for item in plain_names.plan_pages(index, {'note': names}, '', '00000000-000000')}
    raise ValueError('unknown detector')


def dart_tuples(detector, records):
    """Set of (path, before, after) from the records of `tylog heal --json` for [detector]."""
    import re
    out = set()
    for record in records:
        evidence = record.get('evidence') or {}
        if detector == 'redirect' and not re.fullmatch(r'(?:md|obs|lsq)-[0-9a-f]+', str(evidence.get('target', ''))):
            continue
        edits = record.get('edits') or []
        if detector == 'needs-import' and not edits:
            out.add((record.get('subject', ''), evidence.get('target', ''), ''))
        elif detector == 'create-page':
            if evidence.get('title') is not None:
                out.add((evidence['title'],))
        else:
            out.update((e.get('path', ''), e.get('before', ''), e.get('after', '')) for e in edits)
    return out


def compare(python, dart):
    """(missing, extra) as sorted lists: in Python not in Dart, in Dart not in Python."""
    return sorted(python - dart), sorted(dart - python)


def main(argv=None):
    import argparse
    import datetime
    import json
    import shlex
    import shutil
    import subprocess
    import tempfile
    from pathlib import Path
    import dead_links

    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument('vault', nargs='?')
    parser.add_argument('--detector', choices=DETECTORS)
    parser.add_argument('--metrics', action='store_true')
    parser.add_argument('--compile', action='store_true')
    args = parser.parse_args(argv)
    if not args.vault:
        print('usage: heal_parity.py VAULT --metrics' if args.metrics else 'usage: heal_parity.py VAULT --detector D')
        return 2
    vault = os.path.abspath(args.vault)
    index = dead_links.load_index(os.path.join(vault, '_index', 'index.json'))

    def read_text(rel):
        with open(os.path.join(vault, rel), encoding='utf-8') as fh:
            return fh.read()

    report_dir = app_paths.dev_dir('heal-parity')
    os.makedirs(report_dir, mode=0o700, exist_ok=True)
    os.chmod(report_dir, 0o700)
    cli = shlex.split(os.environ.get('ANTHORUM_HEAL_CLI', 'dart run bin/anthorum.dart'))
    detectors = DETECTORS if args.metrics else [args.detector]
    stats = []
    for detector in detectors:
        temp = tempfile.mkdtemp(dir=str(report_dir))
        out_path = os.path.join(temp, 'out.json')
        try:
            proc = subprocess.run(cli + ['heal', vault, '--only', detector, '--json', out_path],
                                  cwd=os.path.join(os.path.dirname(__file__), '..', 'packages', 'anthorum_core'),
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
            if proc.returncode:
                print('refused')
                return 2
            with open(out_path, encoding='utf-8') as fh:
                records = json.load(fh)
            if isinstance(records, dict):  # real CLI wraps records with refused/broken
                records = records.get('records', [])
            py = python_tuples(detector, index, read_text, _load_redirects(vault))
            dart = dart_tuples(detector, records)
            missing, extra = compare(py, dart)
            stats.append((detector, len(py), len(dart), len(missing), len(extra), records))
            if missing or extra:
                report = report_dir / (detector + '.tsv')
                fd = os.open(report, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                with os.fdopen(fd, 'w', encoding='utf-8') as fh:
                    for side, values in (('python', missing), ('dart', extra)):
                        for item in values:
                            fh.write(side + '\t' + '\t'.join(map(str, item)) + '\n')
        finally:
            shutil.rmtree(temp, ignore_errors=True)

    if args.metrics:
        for detector, py_n, dart_n, _, _, _ in stats:
            print(f'{detector} {py_n} {dart_n}')
        print('broken_total ' + str(sum(1 for p in index.get('problems', []) if p.get('code') == 'broken-link')))
        records = [r for s in stats for r in s[5]]
        print('tier1 ' + str(sum(1 for r in records if r.get('tier') == 1 or r.get('tier') == 'tier1')))
        print('tier2 ' + str(sum(1 for r in records if r.get('tier') == 2 or r.get('tier') == 'tier2')))
        return 0

    detector, py_n, dart_n, missing_n, extra_n, records = stats[0]
    print('detector ' + detector)
    print(f'python {py_n} dart {dart_n}')
    print(f'missing {missing_n} extra {extra_n}')
    if args.compile:
        print('compile_regressions ' + str(_compile_regressions(vault, records, report_dir)))
    return 0 if missing_n == 0 and extra_n == 0 else 1


def _load_redirects(vault):
    import json
    from pathlib import Path
    latest = {}
    for path in sorted((Path(vault) / '_system' / 'decisions').glob('*.jsonl')):
        try:
            with path.open(encoding='utf-8') as fh:
                for line in fh:
                    try:
                        item = json.loads(line)
                    except ValueError:
                        continue
                    if item.get('source') == 'redirect' and item.get('action') == 'accepted' and item.get('target'):
                        latest[item.get('item', '')] = item['target']
        except OSError:
            pass
    return latest


def _compile_regressions(vault, records, report_dir):
    import os
    import shlex
    import shutil
    import subprocess
    import tempfile
    from pathlib import Path
    work = Path(tempfile.mkdtemp(dir=str(report_dir)))
    try:
        sysroot = Path(vault) / '_system'
        if sysroot.exists():
            shutil.copytree(sysroot, work / '_system', dirs_exist_ok=True)
        touched = {}
        for record in records:
            for edit in record.get('edits') or []:
                touched.setdefault(edit['path'], []).append((edit.get('before', ''), edit.get('after', '')))
        custom = os.environ.get('ANTHORUM_HEAL_TYPST')
        command = shlex.split(custom) if custom else ['typst', 'compile']
        regressions = 0
        for number, (rel, edits) in enumerate(touched.items()):
            source = Path(vault) / rel
            original = source.read_text(encoding='utf-8')
            changed = original
            for before, after in edits:
                changed = changed.replace(before, after)
            target = work / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            pdf = work / (str(number) + '.pdf')
            for content in (original, changed):
                target.write_text(content, encoding='utf-8')
                argv = command + ([str(target)] if custom else ['--root', str(work), str(target), str(pdf)])
                proc = subprocess.run(argv,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
                compiled = proc.returncode == 0
                if content == original:
                    before_ok = compiled
                elif before_ok and not compiled:
                    regressions += 1
        return regressions
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
