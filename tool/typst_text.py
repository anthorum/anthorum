"""Text as Typst source, for the workers that write notes (contact book, feeds, drop folder, audio)."""
import re


def string(text):
    """`text` as a Typst string."""
    return '"' + str(text).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def strings(values):
    """`values` as a Typst array of strings."""
    return "(" + "".join(string(v) + ", " for v in values) + ")"


def mark(text):
    """`text` as literal Typst: no character of it is markup."""
    return re.sub(r"""([\\#$*_`<>@=\[\]~/+"'-])""", r"\\\1", text)


def breaks(text):
    """Keeps the line breaks inside a paragraph."""
    return re.sub(r"(?<=\S)[ \t]*\n(?=[ \t]*\S)", " \\\n", text)
