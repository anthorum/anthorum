import json
import stat
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent))
import heal_parity  # noqa: E402


def test_compare_returns_sorted_missing_and_extra_and_empty_for_equal():
    assert heal_parity.compare(
        {('a', 'x', 'y'), ('b', 'x', 'y')},
        {('a', 'x', 'y'), ('c', 'x', 'y')},
    ) == ([('b', 'x', 'y')], [('c', 'x', 'y')])
    assert heal_parity.compare({('a', 'x', 'y')}, {('a', 'x', 'y')}) == ([], [])


def index_for(target, text, path='notes/a.typ', notes=None):
    return {
        'notes': notes or [{'id': 'a-id', 'title': 'A', 'aliases': [], 'path': path}],
        'problems': [{'code': 'broken-link', 'subject': path, 'message': 'unresolved link: ' + target}],
    }


def test_python_tuples_detector_planners():
    path = 'notes/a.typ'
    read = lambda _: 'x #tylog.ref-note("")[kept] y'
    index = index_for('', '', path)
    assert heal_parity.python_tuples('empty-target', index, read) == {
        (path, '#tylog.ref-note("")[kept]', 'kept')
    }

    read_date = lambda _: '#tylog.ref-note("2023-01-12 Thursday")[day]'
    assert heal_parity.python_tuples(
        'journal-date', index_for('2023-01-12 Thursday', '', path), read_date
    ) == {(path, '#tylog.ref-note("2023-01-12 Thursday")[day]', '#tylog.date-ref("2023-01-12")[day]')}

    notes = [{'id': 'paris-id', 'title': 'Paris', 'aliases': [], 'path': 'notes/paris.typ'}]
    read_paris = lambda _: '#tylog.ref-note("paris")[city]'
    assert heal_parity.python_tuples(
        'case-only', index_for('paris', '', path, notes), read_paris
    ) == {(path, '#tylog.ref-note("paris")[city]', '#tylog.ref-note("paris-id")[city]')}

    read_name = lambda _: '#tylog.ref-note("Maria Lopes")[person]'
    assert heal_parity.python_tuples(
        'create-page', index_for('Maria Lopes', '', path), read_name
    ) == {('Maria Lopes',)}

    read_asset = lambda _: '#tylog.ref-note("IADE/x.pdf")[paper]'
    assert heal_parity.python_tuples(
        'needs-import', index_for('IADE/x.pdf', '', path), read_asset
    ) == {(path, 'IADE/x.pdf', '')}


def test_dart_tuples_records_and_special_detectors():
    records = [
        {'edits': [
            {'path': 'a.typ', 'before': 'x', 'after': 'y'},
            {'path': 'b.typ', 'before': 'm', 'after': 'n'},
        ]},
        {'edits': [{'path': 'c.typ', 'before': 'p', 'after': 'q'}]},
    ]
    assert heal_parity.dart_tuples('empty-target', records) == {
        ('a.typ', 'x', 'y'), ('b.typ', 'm', 'n'), ('c.typ', 'p', 'q')
    }
    assert heal_parity.dart_tuples('needs-import', [
        {'subject': 'notes/a.typ', 'evidence': {'target': 'IADE/x.pdf'}, 'edits': []}
    ]) == {('notes/a.typ', 'IADE/x.pdf', '')}
    assert heal_parity.dart_tuples('create-page', [
        {'evidence': {'title': 'Maria Lopes'}, 'edits': []}
    ]) == {('Maria Lopes',)}
    assert heal_parity.dart_tuples('redirect', [
        {'evidence': {'target': 'md-3f9a'}, 'edits': [{'path': 'a', 'before': 'x', 'after': 'y'}]},
        {'evidence': {'target': 'plain-name'}, 'edits': [{'path': 'b', 'before': 'm', 'after': 'n'}]},
    ]) == {('a', 'x', 'y')}


def make_vault(tmp_path, text):
    vault = tmp_path / 'vault'
    (vault / '_index').mkdir(parents=True)
    (vault / 'notes').mkdir()
    (vault / 'notes/a.typ').write_text(text, encoding='utf-8')
    index = index_for('', text)
    (vault / '_index/index.json').write_text(json.dumps(index), encoding='utf-8')
    return vault


def stub_cli(tmp_path, records, exit_code=0):
    script = tmp_path / 'tylog-stub'
    payload = json.dumps(records)
    script.write_text(
        '#!/usr/bin/env python3\nimport json, sys\n'
        f'records = json.loads({payload!r})\n'
        "out = sys.argv[sys.argv.index('--json') + 1]\n"
        "open(out, 'w', encoding='utf-8').write(json.dumps(records))\n"
        f'sys.exit({exit_code})\n', encoding='utf-8'
    )
    script.chmod(0o755)
    return script


