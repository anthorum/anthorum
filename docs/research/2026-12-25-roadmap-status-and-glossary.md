# Honest roadmap status and a glossary check

25 December 2026, task FAST.47. What exists, what we took, what we left. From a short search and general knowledge of the tools; none was installed.

| Tool | What it does | Took | Left |
|---|---|---|---|
| GitHub [linked issues](https://docs.github.com/en/search-github/searching-on-github/searching-issues-and-pull-requests) and closing keywords | A merged pull request closes the issue it names; search finds issues with a linked pull request | The id in a title is the link | Closing by itself: here one task often takes several pull requests or a check on a device |
| [pr-linked-issues-action](https://github.com/gpsgate/pr-linked-issues-action) | Finds the issues of one pull request in CI | Nothing | Our tasks are not GitHub issues; it also needs the network |
| [Vale](https://github.com/vale-cli/vale) and word lists such as [GitLab's](https://docs.gitlab.com/development/documentation/styleguide/word_list) | Checks prose for words to avoid or replace | A list of words in a file, checked in CI | It finds two words for one thing, not one word for several, and it doesn't pick the texts out of Dart code |

No code was copied.

Gaps closed: `tool/roadmap.py merged` names open tasks that merged work names; `tool/glossary.py` names each meaning of a word and fails when a new one appears.

Limits: `merged` sees only ids that a commit or pull request wrote down. The glossary knows only the words listed in `tool/glossary.json`, and it tells meanings apart by file and pattern, so a second meaning inside a listed file is not noticed.
