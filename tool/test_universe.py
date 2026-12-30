"""The check that Typst Universe has our packages as they are here."""
import universe

DIAGRAM = universe.ROOT / universe.SOURCES[1]


def answers(base, files):
    served = {f"{base}/{path}": data for path, data in files.items()}
    return served.get


def places():
    name, version, files = universe.package(DIAGRAM)
    path = f"packages/preview/{name}/{version}"
    return files, f"{universe.PUBLISHED}/{path}", f"{universe.FORK}/{name}-{version}/{path}"


def test_every_source_is_a_package_without_its_tests():
    for source in universe.SOURCES:
        name, version, files = universe.package(universe.ROOT / source)
        assert name.startswith("anthorum") and version
        assert {"typst.toml", "README.md", "LICENSE", "lib.typ"} <= files.keys()
        assert not any(path.startswith("tests/") for path in files)
        assert b"/tests/" not in files["typst.toml"]


def test_same_files_are_up_to_date():
    files, published, branch = places()
    assert universe.check(DIAGRAM, answers(published, files)) == (None, "published")
    assert universe.check(DIAGRAM, answers(branch, files)) == (None, "waiting")


def test_a_changed_file_is_found():
    files, published, branch = places()
    old = {**files, "lib.typ": b"old"}
    problem, _ = universe.check(DIAGRAM, answers(published, old))
    assert "new version" in problem and "lib.typ" in problem
    problem, _ = universe.check(DIAGRAM, answers(branch, old))
    assert "behind" in problem and "lib.typ" in problem


def test_nothing_submitted_is_said():
    problem, state = universe.check(DIAGRAM, lambda url: None)
    assert state == "missing" and "not submitted" in problem


def test_no_answer_stops_no_release_but_a_difference_does(monkeypatch, capsys):
    def silent(url):
        raise TimeoutError("timed out")

    def result(get):
        check = universe.check
        with monkeypatch.context() as patch:
            patch.setattr(universe, "check", lambda folder: check(folder, get))
            return universe.main(["check"])

    assert result(silent) == 0
    assert "not compared" in capsys.readouterr().out
    assert result(lambda url: b"other") == 1
