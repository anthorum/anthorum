"""The check before a release: features without a command or an agent tool (tool/release_check.py)."""
import release_check as r

DOORS = """const _missing = 'missing: FAST.35';

final List<Feature> features = [
  _feature('search', noCli: 'anthorum call search runs it', mcp: 'search'),
  _feature(
    'boards',
    noCli: _missing,
    noMcp: _missing,
  ),%s
];

final other = 1;
"""


def test_every_kind_of_reason_is_read():
    text = DOORS % """
  _feature('page rename', cli: 'rename-page', noMcp:
      'by design: a person '
      'does it'),"""
    assert r.gaps(text) == {
        ("search", "command"): "anthorum call search runs it",
        ("boards", "command"): "missing: FAST.35",
        ("boards", "agent tool"): "missing: FAST.35",
        ("page rename", "agent tool"): "by design: a person does it",
    }


def test_a_new_gap_stops_a_release_and_an_old_one_does_not():
    old = DOORS % ""
    assert r.doors(old, old) == ([], ["2 older gaps wait for their task"])
    faults, _ = r.doors(old, DOORS % "\n  _feature('rename', cli: 'rename-page', noMcp: 'missing: AB.1'),")
    assert len(faults) == 1 and "rename: no agent tool yet (missing: AB.1)" in faults[0]


def test_a_new_reason_without_a_task_is_said():
    faults, said = r.doors(DOORS % "", DOORS % "\n  _feature('join', cli: 'join-pages', noMcp: 'by design: x'),")
    assert faults == [] and "join: no agent tool, by design: x" in said


def test_the_real_list_is_read():
    text = (r.ROOT / r.DOORS).read_text(encoding="utf-8")
    assert len({name for name, _ in r.gaps(text)}) > 30