def run_main(monkeypatch, tmp_path, vault, records, exit_code=0):
    script = stub_cli(tmp_path, records, exit_code)
    monkeypatch.setenv('ANTHORUM_HEAL_CLI', str(script))
    monkeypatch.setenv('HOME', str(tmp_path / 'home'))
    return heal_parity.main([str(vault), '--detector', 'empty-target'])


def test_main_matching_output_and_no_tsv(tmp_path, monkeypatch, capsys):
    text = 'x #tylog.ref-note("")[kept] y'
    vault = make_vault(tmp_path, text)
    records = [{'edits': [{'path': 'notes/a.typ', 'before': '#tylog.ref-note("")[kept]', 'after': 'kept'}]}]
    assert run_main(monkeypatch, tmp_path, vault, records) == 0
    assert capsys.readouterr().out.splitlines() == [
        'detector empty-target', 'python 1 dart 1', 'missing 0 extra 0'
    ]
    assert not list((tmp_path / 'home').rglob('*.tsv'))


def test_main_mismatch_private_tsv_and_counts_only_stdout(tmp_path, monkeypatch, capsys):
    text = 'SECRET NOTE TEXT #tylog.ref-note("")[kept]'
    vault = make_vault(tmp_path, text)
    records = [{'edits': [{'path': 'notes/a.typ', 'before': 'wrong', 'after': 'value'}]}]
    assert run_main(monkeypatch, tmp_path, vault, records) == 1
    output = capsys.readouterr().out
    assert 'SECRET NOTE TEXT' not in output
    assert str(vault) not in output
    report_dir = heal_parity.app_paths.dev_dir('heal-parity')
    assert str(report_dir).startswith(str(tmp_path / 'home'))
    report = report_dir / 'empty-target.tsv'
    assert stat.S_IMODE(report_dir.stat().st_mode) == 0o700
    assert stat.S_IMODE(report.stat().st_mode) == 0o600


def test_main_refused_when_cli_exits_nonzero(tmp_path, monkeypatch, capsys):
    vault = make_vault(tmp_path, '#tylog.ref-note("")[kept]')
    assert run_main(monkeypatch, tmp_path, vault, [], exit_code=2) == 2
    assert 'refused' in capsys.readouterr().out


def test_main_metrics_counts_only(tmp_path, monkeypatch, capsys):
    vault = make_vault(tmp_path, '#tylog.ref-note("")[kept]')
    stub = stub_cli(tmp_path, [])
    monkeypatch.setenv('ANTHORUM_HEAL_CLI', str(stub))
    monkeypatch.setenv('HOME', str(tmp_path / 'home'))
    assert heal_parity.main(['--metrics', str(vault)]) == 0
    lines = capsys.readouterr().out.splitlines()
    assert len(lines) == len(heal_parity.DETECTORS) + 3
    assert [line.split()[0] for line in lines[:len(heal_parity.DETECTORS)]] == heal_parity.DETECTORS
    assert lines[-3].startswith('broken_total ')
    assert lines[-2].startswith('tier1 ')
    assert lines[-1].startswith('tier2 ')
    assert all(part.isdigit() for line in lines for part in line.split()[1:])


@pytest.mark.parametrize(('original', 'changed', 'expected'), [
    ('clean', 'clean', 0), ('clean', 'BROKEN', 1),
])
def test_main_compile_regressions(tmp_path, monkeypatch, capsys, original, changed, expected):
    vault = make_vault(tmp_path, original)
    script = stub_cli(tmp_path, [{
        'edits': [{'path': 'notes/a.typ', 'before': original, 'after': changed}]
    }])
    compiler = tmp_path / 'typst-stub'
    compiler.write_text(
        '#!/usr/bin/env python3\nimport pathlib, sys\n'
        "sys.exit(1 if 'BROKEN' in pathlib.Path(sys.argv[-1]).read_text() else 0)\n",
        encoding='utf-8'
    )
    compiler.chmod(0o755)
    monkeypatch.setenv('ANTHORUM_HEAL_CLI', str(script))
    monkeypatch.setenv('ANTHORUM_HEAL_TYPST', str(compiler))
    monkeypatch.setenv('HOME', str(tmp_path / 'home'))
    heal_parity.main([str(vault), '--detector', 'empty-target', '--compile'])
    assert f'compile_regressions {expected}' in capsys.readouterr().out
