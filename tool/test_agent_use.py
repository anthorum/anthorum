import json

import agent_use


def step(number, command, tokens):
    return json.dumps({"type": "assistant", "message": {
        "role": "assistant", "id": f"m{number}", "usage": {"input_tokens": tokens, "output_tokens": 5},
        "content": [{"type": "tool_use", "name": "Bash", "input": {"command": command}}]}})


def test_tools_are_told_apart_and_steps_counted_once():
    lines = [step(1, "tool/explore.sh --recall 'sync'", 100), step(1, "tool/explore.sh Vault", 100),
             step(2, "tool/explore.sh --tests", 160_000), step(3, "rg foo lib", 7), "not json"]
    one = agent_use.measure(lines)
    assert one["steps"] == 3 and one["peak"] == 160_000 and one["read"] == 160_107 and one["wrote"] == 15
    text = agent_use.table([one])
    assert "| decisions: recall | 1 of 1 | 1 |" in text and "| tests for a change | 1 of 1 | 1 |" in text
    assert "over 150,000: 1 of 1" in text and "| repo map | 1 of 1 | 1 |" in text


def test_only_a_command_counts_not_a_text_that_names_it():
    def used(command):
        return agent_use.measure([step(1, command, 1)])["used"]
    assert used("git commit -m 'explore.sh and tool/brief.py'") == {"other": 1}
    assert "repo map" not in used("cat > note <<'E'\ntool/explore.sh Vault\nE\ngit status")
    assert used("cd /x && ANSWERS=1 python3 tool/brief.py FAST.1")["brief"] == 1
    assert used("cd /x; ./tool/explore.sh --recall sync | head -5") == {"other": 1, "decisions: recall": 1}
    assert used("out=$(tool/explore.sh Vault)")["repo map"] == 1
    assert used("flutter test | tail -3")["read a file"] == 0
