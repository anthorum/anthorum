"""Build Anthorum design mockups in a running FigCraft app from JSON specs.

Run the live commands only from the session that owns FigCraft (it must run with its control channel):
  /Applications/FigCraft.app/Contents/MacOS/FigCraft --control 47321 \
    --automation-read-root <repo> --automation-write-root <repo>/design

  uv run --no-project python design/figcraft/build.py check [spec.json ...]   # offline
  uv run --no-project python design/figcraft/build.py dryrun                  # offline, simulated FigCraft
  uv run --no-project python design/figcraft/build.py screen specs/x.json [--png out.png]   # live, owner only
  uv run --no-project python design/figcraft/build.py all [--save]            # live, owner only
  uv run --no-project python design/figcraft/build.py audit [--queue|--check]  # offline: is the saved file current?
The one canonical FigCraft file is CANONICAL (design/figcraft/anthorum-screens.figcraft on main). Only `all --save`
writes it, from every spec; never Save As a copy from a worktree. Frames carry a stamp of their spec and the tokens;
`audit` lists the frames the saved file lacks or has from an older spec, `--queue` writes them to QUEUE, and
`--check` (CI) fails while QUEUE does not match the file.
Another repository draws its own screens with this file: FIGCRAFT_PROJECT names its folder, laid out like this one
(project.json, specs/, ../tokens/tokens.json). project.json sets name, file, pages and nav; see SPEC.md.
Spec format: design/figcraft/SPEC.md
Tokens: design/tokens/tokens.json.
"""
import glob, hashlib, json, math, os, re, socket, sys, zipfile
from tempfile import TemporaryDirectory
from unittest.mock import patch

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = int(os.environ.get("FIGCRAFT_PORT", "47321"))
H = 800  # default frame height (DryTransport image.place)
SIZES = {"phone": (360, 800), "desktop": (1280, 800), "desktop-tall": (1280, 1400), "desktop-xtall": (1280, 1800)}
PROJECT = os.path.abspath(os.environ.get("FIGCRAFT_PROJECT") or HERE)
CONF = {}
if PROJECT != HERE:
    with open(os.path.join(PROJECT, "project.json")) as _f:
        CONF = json.load(_f)
COL = CONF.get("name", "Anthorum")
DOC_NAME = f"{COL} Screens"
MODES = {"light": "Light", "dark": "Dark"}  # Light first: it is the collection's default mode
CANONICAL = os.path.join(PROJECT, CONF.get("file", "anthorum-screens.figcraft"))
QUEUE = os.path.join(PROJECT, "rebuild-queue.txt")
STAMP_KEY = "anthorum.spec"
OLD_STAMP_KEY = "tylog.spec"  # in files saved before the rename; still read, never written
PAGES = CONF.get("pages") or [
    "Databases", "Main pages", "Notes", "Sheets & Dialogs", "Components", "Foundations", "Alternatives"]

# ---------------------------------------------------------------- transport
_sock = _rf = None


_sent_token = []


def _token():
    path = os.path.expanduser(f"~/Library/Application Support/FigCraft/control/{PORT}.token")
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def raw(method, params=None, timeout_ms=None):
    global _sock, _rf
    if _sock is None:
        _sock = socket.create_connection(("127.0.0.1", PORT))
        _rf = _sock.makefile("rb")
    req = {"id": 1, "method": method, "params": params or {}}
    if _token() and not _sent_token:  # the app writes a per-port token file; send it on the first request
        req["token"] = _token()
        _sent_token.append(1)
    if timeout_ms:
        req["timeoutMs"] = timeout_ms
    _sock.sendall((json.dumps(req) + "\n").encode())
    r = json.loads(_rf.readline())
    if not r.get("ok"):
        raise RuntimeError(f"{method}: {r.get('error')}")
    return r.get("result")


def ex(command, params=None):
    return raw("engine.execute", {"command": command, "params": params or {}}, 300000)


def command_keys(doc):
    # Keep only the outer parameter list, dropping nested schemas and explanations.
    depth = 0
    outer = doc.lstrip().startswith("{")
    text = []
    for token in re.findall(r'"(?:\\.|[^"\\])*"|.', doc, re.S):
        if token in ("{", "[", "("):
            depth += 1
        elif token in ("}", "]", ")"):
            depth -= 1
            if outer and depth == 0:
                break
        elif depth == int(outer):
            text.append(token)
    return set(re.findall(r"(?:^|,|\s\|)\s*([A-Za-z_]\w*)", "".join(text)))


class DryTransport:
    def __init__(self, commands):
        self.keys = {row["id"]: command_keys(row["params"]) for row in commands}
        # node.set lists editable properties. Its envelope is omitted, and
        # inspect.readyForDev documents the devStatus key on node.set.
        if "node.set" in self.keys:
            self.keys["node.set"].update(("ids", "props"))
            if any("node.set {devStatus}" in row["params"] for row in commands):
                self.keys["node.set"].add("devStatus")
        self.calls, self.problems = [], {}
        self.pages = {"Page:0": "Page 1"}
        self.nodes, self.inherited = {}, set()
        self.component_sets, self.properties = {}, {}
        self.page = "Page:0"
        # The user's own document, saved to disk and open first, like the live app.
        self.documents = [{"id": 1, "name": "Working document", "path": "/dry/working.figcraft",
                           "dirty": False, "active": True}]

    PROPERTY_TYPES = ("boolean", "text", "instanceSwap", "variant", "slot")

    def check_property(self, p, layer, label):
        """A property needs a known type and, for text, a TEXT layer (FigCraft: text properties
        bind to text layers, so a label inside a nested instance cannot be one)."""
        name = f"property {p.get('name')!r}"
        if p.get("type") not in self.PROPERTY_TYPES:
            self.problems.setdefault(f"component.addProperty: {name} has type {p.get('type')!r}, "
                                     f"expected one of {'|'.join(self.PROPERTY_TYPES)}", label)
        if layer is None:
            return
        node = self.nodes.get(layer)
        if node is None and isinstance(layer, str):  # a layer name inside the component
            stack = [self.nodes.get(p.get("id"), {"children": []})]
            while stack and node is None:
                top = stack.pop()
                node = next((c for c in top["children"] if c["name"] == layer), None)
                stack.extend(top["children"])
        if node is None:
            self.problems.setdefault(f"component.addProperty: {name} binds unknown layer {layer!r}", label)
        elif p.get("type") == "text" and node["type"] != "TEXT":
            self.problems.setdefault(f"component.addProperty: {name} is a text property bound to "
                                     f"{node['type']} layer {node['name']!r}, not a text layer", label)

    def __call__(self, method, params, timeout_ms=None):
        assert method == "engine.execute", method
        return self.execute(params["command"], params["params"])

    def execute(self, command, p, label="document", refs=None):
        self.calls.append((command, p))
        node_id = f"Dry:{len(self.calls)}"
        if command not in self.keys:
            self.problems.setdefault(f"{command}: unknown command", label)
        else:
            for key in p.keys() - self.keys[command]:
                self.problems.setdefault(f"{command}: undocumented parameter {key!r}", label)

        if command == "command.batch":
            results, batch_refs = [], {}
            for cmd in p["commands"]:
                result = self.execute(cmd["command"], cmd.get("params", {}), p.get("label", label), batch_refs)
                results.append(result)
                if "as" in cmd:
                    batch_refs[cmd["as"]] = result
            return results

        def resolve(target):
            if refs is None or not isinstance(target, dict) or "$ref" not in target:
                return target
            result = refs[target["$ref"]]
            for field in target.get("field", "id").split("/"):
                result = result[int(field)] if isinstance(result, list) else result[field]
            return result

        if command == "doc.list":
            return [dict(d, index=i) for i, d in enumerate(self.documents)]
        if command == "doc.switch":
            if not 0 <= p["index"] < len(self.documents):
                self.problems.setdefault(f"doc.switch: no document at index {p['index']}", label)
            else:
                for i, d in enumerate(self.documents):
                    d["active"] = i == p["index"]
        if command == "file.new":
            for d in self.documents:
                d["active"] = False
            self.documents.append({"id": len(self.documents) + 1, "name": p.get("name", "Untitled"),
                                   "path": None, "dirty": True, "active": True})
            self.pages, self.page = {"Page:0": "Page 1"}, "Page:0"
        if command in ("file.save", "file.saveAs", "library.publish"):
            self.problems.setdefault(f"{command}: a rebuild must not save or publish", label)
        if command == "page.list":
            return [{"id": pid, "name": name} for pid, name in self.pages.items()]
        if command == "page.add":
            self.pages[node_id] = p["name"]
        if command == "page.rename":
            self.pages[p["id"]] = p["name"]
        if command == "page.select":
            self.page = p["id"]
        if command == "variable.create":
            return {"id": f"VariableID:{len(self.calls)}"}
        if command == "node.create":
            node = self.nodes[node_id] = {"id": node_id, "name": p.get("name", p["type"]),
                                          "type": p["type"].upper(), "page": self.page, "children": []}
            parent = resolve(p.get("parent"))
            if parent in self.nodes:
                self.nodes[parent]["children"].append(node)
        if command in ("instance.create", "edit.duplicate"):
            copies = {}

            def clone(node, cid, kind):
                copies[node["id"]] = cid
                copy = self.nodes[cid] = dict(node, id=cid, type=kind)
                copy["children"] = [clone(child, f"{cid}:{i}", child["type"])
                                    for i, child in enumerate(node["children"])]
                self.inherited.update(child["id"] for child in copy["children"])
                return copy

            if command == "instance.create":
                clone(self.nodes[p["component"]], node_id, "INSTANCE")
            else:
                ids = [f"{node_id}:{i}" for i in range(len(p["ids"]))]
                for source, cid in zip(p["ids"], ids):
                    clone(self.nodes[resolve(source)], cid, "INSTANCE")
                return {"ids": ids, "map": copies}
        if command == "node.reparent":
            parent = resolve(p["parent"])
            self.nodes[parent]["children"].extend(self.nodes[resolve(t)] for t in p["ids"])
        if command == "node.set":
            for target in p.get("ids", []):
                tid = resolve(target)
                if tid in self.inherited:
                    self.problems.setdefault("node.set: cannot edit a layer inherited from a main component", label)
                if tid in self.nodes and "name" in p.get("props", {}):
                    self.nodes[tid]["name"] = p["props"]["name"]
        if command == "node.get":
            if p.get("outline"):
                return self.nodes[p["id"]]
            return {"absoluteBounds": {"y": 0, "height": 100}, "x": 0, "y": 0}
        if command == "node.find":
            ids = [n["id"] for n in self.nodes.values() if n["page"] == self.page
                   and p.get("name", "").casefold() in n["name"].casefold()
                   and n["type"] == p.get("type", n["type"]).upper()]
            return {"ids": ids[:p.get("limit", 100)], "total": len(ids)}
        if command == "component.combineVariants":
            self.component_sets.update(dict.fromkeys(p["ids"], node_id))
        if command == "component.addProperty":
            self.check_property(p, resolve(p.get("layer")), label)
            self.properties.setdefault(p["id"], []).append(
                {key: p[key] for key in ("type", "name", "default") if key in p})
        if command == "component.properties":
            return {"properties": self.properties.get(self.component_sets.get(p["id"], p["id"]), [])}
        if command == "inspect.componentCode":
            return {"connected": {"code": "Widget()"}}
        if command == "image.place":
            return {"id": node_id, "height": H}
        return {"id": node_id}


