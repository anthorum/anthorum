"""The two names a note may call the Typst helper by: `tylog` before the rename, `anthorum` after it.

Tools work on the old name and write a page back with the name it had. Same rules as
`packages/anthorum_core/lib/src/helper_name.dart`.
"""
import re

_FUNCTIONS = "note|ref-note|tag|task|date-ref|attachment|passage|document"
CALL = re.compile(rf"(#(?:show\s*:\s*)?)(tylog|anthorum)(?=\.(?:{_FUNCTIONS})(?![\w-]))", re.A)
# Inside other code a call has no `#`.
CODE = re.compile(rf"(?<![\w#./\\-])(tylog|anthorum)(?=\.(?:{_FUNCTIONS})\()", re.A)
IMPORT = re.compile(r'#import "/_system/(tylog|anthorum)\.typ" as \1(?![\w-])', re.A)


def _named(text, name):
    text = IMPORT.sub(f'#import "/_system/{name}.typ" as {name}', text)
    return CODE.sub(name, CALL.sub(lambda m: m[1] + name, text))


def old_names(text):
    return _named(text, "tylog")


def name_in(text):
    """The name the page imports the helper by."""
    found = IMPORT.search(text)
    return found[1] if found else "tylog"


def like(page, text):
    """`text` with the helper named as `page` names it."""
    return _named(text, name_in(page))