# ---------------------------------------------------------------- tokens
_TOKDIR = os.path.join(PROJECT, "..", "tokens")
TOKENS_JSON = os.path.join(_TOKDIR, "tokens.json")


with open(TOKENS_JSON) as _f:
    TOK = {k: v for k, v in json.load(_f).items() if k != "$schema"}
PALETTE = {k: (m["light"], m["dark"]) for k, m in TOK["palette"].items()}  # name -> (light, dark)
SPACING, RADII, ICON, SIZE = TOK["spacing"], dict(TOK["radius"], full=999), TOK["icon"], TOK["size"]
TAP = SIZE["minTapTarget"]
FONT = "Roboto"
STYLE = {400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold"}
TYPE = {k: (FONT, STYLE[t["weight"]], t["size"], t.get("height"), t.get("letterSpacing"))
        for k, t in TOK["type"].items()}
ICONS = {}
with open(os.path.join(HERE, "icons.txt")) as _f:
    for _line in _f:
        _n, _cp = _line.split()
        ICONS[_n] = int(_cp, 16)


def color(c):
    if c is None or c == "none":
        return "none"
    if isinstance(c, str) and c.startswith("#"):
        return c
    if c in PALETTE:
        return {"$var": f"{COL}/{c}"}
    raise ValueError(f"unknown colour token {c!r}")


def sp(v):
    """A spacing token name or a number."""
    return SPACING[v] if isinstance(v, str) else v


def padv(p):
    if isinstance(p, list):
        p = [p[0], p[1], p[0], p[1]] if len(p) == 2 else p
        if len(p) != 4:
            raise ValueError(f"pad takes 1, 2 or 4 values, got {p!r}")
        return [sp(x) for x in p]
    return sp(p)


def isz(v):
    return ICON[v] if isinstance(v, str) else v


def line_h(style):
    _, _, size, height, _ = TYPE[style]
    return size * (height or 1.2)


def text_props(style, col):
    return {"textStyle": f"Type/{style}", "fill": color(col)}


# ---------------------------------------------------------------- spec -> commands
class Emit:
    def __init__(self, mode="light"):
        self.cmds, self.n = [], 0
        self.mode = mode

    def ref(self):
        self.n += 1
        return f"n{self.n}"

    def create(self, typ, parent, name=None, props=None, text=None, w=None, h=None, **extra):
        r = self.ref()
        p = {"type": typ, "props": props or {}, "select": False, **extra}
        if parent is not None:
            p["parent"] = pref(parent)
        if name:
            p["name"] = name
        if text is not None:
            p["text"] = text
        if w is not None:
            p["width"] = w
        if h is not None:
            p["height"] = h
        self.cmds.append({"command": "node.create", "params": p, "as": r})
        self.cmds += bind_cmds({"$ref": r}, p["props"])
        return r


def pref(x):
    """A parent/target: an emit ref name, a ready {"$ref"} object, or a plain id."""
    return {"$ref": x} if isinstance(x, str) and re.fullmatch(r"n[0-9]+", x) else x


def size_props(node, pdir):
    """w/h -> sizingH/V. A number or a spacing name is fixed px, "tap" is size.minTapTarget, else fill|hug."""
    out = {}
    for key, axis in (("w", "H"), ("h", "V")):
        v = node.get(key)
        if v is None:
            continue
        v = TAP if v == "tap" else SPACING.get(v, v)
        if isinstance(v, (int, float)):
            out["width" if key == "w" else "height"] = v
            out["sizing" + axis] = "fixed"
        elif v not in ("fixed", "hug", "fill"):
            raise ValueError(f"{key} takes a number, a spacing name, tap, fill or hug, got {v!r}")
        else:
            out["sizing" + axis] = v
    return out


SPACE_AT = {v: k for k, v in SPACING.items()}
RADIUS_AT = {v: k for k, v in RADII.items()}
NUMBER_COLLS = [("Spacing", "spacing"), ("Radius", "radius"), ("Icon", "icon"), ("Size", "size")]
VARS = {}  # "Spacing/s16" -> variable id, while building
STATS = {"on": 0, "off": 0}


def bind_cmds(target, props):
    """variable.bind steps for gap / padding / corner radius values that sit on the token scales."""
    if not VARS:
        return []
    out = []

    def bind(field, value, coll, table):
        if not isinstance(value, (int, float)) or value == 0:
            return
        name = table.get(value)
        if name is None or f"{coll}/{name}" not in VARS:
            STATS["off"] += 1
            return
        STATS["on"] += 1
        out.append({"command": "variable.bind", "params": {"ids": [target], "field": field,
                                                           "variable": VARS[f"{coll}/{name}"]}})
    if "gap" in props:
        bind("gap", props["gap"], "Spacing", SPACE_AT)
    pad = props.get("padding")
    if pad is not None:
        sides = [pad] * 4 if isinstance(pad, (int, float)) else pad
        for field, v in zip(("paddingTop", "paddingRight", "paddingBottom", "paddingLeft"), sides):
            bind(field, v, "Spacing", SPACE_AT)
    cr = props.get("cornerRadius")
    if isinstance(cr, (int, float)):
        bind("cornerRadius", cr, "Radius", RADIUS_AT)
    return out


ALIGN = {"start": "min", "end": "max", "min": "min", "center": "center", "max": "max",
         "spaceBetween": "spaceBetween", "spaceAround": "spaceAround", "spaceEvenly": "spaceEvenly",
         "baseline": "baseline"}


def align(v):
    if v not in ALIGN:
        raise ValueError(f"unknown alignment {v!r}")
    return ALIGN[v]


def radius(v):
    v = RADII.get(v, v) if isinstance(v, str) else v
    if not (isinstance(v, (int, float)) or (isinstance(v, list) and len(v) == 4)):
        raise ValueError(f"radius must be n, [tl,tr,br,bl] or a radius token name, got {v!r}")
    if isinstance(v, list):
        v = [RADII.get(x, x) if isinstance(x, str) else x for x in v]
    return v


def frame_props(n, layout):
    p = {"fill": color(n.get("bg", "none")), "layout": layout,
         "gap": sp(n.get("gap", 0)), "padding": padv(n.get("pad", 0)),
         "mainAlign": align(n.get("main", "min")), "crossAlign": align(n.get("cross", "min"))}
    if "radius" in n:
        p["cornerRadius"] = radius(n["radius"])
    if "border" in n:
        p["stroke"] = color(n["border"])
        p["strokeWeight"] = n.get("borderW", 1)
        p["strokeAlign"] = "inside"
    if n.get("clip"):
        p["clip"] = True
    if n.get("abs"):
        p.update(absolute=True, x=n["abs"][0], y=n["abs"][1])
    if n.get("wrap"):
        p["wrap"] = True
        p["crossGap"] = sp(n.get("crossGap", n.get("gap", 0)))
    if "rotation" in n:  # a lifted (dragged) card
        p["rotation"] = n["rotation"]
    if "opacity" in n:
        p["opacity"] = n["opacity"]
    if "minH" in n:
        p["minHeight"] = TAP if n["minH"] == "tap" else n["minH"]
    return p


def emit(e, n, parent, pdir):
    if isinstance(n, str):
        n = {"t": "text", "v": n}
    fn = MACROS.get(n.get("t", "col"))
    if fn is None:
        raise ValueError(f"unknown node type {n.get('t')!r} in {json.dumps(n)[:200]}")
    return fn(e, n, parent, pdir)


def children(e, kids, parent, pdir):
    for k in kids or []:
        emit(e, k, parent, pdir)


def m_container(layout):
    def f(e, n, parent, pdir):
        p = frame_props(n, "horizontal" if layout == "h" else "vertical")
        p.update(size_props(n, pdir))
        if "w" not in n:
            p["sizingH"] = "fill" if pdir == "v" else "hug"
        if "h" not in n:
            p["sizingV"] = "hug"
        r = e.create("frame", parent, n.get("name", "Row" if layout == "h" else "Column"), p)
        children(e, n.get("c"), r, layout)
        return r
    return f


def m_text(e, n, parent, pdir):
    style = n.get("style", "bodyMedium")
    p = text_props(style, n.get("color", "onSurface"))
    if "fontSize" in n:  # text on a scaled canvas: the style's font at the size it is drawn
        fam, sty, size, height, spacing = TYPE[style]
        del p["textStyle"]
        p.update(text_style_value(fam, sty, n["fontSize"], height, spacing and spacing * n["fontSize"] / size))
    if n.get("align"):
        p["textAlign"] = n["align"]
    if n.get("maxLines"):
        p["maxLines"] = n["maxLines"]
    if "opacity" in n:
        p["opacity"] = n["opacity"]
    w = n.get("w", "fill" if pdir == "v" else "hug")
    if w == "hug":
        p["textAutoResize"] = "widthAndHeight"
    else:
        p["textAutoResize"] = "height"
        p.update(size_props({"w": w}, pdir))
    if "h" in n:
        p.update(textAutoResize="none", **size_props({"h": n["h"]}, pdir))
    if n.get("abs"):
        p.update(absolute=True, x=n["abs"][0], y=n["abs"][1])
    return e.create("text", parent, n.get("name"), p, text=str(n.get("v", "")))


# Reading-mode marks (lib/rich_editor/document_model.dart kHighlight*, annotationMarks in editor_spans.dart).
# Dark mode draws them 40% of the way from black, like _highlightColor; "selection" is Flutter's selection
# colour (primary at 40% over the surface).
MARK_TONES = {"yellow": "#FFF59D", "green": "#C8E6C9", "pink": "#F8BBD0", "blue": "#B3E5FC"}


def _mix(a, b, t):
    """a + (b - a) * t for #RRGGBB colours."""
    ca, cb = (tuple(int(x[i:i + 2], 16) for i in (1, 3, 5)) for x in (a, b))
    return "#" + "".join(f"{round(x + (y - x) * t):02X}" for x, y in zip(ca, cb))


def mark_fill(tone, mode):
    i = 0 if mode == "light" else 1
    if tone == "selection":
        return _mix(PALETTE["surface"][i], PALETTE["primary"][i], 0.4)
    if tone not in MARK_TONES:
        raise ValueError(f"unknown mark tone {tone!r}")
    return MARK_TONES[tone] if mode == "light" else _mix("#000000", MARK_TONES[tone], 0.4)


def m_mark(e, n, parent, pdir):
    """A run of reading text on a highlight: hugging frame with the mark colour, text inside."""
    p = frame_props({}, "horizontal")
    p.update(fill=mark_fill(n.get("tone", "yellow"), e.mode), sizingH="hug", sizingV="hug")
    r = e.create("frame", parent, n.get("name", "Mark"), p)
    m_text(e, {"t": "text", "v": n.get("v", ""), "style": n.get("style", "bodyLarge"),
               "color": n.get("color", "onSurface"), "w": "hug"}, r, "h")
    return r


def m_icon(e, n, parent, pdir):
    name = n.get("v") or n.get("name")
    cp = ICONS.get(name)
    if cp is None:
        raise ValueError(f"unknown Material icon {name!r}")
    size = isz(n.get("size", "base"))
    p = {"fontFamily": "Material Icons", "fontStyle": "Regular", "fontSize": size,
         "lineHeight": size, "fill": color(n.get("color", "onSurface")),
         "textAutoResize": "widthAndHeight"}
    if "opacity" in n:
        p["opacity"] = n["opacity"]
    return e.create("text", parent, n.get("layer", f"icon/{name}"), p, text=chr(cp))


def m_box(e, n, parent, pdir):
    p = {"fill": color(n.get("bg", "surfaceContainerHigh"))}
    if "radius" in n:
        p["cornerRadius"] = radius(n["radius"])
    if "border" in n:
        p.update(stroke=color(n["border"]), strokeWeight=n.get("borderW", 1), strokeAlign="inside")
    if "opacity" in n:
        p["opacity"] = n["opacity"]
    p.update(size_props({"w": n.get("w", 40), "h": n.get("h", 40)}, pdir))
    if n.get("abs"):
        p.update(absolute=True, x=n["abs"][0], y=n["abs"][1])
    return e.create("ellipse" if n.get("circle") else "rectangle", parent, n.get("name", "Box"), p)


def m_spacer(e, n, parent, pdir):
    if isinstance(n.get("size"), (int, float, str)):  # anything else = flexible Spacer()
        k = "h" if pdir == "v" else "w"
        return m_box(e, {"bg": "none", k: sp(n["size"]), ("w" if k == "h" else "h"): 1, "name": "Spacer"},
                     parent, pdir)
    p = {"fill": "none", "sizingH" if pdir == "h" else "sizingV": "fill"}
    p["sizingV" if pdir == "h" else "sizingH"] = "fixed"
    return e.create("frame", parent, "Spacer", p, w=1, h=1)


def m_divider(e, n, parent, pdir):
    p = {"fill": color(n.get("color", "outlineVariant"))}
    if pdir == "h":
        p.update(sizingV="fill", width=1, sizingH="fixed")
    else:
        p.update(sizingH="fill", height=1, sizingV="fixed")
    return e.create("rectangle", parent, "Divider", p)


# ---- small builders for node dicts (used inside macros)
def tx(v, style="bodyMedium", col="onSurface", **k):
    return dict(t="text", v=v, style=style, color=col, **k)


def ic(v, size="base", col="onSurface", **k):
    return dict(t="icon", v=v, size=size, color=col, **k)


def m_card(e, n, parent, pdir):
    """Outlined card: surfaceContainerLow, outlineVariant hairline, radius medium."""
    d = {"bg": "surfaceContainerLow", "border": "outlineVariant", "radius": "medium", "pad": "s12", "gap": "s8"}
    d.update({k: n[k] for k in ("bg", "border", "borderW", "radius", "pad", "gap", "w", "h", "clip", "opacity",
                                "main", "cross") if k in n})
    d.update(name=n.get("name", "Card"), c=n.get("c", []))
    return m_container("h" if n.get("dir") == "h" else "v")(e, d, parent, pdir)


BTN = {"filled": ("primary", "onPrimary", None), "tonal": ("secondaryContainer", "onSecondaryContainer", None),
       "outlined": ("none", "primary", "outline"), "text": ("none", "primary", None),
       "danger": ("error", "onError", None)}
BTN_ALIAS = {"primary": "filled", "secondary": "outlined", "outline": "outlined"}


def m_button(e, n, parent, pdir):
    """FilledButton / FilledButton.tonal / OutlinedButton / TextButton, 48 tall (min tap target)."""
    kind = BTN_ALIAS.get(n.get("kind", "filled"), n.get("kind", "filled"))
    if kind not in BTN:
        raise ValueError(f"button kind {n.get('kind')!r}")
    bg, fg, border = BTN[kind]
    kids = []
    if n.get("icon"):
        kids.append(ic(n["icon"], "dense", fg, layer="Icon"))
    kids.append(tx(n.get("v", ""), "labelLarge", fg, w="hug", name="Label"))
    d = {"name": n.get("name", f"Button/{kind}"), "bg": bg, "radius": "full", "h": "tap",
         "pad": [0, "s12" if kind == "text" else "s24"], "gap": "s8", "main": "center", "cross": "center",
         "w": n.get("w", "hug"), "c": kids}
    if border:
        d.update(border=border)
    if n.get("state") == "disabled":
        d["opacity"] = .38
    return m_container("h")(e, d, parent, pdir)


def m_fab(e, n, parent, pdir):
    """FloatingActionButton (56) or extended (icon + label)."""
    kids = [ic(n.get("icon", "add"), "base", "onPrimaryContainer", layer="Icon")]
    if n.get("v"):
        kids.append(tx(n["v"], "labelLarge", "onPrimaryContainer", w="hug", name="Label"))
    d = {"name": "FAB", "bg": "primaryContainer", "radius": "large", "h": 56, "pad": [0, "s16"], "gap": "s8",
         "main": "center", "cross": "center", "c": kids, "w": "hug" if n.get("v") else 56}
    return m_container("h")(e, d, parent, pdir)


def m_iconbtn(e, n, parent, pdir):
    d = {"name": n.get("name", "IconButton"), "w": "tap", "h": "tap", "main": "center", "cross": "center",
         "bg": n.get("bg", "none"), "radius": "full",
         "c": [ic(n.get("v"), n.get("size", "base"), n.get("color", "onSurfaceVariant"), layer="Icon")]}
    return m_container("h")(e, d, parent, pdir)


def m_chip(e, n, parent, pdir):
    """LibraryFilterChip (ChoiceChip): a 32 px pill inside a 48 px tap area."""
    sel = n.get("sel")
    fg = "onSecondaryContainer" if sel else "onSurfaceVariant"
    label = n.get("v", "") if n.get("count") is None else f"{n.get('v', '')} · {n['count']}"
    kids = ([ic(n["icon"], "small", fg, layer="Icon")] if n.get("icon") else []) + \
        [tx(label, "labelLarge", fg, w="hug", name="Label")] + \
        ([ic(n["trail"], "small", fg, layer="Remove")] if n.get("trail") else [])  # InputChip's delete button
    pill = {"t": "row", "name": "ChipBody", "h": 32, "radius": "small", "pad": [0, "s12"], "gap": "s8", "cross": "center",
            "bg": "secondaryContainer" if sel else "none", "border": "secondaryContainer" if sel else "outlineVariant",
            "c": kids}
    return m_container("h")(e, {"name": "Chip", "h": "tap", "cross": "center", "w": "hug", "c": [pill]},
                            parent, pdir)


PILL_TONE = {"secondary": ("secondaryContainer", "onSecondaryContainer"),
             "tertiary": ("tertiaryContainer", "onTertiaryContainer"),
             "primary": ("primaryContainer", "onPrimaryContainer"),
             "error": ("errorContainer", "onErrorContainer"),
             "neutral": ("surfaceContainerHighest", "onSurface")}


def m_pill(e, n, parent, pdir):
    """Select or relation value: small rounded label in a tonal colour. Not interactive on its own."""
    bg, fg = (n["bg"], n["color"]) if "bg" in n else PILL_TONE[n.get("tone", "secondary")]
    d = {"name": "Pill", "bg": bg, "radius": "small", "pad": ["s4", "s8"], "gap": "s4", "cross": "center",
         "w": n.get("w", "hug"),
         "c": ([ic(n["icon"], "inline", fg, layer="Icon")] if n.get("icon") else []) +
              [tx(n.get("v", ""), "labelMedium", fg, w="fill" if n.get("w") == "fill" else "hug", name="Label")]}
    return m_container("h")(e, d, parent, pdir)


def m_badge(e, n, parent, pdir):
    """Count badge: primary pill, labelSmall."""
    d = {"name": "Badge", "bg": n.get("bg", "primary"), "radius": "full", "pad": ["s4", "s8"], "cross": "center",
         "c": [tx(n.get("v", ""), "labelSmall", n.get("color", "onPrimary"), w="hug", name="Label")]}
    return m_container("h")(e, d, parent, pdir)


def m_input(e, n, parent, pdir):
    """Outlined text field (radius medium) with its label above; trail icon makes it a dropdown."""
    kids = []
    if n.get("label"):
        kids.append(tx(n["label"], "labelMedium", "onSurfaceVariant", name="Label"))
    val = n.get("v")
    focus = n.get("state") == "focus"
    field = {"t": "row", "name": "Field", "border": "primary" if focus else "outline" if n.get("state") != "error" else "error",
             "borderW": 2 if focus else 1, "radius": n.get("radius", "medium"), "minH": "tap", "pad": ["s8", "s16"], "gap": "s8", "cross": "center",
             "c": ([ic(n["icon"], "small", "onSurfaceVariant", layer="Icon")] if n.get("icon") else []) +
                  [tx(val or n.get("hint", ""), "bodyLarge", "onSurface" if val else "onSurfaceVariant",
                      w="hug" if n.get("cursor") else "fill", name="Value")] +
                  ([{"t": "box", "bg": "primary", "w": 2, "h": 24, "name": "Cursor"}, {"t": "spacer"}]
                   if n.get("cursor") else []) +
                  ([ic(n["trail"], "base", "onSurfaceVariant", layer="Trail")] if n.get("trail") else [])}
    kids.append(field)
    return m_container("v")(e, {"name": n.get("name", "Input"), "gap": "s4", "c": kids,
                                "w": n.get("w", "fill" if pdir == "v" else "hug"),
                                "opacity": .38 if n.get("state") == "disabled" else 1}, parent, pdir)


def m_avatar(e, n, parent, pdir):
    s = n.get("size", 40)
    inner = ic(n["icon"], "base", "onPrimaryContainer", layer="Icon") if n.get("icon") else \
        tx(n.get("v", "?"), "labelLarge", "onPrimaryContainer", w="hug", name="Initials")
    return m_container("h")(e, {"name": "Avatar", "bg": n.get("bg", "primaryContainer"), "radius": "full",
                                "w": s, "h": s, "main": "center", "cross": "center", "c": [inner]}, parent, pdir)


def m_tile(e, n, parent, pdir):
    """AppTile / ListTile: leading icon (24), title, optional two-line subtitle, trailing."""
    trail = n.get("trail")
    trail = trail if isinstance(trail, list) else ([trail] if trail else [])
    fg = "onSecondaryContainer" if n.get("selected") else "onSurface"
    kids = []
    if n.get("lead"):
        kids.append(ic(n["lead"], "base", "onSecondaryContainer" if n.get("selected") else "onSurfaceVariant",
                       layer="Leading"))
    body = {"t": "col", "name": "Text", "w": "fill", "gap": 0,
            "c": [tx(n.get("title", ""), "bodyLarge", fg, name="Title")]}
    if n.get("sub"):
        body["c"].append(tx(n["sub"], "bodyMedium", "onSurfaceVariant", maxLines=2, name="Subtitle"))
    kids.append(body)
    for t_ in trail:
        kids.append(t_ if isinstance(t_, dict) else
                    ic(t_, "base", "onSurfaceVariant") if t_ in ICONS else tx(t_, "labelSmall", "onSurfaceVariant", w="hug"))
    d = {"name": n.get("name", "Tile"), "minH": n.get("minH", 56), "pad": n.get("pad", ["s8", "s8"]), "gap": "s16", "cross": "center",
         "bg": "secondaryContainer" if n.get("selected") else n.get("bg", "none"), "radius": n.get("radius", "medium"), "c": kids,
         "w": n.get("w", "fill" if pdir == "v" else "hug"), "opacity": .38 if n.get("enabled") is False else 1}
    return m_container("h")(e, d, parent, pdir)


def m_switch(e, n, parent, pdir):
    on = n.get("on", True)
    d = {"name": "Switch", "bg": "primary" if on else "surfaceContainerHighest", "radius": "full", "w": 52, "h": 32,
         "pad": "s4", "main": "max" if on else "min", "cross": "center",
         "border": "primary" if on else "outline",
         "c": [{"t": "box", "circle": True, "bg": "onPrimary" if on else "outline", "w": 24, "h": 24, "name": "Thumb"}]}
    return m_container("h")(e, d, parent, pdir)


def m_checkbox(e, n, parent, pdir):
    on = n.get("on", False)
    return m_container("h")(e, {"name": "Checkbox", "bg": "primary" if on else "none",
                                "border": "primary" if on else "onSurfaceVariant", "borderW": 2, "radius": 2,
                                "w": 18, "h": 18, "main": "center", "cross": "center",
                                "c": [ic("check", "inline", "onPrimary", layer="Check")] if on else []}, parent, pdir)


def m_switchrow(e, n, parent, pdir):
    return m_tile(e, dict(n, trail=[{"t": "switch", "on": n.get("on", True)}]), parent, pdir)


def m_tabs(e, n, parent, pdir):
    """TabBar: titleSmall labels, 3 px primary indicator slot always reserved."""
    items, sel = n.get("items", []), n.get("sel", 0)
    kids = [{"t": "col", "name": f"Tab/{it}", "w": "fill", "h": "tap", "main": "center", "cross": "center",
             "c": [tx(it, "titleSmall", "primary" if i == sel else "onSurfaceVariant", align="center", name="Label"),
                   {"t": "box", "bg": "primary" if i == sel else "none", "w": "fill", "h": 3, "name": "Indicator"}]}
            for i, it in enumerate(items)]
    return m_container("h")(e, {"name": "Tabs", "c": kids, "w": "fill"}, parent, pdir)


def m_segmented(e, n, parent, pdir):
    """SegmentedButton: outlined pill row, selected segment secondaryContainer."""
    items, sel, icons = n.get("items", []), n.get("sel", 0), n.get("icons") or []
    labels = n.get("labels", True)  # False: icon-only segments (items name them, as tooltips do)
    kids = []
    for i, it in enumerate(items):
        on = i == sel
        fg = "onSecondaryContainer" if on else "onSurface"
        kids.append({"t": "row", "name": f"Segment/{it}", "w": "fill" if labels else "tap", "h": "tap",
                     "main": "center", "cross": "center", "gap": "s8", "bg": "secondaryContainer" if on else "none",
                     "pad": [0, 0] if labels else [0, "s12"],
                     "c": ([ic(icons[i], "dense", fg)] if i < len(icons) and icons[i] else []) +
                          ([tx(it, "labelLarge", fg, w="hug", name="Label")] if labels else [])})
    return m_container("h")(e, {"name": "Segmented", "radius": "full", "border": "outline", "clip": True,
                                "c": kids, "w": n.get("w", "fill" if pdir == "v" else "hug")}, parent, pdir)


def m_section(e, n, parent, pdir):
    """AppSection header: optional divider, labelMedium onSurfaceVariant title."""
    kids = []
    if n.get("divider", True):
        kids.append({"t": "divider"})
    kids.append({"t": "row", "name": "Title", "pad": ["s4", "s8"],
                 "c": [tx(n.get("v", ""), "labelMedium", "onSurfaceVariant", w="fill"),
                       *([tx(n["action"], "labelMedium", "primary", w="hug")] if n.get("action") else [])]})
    return m_container("v")(e, {"name": "AppSection", "gap": "s8", "c": kids}, parent, pdir)


def m_appbar(e, n, parent, pdir):
    """AppBar: 64 tall, optional leading icon button, titleLarge, trailing icon buttons."""
    kids = []
    if n.get("leading"):
        kids.append({"t": "iconbtn", "v": n["leading"], "name": "Leading", "color": n.get("leadingColor", "onSurface")})
    title = {"t": "col", "name": "Heading", "w": "fill", "pad": [0, 0, 0, 0 if kids else "s16"],
             "c": [({"t": "row", "name": "Title row", "gap": "s8", "cross": "center",  # dot: unsaved marker
                     "c": [tx(n.get("v", ""), n.get("titleStyle", "titleLarge"), w="hug", maxLines=1, name="Title"),
                           {"t": "box", "circle": True, "bg": "primary", "w": 8, "h": 8, "name": "Unsaved dot"}]}
                    if n.get("dot") else tx(n.get("v", ""), n.get("titleStyle", "titleLarge"), maxLines=1, name="Title"))] +
                  ([tx(n["sub"], "bodySmall", "onSurfaceVariant", name="Subtitle")] if n.get("sub") else [])}
    kids.append(title)
    acts = [a if isinstance(a, dict) else {"t": "iconbtn", "v": a} for a in n.get("actions", [])]
    kids.append({"t": "row", "name": "Actions", "cross": "center", "c": acts})
    return m_container("h")(e, {"name": "AppBar", "bg": "surface", "h": 64, "pad": [0, "s4"], "cross": "center",
                                "c": kids, "w": "fill"}, parent, pdir)


# Today is the top of the Journal, and Search is a place of its own (lib/widgets/primary_nav.dart).
NAV_TABS = CONF.get("nav") or [
    ("Journal", "event_note"), ("Library", "library_books"), ("Search", "search"), ("More", "more_horiz")]


def m_bottomnav(e, n, parent, pdir):
    """Material 3 NavigationBar: 80 tall, 64x32 indicator, labelMedium labels."""
    sel = n.get("sel")
    kids = []
    for label, icon in NAV_TABS:
        on = label == sel
        kids.append({"t": "col", "name": f"NavItem/{label}", "w": "fill", "cross": "center", "gap": "s4",
                     "c": [{"t": "row", "name": "Indicator", "w": 64, "h": 32, "main": "center", "cross": "center",
                            "radius": "full", "bg": "secondaryContainer" if on else "none",
                            "c": [ic(icon, "base", "onSecondaryContainer" if on else "onSurfaceVariant", layer="Icon")]},
                           tx(label, "labelMedium", "onSurface" if on else "onSurfaceVariant", align="center",
                              name="Label")]})
    return m_container("h")(e, {"name": "NavigationBar", "bg": "surfaceContainer", "h": 80, "pad": ["s12", "s8"],
                                "cross": "center", "c": kids, "w": "fill"}, parent, pdir)


def m_sheet(e, n, parent, pdir):
    """AppSheet: surfaceContainerLow, large top radius, handle, titleLarge, optional subtitle and trailing."""
    head = [{"t": "row", "name": "Title row", "cross": "center", "gap": "s8",
             "c": [tx(n.get("title", ""), "titleLarge", w="fill", name="Title"),
                   *([n["trailing"]] if n.get("trailing") else [])]}]
    if n.get("sub"):
        head.append(tx(n["sub"], "bodyMedium", "onSurfaceVariant", name="Subtitle"))
    kids = [{"t": "row", "name": "Handle", "main": "center",
             "c": [{"t": "box", "bg": "onSurfaceVariant", "w": 32, "h": 4, "radius": "small", "name": "Grabber",
                    "opacity": .4}]},
            {"t": "col", "name": "Header", "gap": "s4", "c": head},
            {"t": "col", "name": "Content", "gap": n.get("gap", "s8"), "c": n.get("c", []),
             **({"h": "fill", "clip": True} if n.get("h") else {})}]
    if n.get("footer"):  # pinned below the content, 16 above it
        kids.append({"t": "col", "name": "Footer", "pad": ["s16", 0, 0, 0], "c": n["footer"]})
    d = {"name": n.get("name", "Sheet"), **({"h": n["h"]} if n.get("h") else {}), "bg": "surfaceContainerLow", "radius": ["extraLarge", "extraLarge", 0, 0],
         "pad": n.get("pad", ["s12", "s16", "s24", "s16"]), "gap": "s12", "c": kids,
         "w": n.get("w", "fill" if pdir == "v" else "hug")}
    return m_container("v")(e, d, parent, pdir)


def m_dialog(e, n, parent, pdir):
    """AlertDialog: title, content, actions = Cancel (TextButton) then a FilledButton named for the action."""
    kids = []
    if n.get("icon"):
        kids.append(ic(n["icon"], "base", "secondary", layer="Icon"))
    kids.append(tx(n.get("title", ""), "headlineSmall", name="Title"))
    kids.append({"t": "col", "name": "Content", "gap": "s16", "c": n.get("c", [])})
    acts = []
    if n.get("cancel", "Cancel"):
        acts.append({"t": "button", "kind": "text", "v": n.get("cancel", "Cancel"), "name": "Cancel"})
    acts.append({"t": "button", "kind": "danger" if n.get("destructive") else "filled", "v": n["action"],
                 "name": "Action"})
    kids.append({"t": "row", "name": "Actions", "main": "max", "gap": "s8", "pad": ["s8", 0, 0, 0], "c": acts})
    d = {"name": n.get("name", "Dialog"), "bg": "surfaceContainerHigh", "radius": "extraLarge", "pad": "s24",
         "gap": "s16", "c": kids, "w": n.get("w", "fill")}
    return m_container("v")(e, d, parent, pdir)


def m_snackbar(e, n, parent, pdir):
    kids = [tx(n.get("v", ""), "bodyMedium", "onInverseSurface", w="fill", name="Message")]
    if n.get("action"):
        kids.append({"t": "row", "name": "Action", "h": "tap", "cross": "center", "pad": [0, "s8"],
                     "c": [tx(n["action"], "labelLarge", "inversePrimary", w="hug")]})
    return m_container("h")(e, {"name": "Snackbar", "bg": "inverseSurface", "radius": "small", "minH": "tap",
                                "pad": ["s4", "s16"], "cross": "center", "gap": "s8", "c": kids,
                                "w": n.get("w", "fill")}, parent, pdir)


def m_searchfield(e, n, parent, pdir):
    """AppSearchField: outlined (radius medium), search icon 20, hint."""
    kids = [ic("search", "small", "onSurfaceVariant", layer="Icon"),
            tx(n.get("v") or n.get("hint", "Search"), "bodyLarge",
               "onSurface" if n.get("v") else "onSurfaceVariant", w="fill", name="Hint")]
    if n.get("v"):
        kids.append(ic("close", "small", "onSurfaceVariant", layer="Clear"))
    return m_container("h")(e, {"name": "AppSearchField", "border": "outline", "radius": "medium", "h": "tap",
                                "pad": [0, "s12"], "gap": "s12", "cross": "center", "c": kids,
                                "w": n.get("w", "fill" if pdir == "v" else "hug")}, parent, pdir)


def m_toolbar(e, n, parent, pdir):
    """LibraryToolbar: search field + trailing buttons, then one chip row."""
    top = [{"t": "searchfield", "hint": n.get("hint", "Search"), "w": "fill"}] + \
        [{"t": "iconbtn", "v": i} for i in n.get("trailing", [])]
    kids = [{"t": "row", "name": "Search row", "cross": "center", "gap": "s4", "c": top}]
    if n.get("chips"):
        kids.append({"t": "row", "name": "Chips", "gap": "s8", "clip": True, "w": "fill",
                     "c": [dict(c, t="chip") if isinstance(c, dict) else {"t": "chip", "v": c} for c in n["chips"]]})
    return m_container("v")(e, {"name": "LibraryToolbar", "pad": ["s8", "s16"], "gap": "s4", "c": kids}, parent, pdir)


def m_emptystate(e, n, parent, pdir):
    """AppEmptyState: 48 icon, title, hint, optional action."""
    kids = [ic(n.get("icon", "inbox"), "large", "onSurfaceVariant", layer="Icon"),
            tx(n.get("title", ""), "titleMedium", align="center", name="Title"),
            tx(n.get("hint", ""), "bodyMedium", "onSurfaceVariant", align="center", name="Hint")]
    if n.get("action"):
        kids.append({"t": "button", "kind": "tonal", "v": n["action"]})
    return m_container("v")(e, {"name": "AppEmptyState", "pad": "s24", "gap": "s16", "cross": "center", "c": kids},
                            parent, pdir)


def m_statusbar(e, n, parent, pdir):
    return m_container("h")(e, {
        "name": "StatusBar", "h": 24, "pad": [0, "s16"], "cross": "center", "bg": n.get("bg", "surface"), "w": "fill",
        "c": [tx("9:41", "labelSmall", w="hug", name="Time"), {"t": "spacer"},
              ic("signal_cellular_alt", "inline"), ic("wifi", "inline"), ic("battery_full", "inline")]},
        parent, pdir)


def m_raw(e, n, parent, pdir):
    p = dict(n.get("props", {}))
    for k in ("fill", "stroke"):
        if k in p:
            p[k] = color(p[k])
    p.update(size_props(n, pdir))
    return e.create(n.get("type", "rectangle"), parent, n.get("name"), p, text=n.get("v"),
                    w=n.get("width"), h=n.get("height"))


# ---------------------------------------------------------------- app logo
LOGO_GRID = 100  # logo shapes are drawn on a 100 x 100 grid and scaled to the node's size
LOGO_PATH = re.compile(r"[MLHVCQZmlhvcqz]|-?[0-9]*\.?[0-9]+")


def logo_path(d, k):
    """Scale SVG path data by k. Absolute M L H V C Q Z only, so every number scales the same way."""
    out = []
    for tok in LOGO_PATH.findall(d):
        if tok.isalpha():
            if tok.islower() and tok != "z":
                raise ValueError(f"logo path: use absolute commands, not {tok!r}")
            out.append(tok)
        else:
            out.append(f"{float(tok) * k:g}")
    return " ".join(out)


def logo_paint(c):
    if c is None or c == "none":
        return "none"
    if c not in PALETTE:
        raise ValueError(f"logo colour {c!r} is not a palette token")
    return color(c)


def m_logo(e, n, parent, pdir):
    """App logo: a rounded tile (`bg`, corner `corner` x size) with shapes on a 100 grid.
    Shapes: {"k": "circle", "c": [x, y], "r"} | {"k": "rect", "x", "y", "w", "h", "r"} | {"k": "path", "d"};
    each takes `fill`, `stroke`, `sw` (stroke width) and `opacity`. Paths stroke with round caps and joins."""
    size = n.get("size", 160)
    k = size / LOGO_GRID
    p = {"fill": logo_paint(n.get("bg", "primary")), "cornerRadius": round(size * n.get("corner", .225), 2),
         "cornerSmoothing": .6, "clip": True}
    p.update(size_props({"w": size, "h": size}, pdir))
    tile = e.create("frame", parent, n.get("name", "Logo"), p)
    for i, s in enumerate(n.get("shapes", [])):
        sp_ = {"fill": logo_paint(s.get("fill", "none"))}
        if s.get("stroke"):
            sp_.update(stroke=logo_paint(s["stroke"]), strokeWeight=round(s.get("sw", 6) * k, 2),
                       strokeAlign="center", strokeCap="round", strokeJoin="round")
        if "opacity" in s:
            sp_["opacity"] = s["opacity"]
        name = s.get("name", f"{s['k']} {i + 1}")
        if s["k"] == "circle":
            (cx, cy), r = s["c"], s["r"]
            sp_.update(x=(cx - r) * k, y=(cy - r) * k)
            e.create("ellipse", tile, name, sp_, w=2 * r * k, h=2 * r * k)
        elif s["k"] == "rect":
            sp_.update(x=s["x"] * k, y=s["y"] * k, cornerRadius=s.get("r", 0) * k)
            e.create("rectangle", tile, name, sp_, w=s["w"] * k, h=s["h"] * k)
        elif s["k"] == "path":
            e.create("vector", tile, name, sp_, path=logo_path(s["d"], k), x=0, y=0)
        else:
            raise ValueError(f"unknown logo shape {s['k']!r}")
    return tile


# ---------------------------------------------------------------- database nodes
# One glyph per field type, the same in every frame.
FIELD_ICON = {"text": "short_text", "email": "mail", "select": "arrow_drop_down_circle", "multi": "checklist",
              "relation": "link", "date": "event", "checkbox": "check_box", "number": "tag", "url": "language"}
KIND_TONE = {"select": "secondary", "multi": "secondary", "relation": "tertiary"}
NOTION_TONES = ["secondary", "tertiary", "primary", "neutral"]
LABEL_W = 112  # label column of a field row (px)


def m_field(e, n, parent, pdir):
    """Record field row: label left; value, pill(s) or "+ add" right; optional lock and greyed state.
    style "notion": grey label with a type icon, 40 px rows, no card."""
    notion = n.get("style") == "notion"
    compact = n.get("style") == "compact"  # one line "label  value", 32 high
    kind, v = n.get("kind", "text"), n.get("v")
    if v in (None, "", []):
        val = tx("+ add", "bodyMedium", "onSurfaceVariant", name="Add")
    elif kind in KIND_TONE:
        vals = v if isinstance(v, list) else [v]
        def tone(x):  # notion style colours each value; the native style keeps one tone per kind
            t_ = "neutral" if n.get("greyed") else n.get("tone") or (NOTION_TONES[sum(map(ord, x)) % 4] if notion else KIND_TONE[kind])
            return "neutral" if n.get("onband") and t_ == "secondary" else t_  # keep pills visible on a selected band
        val = {"t": "row", "name": "Pills", "wrap": True, "gap": "s4", "w": "fill",
               "c": [{"t": "pill", "v": x, "tone": tone(x)} for x in vals]}
    elif kind == "checkbox":
        val = {"t": "checkbox", "on": bool(v)}
    else:
        val = tx(v, "bodyMedium", "onSurfaceVariant" if n.get("greyed") else
                 "primary" if kind in ("email", "url") else "onSurface", name="Value")
    label = [tx(n.get("label", ""), "bodyMedium" if notion else "labelMedium", "onSurfaceVariant", w="fill",
                name="Label")]
    if notion:
        # a locked field shows a lock in place of its type icon
        label.insert(0, ic("lock" if n.get("lock") else n.get("icon", FIELD_ICON.get(kind, "short_text")), "inline",
                           "onSurfaceVariant"))
    stack = n.get("stack")  # label above the value, for narrow cards (board columns)
    kids = [{"t": "row", "name": "Label", "w": "fill" if stack else 88 if compact else LABEL_W, "gap": "s8", "cross": "center", "c": label},
            {"t": "col", "name": "Value", "w": "fill", "c": [val]}]
    if stack:
        kids = [{"t": "col", "name": "Stack", "w": "fill", "gap": "s4", "c": kids},
                *([ic("lock", "inline", "onSurfaceVariant", layer="Lock")] if n.get("lock", n.get("greyed")) else [])]
        return m_container("h")(e, {"name": f"Field/{n.get('label', '')}", "pad": ["s8", 0], "gap": "s12",
                                    "cross": "center", "c": kids}, parent, pdir)
    if n.get("lock", n.get("greyed")) and not notion:
        kids.append(ic("lock", "inline", "onSurfaceVariant", layer="Lock"))
    if n.get("copy"):  # a page's details row: the value's copy button
        kids.append(ic("content_copy", "inline", "onSurfaceVariant", layer="Copy"))
    return m_container("h")(e, {"name": f"Field/{n.get('label', '')}", "minH": 32 if compact else 40 if notion else "tap",
                                "pad": ["s4" if notion or compact else "s8", 0], "gap": "s8" if compact else "s12", "cross": "center", "c": kids,
                                "bg": "surfaceContainerLow" if n.get("greyed") and not notion else "none"}, parent, pdir)


def m_recordcard(e, n, parent, pdir):
    """Title + fields. Native: card with hairline outline. Notion: no outline, hairline divider below."""
    notion = n.get("style") == "notion"
    head = [*([{"t": "checkbox", "on": bool(n["check"])}] if "check" in n else []),
            tx(n.get("title", ""), "titleMedium", w="fill", name="Title"),
            *([ic("lock", "inline", "onSurfaceVariant", layer="Lock")] if n.get("lock") else [])]
    kids = [{"t": "row", "name": "Title row", "gap": "s12", "cross": "center", "minH": "tap" if "check" in n else 0,
             "c": head},
            {"t": "col", "name": "Fields", "gap": 0, "c": [dict(f, t="field", style=n.get("style"), stack=n.get("stack"), onband=bool(n.get("selected"))) for f in n.get("fields", [])]}]
    sel = n.get("selected")
    if notion:
        if n.get("box"):  # board cards: B's rows inside a hairline outline
            return m_container("v")(e, {"name": "Record", "border": "outlineVariant", "radius": "medium",
                                        "bg": "surface", "pad": "s12", "gap": "s4", "c": kids}, parent, pdir)
        # flat group, full width; a selected record gets a full-width secondaryContainer band
        d = {"name": "Record", "pad": ["s8", "s16"], "gap": "s4", "c": kids,
             "bg": "secondaryContainer" if sel else "none"}
        return m_container("v")(e, {"name": "Record", "c": [d, {"t": "divider"}]}, parent, pdir)
    d = {"name": "Record", "bg": "surfaceContainerLow",  # selection: 2 px inside outline, geometry unchanged
         "border": "primary" if sel else "outlineVariant", "borderW": 2 if sel else 1, "radius": "medium", "pad": "s12", "gap": "s4", "c": kids,
         "w": n.get("w", "fill" if pdir == "v" else "hug")}
    return m_container("v")(e, d, parent, pdir)


def m_gridtable(e, n, parent, pdir):
    """Header row + rows. cols: [{title, w, pin?, lock?, greyed?}]; rows: lists of cells (text, node or list of
    nodes). lines: 1|2|3 fixes the row height, "auto" lets cells wrap and grow. The first column is pinned
    when its col has pin: true (a hairline closes it)."""
    cols, lines = n["cols"], n.get("lines", 1)
    row_h = None if lines == "auto" else max(TAP, math.ceil(line_h("bodyMedium") * lines) + 2 * SPACING["s12"])

    def cell(col, c, head=False):
        w = col.get("w", "fill")
        grey = col.get("greyed") and not head
        if head:
            glyph = "lock" if col.get("lock") else FIELD_ICON.get(col.get("kind", ""))
            inner = [*([ic(glyph, "inline", "onSurfaceVariant", layer="Type")] if glyph else []),
                     tx(c, "labelMedium", "onSurfaceVariant", w="fill", name="Header")]
        elif isinstance(c, dict):
            inner = [c]
        elif isinstance(c, list):
            inner = [{"t": "row", "wrap": True, "gap": "s4", "w": "fill", "c": c}]
        else:
            inner = [tx(c, "bodyMedium", "onSurfaceVariant" if grey else "onSurface", w="fill",
                        **({"maxLines": lines} if row_h else {}), name="Cell")]
        d = {"t": "row", "name": "Cell", "w": w, "pad": ["s12", "s12"], "gap": "s8", "cross": "center", "c": inner,
             "bg": "surfaceContainerLow" if grey else "none"}
        if head:
            d["h"] = "tap"
        elif row_h:
            d["h"] = row_h
        else:
            d["minH"] = "tap"
        return d

    def line(col, c, head=False):
        out = [cell(col, c, head)]
        if col.get("pin"):
            out.append({"t": "divider", "color": "outline"})
        elif n.get("vlines") and col is not cols[-1]:
            out.append({"t": "divider"})
        return out

    def row(vals, head=False, name="Row"):
        cells = [x for col, c in zip(cols, vals) for x in line(col, c, head)]
        d = {"t": "row", "name": name, "w": "fill", "c": cells, "bg": "surfaceContainerHigh" if head else "none"}
        if row_h and not head:
            d["h"] = row_h
        return d

    kids = [row([c["title"] for c in cols], head=True, name="Header row")]
    for r in n["rows"]:
        kids += [row(r), {"t": "divider"}]
    return m_container("v")(e, {"name": n.get("name", "GridTable"), "border": "outlineVariant", "radius": "medium",
                                "clip": True, "bg": "surface", "c": kids,
                                "w": n.get("w", "fill" if pdir == "v" else "hug")}, parent, pdir)


MACROS = {
    "col": m_container("v"), "row": m_container("h"), "card": m_card, "text": m_text, "icon": m_icon,
    "iconbtn": m_iconbtn, "button": m_button, "fab": m_fab, "chip": m_chip, "pill": m_pill, "badge": m_badge,
    "input": m_input, "tile": m_tile, "switchrow": m_switchrow, "switch": m_switch, "checkbox": m_checkbox,
    "tabs": m_tabs, "segmented": m_segmented, "section": m_section, "avatar": m_avatar, "divider": m_divider,
    "spacer": m_spacer, "box": m_box, "appbar": m_appbar, "bottomnav": m_bottomnav, "sheet": m_sheet,
    "dialog": m_dialog, "snackbar": m_snackbar, "searchfield": m_searchfield, "toolbar": m_toolbar,
    "emptystate": m_emptystate, "raw": m_raw, "field": m_field, "recordcard": m_recordcard,
    "gridtable": m_gridtable, "statusbar": m_statusbar, "logo": m_logo, "mark": m_mark,
}
# Nodes the Dart design system provides; the rest are design-only composites.
DS_NAME = {"tile": "AppTile", "section": "AppSection", "sheet": "AppSheet", "emptystate": "AppEmptyState",
           "searchfield": "AppSearchField", "toolbar": "LibraryToolbar", "chip": "LibraryFilterChip"}


# ---------------------------------------------------------------- spec lint
COLOR_KEYS = {"bg", "color", "border", "bodyBg", "statusBg", "leadingColor", "iconColor"}
SPACE_KEYS, RADIUS_KEYS = {"gap", "pad", "crossGap"}, {"radius"}


def lint(node, path="spec"):
    """Colours only by palette name; gap/pad/radius only by token name or an on-scale number."""
    errs = []
    if isinstance(node, list):
        for i, x in enumerate(node):
            errs += lint(x, f"{path}[{i}]")
    elif isinstance(node, dict):
        if node.get("t") == "raw":
            return errs
        for k, v in node.items():
            here = f"{path}.{k}"
            if k in COLOR_KEYS and isinstance(v, str) and v != "none" and v not in PALETTE:
                errs.append(f"{here}: colour {v!r} is not a palette token")
            elif k in SPACE_KEYS | RADIUS_KEYS:
                table = SPACING if k in SPACE_KEYS else RADII
                for x in (v if isinstance(v, list) else [v]):
                    if isinstance(x, str) and x not in table:
                        errs.append(f"{here}: unknown token {x!r}")
                    elif isinstance(x, (int, float)) and x != 0 and x not in table.values():
                        errs.append(f"{here}: {x} is not on the {'spacing' if k in SPACE_KEYS else 'radius'} scale")
            errs += lint(v, here)
    return errs


# ---------------------------------------------------------------- document
def page_ids():
    return {p["name"]: p["id"] for p in ex("page.list")}


def text_style_value(fam, sty, size, height, spacing):
    v = {"fontFamily": fam, "fontStyle": sty, "fontSize": size}
    if height:
        v["lineHeight"] = {"unit": "percent", "value": round(height * 100, 2)}
    if spacing:
        v["letterSpacing"] = {"unit": "pixels", "value": spacing}
    return v


def push_tokens():
    """tokens -> variables + text styles in the open (fresh) document. Fills VARS. Light is the default mode."""
    cmds, n = [{"command": "variable.createCollection", "params": {"name": COL, "modes": ["Light", "Dark"]}}], 0

    def var(params, code):
        nonlocal n
        n += 1
        cmds.append({"command": "variable.create", "params": params, "as": f"v{n}"})
        cmds.append({"command": "variable.update", "params": {
            "variable": {"$ref": f"v{n}", "field": "id"}, "codeSyntax": {"ANDROID": code}}})

    for k, (light, dark) in PALETTE.items():
        code = "warningColor(scheme)" if k == "warning" else f"Theme.of(context).colorScheme.{k}"
        if any(seed.lower() in k.lower() for seed in TOK.get("seeds", {})):  # a colour Material has no role for
            code = CONF.get("ownColours", "") + k
        var({"collection": COL, "name": k, "type": "color", "values": {"Light": light, "Dark": dark},
             "description": code}, code)
    for k, (fam, sty, size, height, spacing) in TYPE.items():
        cmds.append({"command": "style.create", "params": {
            "type": "text", "name": f"Type/{k}", "value": text_style_value(fam, sty, size, height, spacing),
            "description": f"textTheme.{k}"}})
    ex("command.batch", {"label": "Design tokens", "commands": cmds})
    cmds, names = [], []
    for coll, key in NUMBER_COLLS:
        cmds.append({"command": "variable.createCollection", "params": {"name": coll}})
        for k, v in TOK[key].items():
            var({"collection": coll, "name": k, "type": "number", "value": v, "description": f"{key}.{k}"},
                f"{key}.{k}")
            names.append(f"{coll}/{k}")
    res = ex("command.batch", {"label": "Number tokens", "commands": cmds})
    ids = [r["id"] for r in res if isinstance(r, dict) and str(r.get("id", "")).startswith("VariableID")
           and "codeSyntax" not in r]
    ids = list(dict.fromkeys(ids))  # create + update both echo the id
    assert len(ids) == len(names), (len(ids), len(names))
    VARS.clear()
    VARS.update(zip(names, ids))


def setup():
    ex("file.new", {"name": DOC_NAME})
    first = ex("page.list")[0]["id"]
    ex("page.rename", {"id": first, "name": PAGES[0]})
    for p in PAGES[1:]:
        ex("page.add", {"name": p})
    push_tokens()


def scratch_run(job):
    """Run a full rebuild in a NEW scratch document, never in the working one. Nothing is saved or published;
    the document that was active before is made active again, whatever happens."""
    global REG
    home = next((d for d in ex("doc.list") if d.get("active")), None)
    if home is None:
        raise RuntimeError("no active document to return to; open the working document first")
    scratch = os.path.join(os.path.dirname(REG), ".scratch")
    os.makedirs(scratch, exist_ok=True)
    kept = REG
    print(f"working document: {home['name']!r} ({home.get('path') or 'unsaved'}); building into a NEW scratch document")
    REG = os.path.join(scratch, os.path.basename(kept))
    try:
        return job(scratch)
    finally:
        REG = kept
        docs = ex("doc.list")
        back = next((d for d in docs if (home.get("path") and d.get("path") == home["path"])
                     or (not home.get("path") and d.get("id") == home["id"])), None)
        if back is None:
            print(f"WARNING: the working document {home['name']!r} is no longer open")
        else:
            ex("doc.switch", {"index": back["index"]})
            print(f"active document again: {back['name']!r}; scratch document left open, unsaved")


SLOTS = {}  # page -> next index
REG = os.path.join(PROJECT, ".frames.json")  # spec name -> frame id in the open document (not committed)


def load_reg():
    try:
        with open(REG) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def frame_size(spec):
    size = spec.get("size", "phone")
    if size not in SIZES:
        raise ValueError(f"size must be one of {sorted(SIZES)}")
    return SIZES[size]


def place(idx):
    """Slot grid: 4 per row; light and dark variants take neighbouring slots."""
    return (idx % 4) * 1500, (idx // 4) * 1000


def screen_mode(spec):
    mode = spec.get("mode", "light")
    if mode not in MODES:
        raise ValueError("mode must be light or dark")
    return mode


def screen_nodes(spec):
    """Every node list a spec draws, in drawing order."""
    return spec.get("top", []), spec.get("body", []), spec.get("bottom", []), [o["node"] for o in spec.get("overlay", [])]


def build_screen(spec):
    mode = screen_mode(spec)
    w, h = frame_size(spec)
    ids = page_ids()
    page = spec.get("page", PAGES[0])
    if page not in ids:
        raise ValueError(f"unknown page {page!r}; one of {PAGES}")
    ex("page.select", {"id": ids[page]})
    reg = load_reg()
    if spec["name"] in reg:  # rebuild: drop the previous frame
        try:
            ex("edit.delete", {"ids": [reg[spec["name"]]]})
        except RuntimeError:
            pass
    idx = spec.get("slot", SLOTS.get(page, 0))
    SLOTS[page] = idx + 1
    x, y = place(idx)
    e = Emit(mode)
    root = e.ref()
    e.cmds.append({"command": "node.create", "as": root, "params": {
        "type": "frame", "x": x, "y": y, "width": w, "height": h, "name": spec["name"], "select": False,
        "props": {"fill": color(spec.get("bg", "surface")), "layout": "vertical", "clip": True,
                  "sizingH": "fixed", "sizingV": "fixed", "pluginData": {STAMP_KEY: spec_stamp(spec)}}}})
    if spec.get("size", "phone") == "phone":
        emit(e, {"t": "statusbar", "bg": spec.get("statusBg", spec.get("bg", "surface"))}, root, "v")
    for n in spec.get("top", []):
        emit(e, n, root, "v")
    body = {"t": "col", "name": "Body", "h": "fill", "w": "fill", "clip": True,  # the one scroll region
            "gap": spec.get("gap", 0), "pad": spec.get("pad", 0), "bg": spec.get("bodyBg", "none"),
            "c": spec.get("body", [])}
    modal = spec.get("modal")  # sheet | dialog: scrim, sheet docked at bottom, dialog centred
    if modal:
        body.update(main="max" if modal == "sheet" else "center", pad=0 if modal == "sheet" else "s24",
                    name="Scrim", c=[{"t": "box", "bg": "scrim", "w": w, "h": h, "abs": [0, 0], "opacity": .32,
                                      "name": "Scrim fill"}] + body["c"])
    emit(e, body, root, "v")
    for n in spec.get("bottom", []):
        emit(e, n, root, "v")
    res = ex("command.batch", {"label": spec["name"], "commands": e.cmds, "onError": "abort"})
    root_id = res[0]["id"]
    if "mode" in spec:
        ex("variable.setMode", {"ids": [root_id], "collection": COL, "mode": MODES[mode]})
    node_ids = {}
    for cmd, result in zip(e.cmds, res):
        name = cmd.get("params", {}).get("name")
        if name and isinstance(result, dict) and result.get("id"):
            node_ids[name] = result["id"]
    for o in spec.get("overlay", []):  # absolutely positioned layers (FAB, snackbar)
        oe = Emit(mode)
        r = emit(oe, o["node"], root_id, "v")
        oe.cmds.append({"command": "node.set", "params": {
            "ids": [pref(r)], "props": {"absolute": True, "x": o.get("x", 0), "y": o.get("y", 0)}}})
        ex("command.batch", {"label": spec["name"] + " overlay", "commands": oe.cmds})
    reg[spec["name"]] = root_id
    with open(REG, "w") as f:
        json.dump(reg, f, indent=1)
    return root_id, len(e.cmds), node_ids


def apply_links(links, frame_ids, node_ids):
    """Connect named screen nodes to already-built destination frames."""
    for source, target in links:
        ex("proto.interaction.add", {"id": node_ids.get(source, source), "trigger": {"type": "onClick"},
                                     "action": {"type": "navigate", "dest": frame_ids[target]}})


def export_png(node_id, path, scale=1):
    return ex("file.export", {"ids": [node_id], "format": "png", "scale": scale, "path": path})


def build_foundations():
    """Foundations page: colours (Light and Dark side by side), type scale, spacing, radius, icon sizes."""
    ex("page.select", {"id": page_ids()["Foundations"]})

    def swatch(name, hexes):
        return {"t": "row", "gap": "s12", "cross": "center", "w": "fill", "c": [
            {"t": "box", "w": 44, "h": 44, "radius": "small", "bg": name, "border": "outlineVariant",
             "name": f"swatch/{name}"},
            {"t": "col", "w": "fill", "c": [tx(name, "labelMedium"), tx(hexes, "bodySmall", "onSurfaceVariant")]}]}

    def panel(mode):
        return {"t": "col", "name": f"Colours · {mode}", "bg": "surface", "pad": "s24", "gap": "s12", "w": 420,
                "radius": "large", "border": "outlineVariant",
                "c": [tx(f"Colours · {mode}", "headlineSmall")] +
                     [swatch(k, f"{l} / {d}") for k, (l, d) in PALETTE.items()]}

    def scale(title, name, rows):
        return {"t": "col", "name": name, "bg": "surface", "pad": "s24", "gap": "s12", "w": 420, "radius": "large",
                "border": "outlineVariant", "c": [tx(title, "headlineSmall")] + rows}

    type_rows = [{"t": "row", "gap": "s16", "cross": "center", "w": "fill", "c": [
        tx(f"{k} · {size}", "bodySmall", "onSurfaceVariant", w=170), tx("Notes that link", k, w="fill")]}
        for k, (_, _, size, *_r) in TYPE.items()]
    space_rows = [{"t": "row", "gap": "s12", "cross": "center", "w": "fill", "c": [
        tx(f"{k} · {v}", "labelSmall", "onSurfaceVariant", w=100),
        {"t": "box", "w": v, "h": 16, "bg": "primary", "name": f"space/{k}"}]} for k, v in SPACING.items()]
    radius_rows = [{"t": "row", "wrap": True, "gap": "s16", "w": "fill", "c": [
        {"t": "col", "w": 76, "cross": "center", "gap": "s8", "c": [
            {"t": "box", "w": 64, "h": 64, "radius": v, "bg": "surfaceContainerHigh", "border": "outline",
             "name": f"radius/{k}"}, tx(f"{k} {v}", "bodySmall", "onSurfaceVariant", w="hug")]}
        for k, v in RADII.items() if k != "full"]}]
    icon_rows = [{"t": "row", "gap": "s16", "cross": "center", "w": "fill", "c": [
        tx(f"{k} · {v}", "labelSmall", "onSurfaceVariant", w=100), ic("local_library", v)]} for k, v in ICON.items()]
    e = Emit()
    root = e.create("frame", None, "Foundations", {"fill": "none", "layout": "horizontal", "gap": 48,
                                                    "crossAlign": "min", "sizingH": "hug", "sizingV": "hug"})
    for n in (panel("Light"), panel("Dark"), scale("Type (textTheme)", "Type scale", type_rows),
              scale("Spacing", "Spacing", space_rows), scale("Radius", "Radius", radius_rows),
              scale("Icon size", "Icon size", icon_rows)):
        emit(e, n, root, "h")
    ex("command.batch", {"label": "Foundations", "commands": e.cmds, "onError": "abort"})
    dark = ex("node.find", {"name": "Colours · Dark", "type": "FRAME", "limit": 1})["ids"]
    ex("variable.setMode", {"ids": dark, "collection": COL, "mode": "Dark"})


# ---------------------------------------------------------------- offline check
def check_spec(spec, frame_names):
    assert spec.get("name"), "spec needs a name"
    assert spec.get("page") in PAGES, f"page must be one of {PAGES}"
    assert spec.get("modal") in (None, "sheet", "dialog"), "modal must be sheet or dialog"
    frame_size(spec)
    for link in spec.get("links", []):
        assert isinstance(link.get("from"), str) and link["from"], "link needs a source node name"
        assert link.get("to") in frame_names, f"link target frame {link.get('to')!r} does not exist"
    errs = lint(spec)
    assert not errs, "; ".join(errs[:6]) + (f" (+{len(errs) - 6} more)" if len(errs) > 6 else "")
    e = Emit(screen_mode(spec))
    for group in screen_nodes(spec):
        for n in group:
            emit(e, n, "root", "v")
    return len(e.cmds)


def dryrun(path):
    try:
        with open(path) as f:
            transport = DryTransport(json.load(f))
    except (OSError, ValueError, KeyError, TypeError) as err:
        print(f"FAIL {path}: {err}")
        return 1
    with TemporaryDirectory() as tmp, patch.multiple(
        sys.modules[__name__], raw=transport, REG=os.path.join(tmp, "frames.json"),
    ):
        try:
            failed = main(["all"], dry_dir=tmp)
        except Exception as err:
            print(f"FAIL dryrun: {err}")
            failed = 1
    for problem, label in transport.problems.items():
        print(f"FAIL {problem} (first seen in {label})")
    print(f"dryrun: {len(transport.calls)} commands, {failed + len(transport.problems)} problem(s)")
    return int(bool(failed or transport.problems))


def spec_paths():
    return sorted(glob.glob(os.path.join(PROJECT, "specs", "*.json")) +
                  glob.glob(os.path.join(PROJECT, "specs", "alternatives", "*.json")))


def main(a=None, dry_dir=None):
    if a is None:
        a = sys.argv[1:]
    if not a:
        print(__doc__)
        return
    if a[0] == "screen":  # live: owner only
        with open(a[1]) as f:
            spec = json.load(f)
        rid, n, _ = build_screen(spec)
        print(f"{spec['name']}: frame {rid}, {n} commands")
        if "--png" in a:
            export_png(rid, os.path.abspath(a[a.index("--png") + 1]))
    elif a[0] == "check":  # offline: expand specs without FigCraft, report errors
        bad = 0
        paths = a[1:] or spec_paths()
        names = []
        for path in spec_paths():
            with open(path) as f:
                names.append(json.load(f)["name"])
        if len(names) != len(set(names)):
            bad += 1
            print("FAIL duplicate frame names:", sorted({x for x in names if names.count(x) > 1}))
        print(f"tokens: {os.path.relpath(TOKENS_JSON, PROJECT)}")
        for path in paths:
            try:
                with open(path) as f:
                    spec = json.load(f)
                print(f"ok   {os.path.basename(path)}: {check_spec(spec, set(names))} nodes")
            except Exception as err:
                bad += 1
                print(f"FAIL {os.path.basename(path)}: {err}")
        print(f"check: {len(paths)} spec(s), {bad} problem(s)")
        sys.exit(1 if bad else 0)
    elif a[0] == "dryrun":
        sys.exit(dryrun(a[1] if len(a) > 1 else os.path.join(HERE, "fc_commands.json")))
    elif a[0] == "all":  # live: owner only (dryrun calls it against simulated responses)
        return scratch_run(lambda scratch: build_all(dry_dir, save="--save" in a))
    elif a[0] == "audit":  # offline: compare the saved file with the specs
        path = next((x for x in a[1:] if not x.startswith("--")), CANONICAL)
        sys.exit(audit(path, write="--queue" in a, check="--check" in a))
    else:
        print(__doc__)


def build_all(dry_dir, save=False):
    if os.path.exists(REG):  # ids of the last build's document: here they would name other frames
        os.remove(REG)
    setup()
    build_foundations()
    failed = []
    pending_links, frame_ids, named_nodes = [], {}, {}
    for path in spec_paths():
        try:
            with open(path) as f:
                spec = json.load(f)
            rid, n, nodes = build_screen(spec)
            frame_ids[spec["name"]] = rid
            named_nodes[spec["name"]] = nodes
            pending_links.extend((spec["name"], link) for link in spec.get("links", []))
            print(f"ok   {os.path.basename(path)}: {n} commands")
        except Exception as err:  # keep going; report at the end
            failed.append(path)
            print(f"FAIL {os.path.basename(path)}: {err}")
    for source_frame, link in pending_links:
        source_id = named_nodes[source_frame].get(link["from"])
        if not source_id or link["to"] not in frame_ids:
            failed.append(source_frame)
            print(f"FAIL {source_frame}: link {link['from']!r} -> {link['to']!r} has a missing endpoint")
            continue
        apply_links([(source_id, link["to"])], frame_ids, {})
    print("tokens bound:", STATS["on"], "off-scale values:", STATS["off"])
    if save:  # the one place that writes the canonical file: a full build from every spec
        if failed:
            print("not saved: fix the failed specs first; failed:", len(failed), failed)
            return len(failed)
        ex("file.saveAs", {"path": CANONICAL})
        print(f"saved {os.path.relpath(CANONICAL)}; audit:")
        audit(CANONICAL, write=True)
        lacking = [name for _, name, state in audit_rows(CANONICAL)[0] if state != "fresh"]
        if lacking:
            print(f"FAIL the saved file lacks {len(lacking)} frame(s) that were built: do not commit it, build again")
        return len(lacking)
    # Not saved, not published: a scratch build must never replace the working file or the library.
    print("scratch document built and left unsaved; failed:", len(failed), failed)
    return len(failed)


# ---------------------------------------------------------------- audit (offline)
def spec_stamp(spec):
    """What a frame was built from: the spec and the tokens. A changed spec or token makes the frame stale."""
    h = hashlib.sha256(json.dumps(spec, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode())
    with open(TOKENS_JSON, "rb") as f:
        h.update(f.read())
    return h.hexdigest()[:16]


def _find_stamp(node):
    """The stamp wherever the file keeps plugin data on a node (a nested {STAMP_KEY: value})."""
    stack = [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for key in (STAMP_KEY, OLD_STAMP_KEY):
                if isinstance(cur.get(key), str):
                    return cur[key]
            stack.extend(v for k, v in cur.items() if k != "children")
        elif isinstance(cur, list):
            stack.extend(cur)
    return None


def saved_frames(path):
    """{(page, frame name): stamp or None} for every top-level frame in a saved .figcraft file."""
    with zipfile.ZipFile(path) as z:
        doc = json.loads(z.read("document.json"))
    nodes = doc["nodes"]
    nodes = {int(n["id"]): n for n in nodes} if isinstance(nodes, list) else {int(k): v for k, v in nodes.items()}
    out = {}
    for pid in doc["pages"]:
        page = nodes[int(pid)]
        for cid in page.get("children", []):
            child = nodes[int(cid)]
            out[(page["name"], child["name"])] = _find_stamp(child)
    return out


def audit_rows(path):
    """[(spec file, frame name, state)] with state fresh | stale | unstamped | missing, plus extra frames."""
    saved = saved_frames(path) if os.path.exists(path) else {}
    rows, seen = [], set()
    for sp in spec_paths():
        with open(sp) as f:
            spec = json.load(f)
        key = (spec.get("page", PAGES[0]), spec["name"])
        seen.add(key)
        rel = os.path.relpath(sp, os.path.join(PROJECT, "specs"))
        if key not in saved:
            state = "missing"
        elif saved[key] is None:
            state = "unstamped"
        else:
            state = "fresh" if saved[key] == spec_stamp(spec) else "stale"
        rows.append((rel, spec["name"], state))
    extra = sorted(f"{p} / {n}" for p, n in saved if (p, n) not in seen and p != "Foundations")
    return rows, extra


def queue_text(rows):
    todo = [f"{rel}\t{state}" for rel, _, state in rows if state != "fresh"]
    return ("# Frames the saved FigCraft file lacks or has from an older spec. Written by\n"
            "# `build.py audit --queue`; emptied by `build.py all --save` on the Mac.\n" +
            "".join(t + "\n" for t in todo))


def audit(path=CANONICAL, write=False, check=False):
    rows, extra = audit_rows(path)
    counts = {}
    for _, _, state in rows:
        counts[state] = counts.get(state, 0) + 1
    print(f"{os.path.relpath(path)}: {len(rows)} spec frames: " +
          ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
    for rel, name, state in rows:
        if state != "fresh" and not check:
            print(f"  {state:9} {rel}  ({name})")
    if extra:
        print(f"  frames with no spec: {len(extra)}: " + "; ".join(extra))
    text = queue_text(rows)
    if write:
        with open(QUEUE, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"wrote {os.path.relpath(QUEUE)}")
    if check:
        try:
            with open(QUEUE, encoding="utf-8") as f:
                current = f.read()
        except OSError:
            current = ""
        if current != text:
            print(f"FAIL {os.path.relpath(QUEUE)} is out of date: run `build.py audit --queue` and commit it "
                  "(a changed spec puts its frame in the queue until the next `all --save`)")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)
