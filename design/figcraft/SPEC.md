# Anthorum screen spec format

One JSON file per frame in `design/figcraft/specs/`. `build.py` turns it into an auto-layout frame in FigCraft.
Tokens come from `design/tokens/tokens.json` only.

## How to run

Offline (anyone):

```
uv run --no-project python design/figcraft/build.py check [spec.json ...]
uv run --no-project python design/figcraft/build.py dryrun
uv run --no-project python design/figcraft/contrast.py
uv run --no-project python design/figcraft/build.py audit [--queue|--check]
```

`check` expands every spec and reports unknown pages, icons, sizes, link targets, colours that are not palette
tokens, and gap/pad/radius values that are not on the scale. `dryrun` runs the whole build against simulated
FigCraft responses and validates command ids and parameter names against `fc_commands.json`.

Live (run only by the session owner, FigCraft must run with its control channel, see the `build.py` docstring):

```
uv run --no-project python design/figcraft/build.py screen design/figcraft/specs/x.json [--png out.png]
uv run --no-project python design/figcraft/build.py all [--save]
```

## Another repository's screens

`FIGCRAFT_PROJECT=<folder> python design/figcraft/build.py check|dryrun|all|audit` works on that folder instead of this
one: its `specs/`, its `../tokens/tokens.json`, its saved file and queue. The folder holds a `project.json`:

```json
{"name": "OpenLabTwin", "file": "openlabtwin-screens.figcraft", "pages": ["Main pages", "Components", "Foundations"],
 "nav": [["Bookings", "calendar_today"], ["More", "more_horiz"]], "ownColours": "LabColors.of(context)."}
```

`nav` is what `bottomnav` draws. Colours made from a seed in the tokens file (`seeds`) are the project's own;
`ownColours` is how its code reaches them. OpenLabTwin (berlogabob/openlabtwin) uses this from its `design/figcraft/`.

## The one FigCraft file

`design/figcraft/anthorum-screens.figcraft` on main is the only FigCraft file of the app's screens. The specs are the
source; the file is built from them and is never edited or saved by hand, from a worktree or as a copy elsewhere.

- Every frame carries a stamp of its spec and the tokens (plugin data `anthorum.spec`).
- `build.py audit` (offline) lists the frames the saved file lacks, has unstamped or has from an older spec.
  `audit --queue` writes that list to `design/figcraft/rebuild-queue.txt`; CI runs `audit --check`
  (`tool/test_figcraft_audit.py`) and fails while the queue does not match the file.
- A change to a spec or to the tokens therefore commits the spec plus the updated queue, nothing else.
- `build.py all --save` (Mac, FigCraft running, after `git pull` on main) builds every spec into a scratch document,
  saves it over the canonical file and empties the queue. Commit the file and the queue together.

To look at the screens, open the canonical file from an up-to-date main checkout.

`all` builds a NEW scratch document ("Anthorum Screens") with the `Anthorum` variable collection (modes Light, Dark;
Light is the default), the 15 text styles, number collections Spacing, Radius, Icon and Size, the pages, a
Foundations page and every spec. Without `--save` it never saves or publishes; with `--save` it saves the scratch
document over the canonical file (only when every spec built). Either way it re-activates the previous document.

## Screen

```json
{
  "name": "People cards · Light",   // frame name, unique
  "page": "Databases",              // Databases | Main pages | Notes | Sheets & Dialogs | Components | Foundations | Alternatives
  "mode": "light",                  // optional: light | dark, selects the Anthorum variable mode
  "size": "phone",                  // optional: phone (360x800, default) | desktop (1280x800) | desktop-tall (1280x1400) | desktop-xtall (1280x1800): long boards
  "source": "lib/...dart",          // optional: what it recreates
  "slot": 0,                        // position on the page (unique per page); light/dark take 2k and 2k+1
  "links": [{"from": "Back", "to": "Other frame name"}],   // optional prototype links (node name -> frame)
  "bg": "surface",                  // optional background token
  "top": [ ... ],                   // fixed header nodes (appbar, view switcher, chips)
  "body": [ ... ],                  // the ONE scroll region, clipped at the bottom
  "bottom": [ ... ],                // fixed footer: bottomnav or an action bar
  "overlay": [ {"x": 240, "y": 648, "node": {"t": "fab", "icon": "add", "v": "New"}} ]  // absolute layers
}
```

A 24 px status bar is added on top of phone frames. For a sheet or dialog over a screen, put the modal in
`overlay`: first a scrim `box` (`bg: scrim`, `opacity: .32`), then a full-frame `col` with `main: max` (sheet)
or `main: center` (dialog) holding the node. `"modal": "sheet" | "dialog"` also exists for a bare scrim body.

## Rules

- Colours only by palette name (`primary`, `onSurface`, ...). `#hex` is rejected by `check` outside `raw` nodes.
- `gap`, `pad`, `crossGap` take spacing tokens (`s4 s8 s12 s16 s24 editorInset`) and `radius` takes `extraSmall`,
  `small`, `medium`, `large`, `extraLarge` or `full`; plain numbers must equal a token value (0 is allowed).
- `w`/`h` accept numbers, `fill`, `hug` or `tap` (= `size.minTapTarget`, 48). Icon `size` takes `inline dense small base large`.
- Tap targets are at least 48. Buttons, icon buttons, chips, tabs, segments and field rows are 48 tall (chips draw a 32 px
  pill inside a 48 px area).
- One scroll region per screen: `body`. Everything in `top` and `bottom` stays fixed. Rows that must wrap use
  `w: fill` on the text.
- Stable layout: selection changes colour, never size (selected cards keep their 1 px outline).
- Fake data only.
- Compact: show content, not UI. A view toggle or action (List/Tree, Save) sits at the end of the chip row or in
  the app bar, never on a row of its own under the field or chips.

## Nodes

Common container keys: `gap`, `pad` (n, [v,h] or [t,r,b,l]), `bg`, `border`, `borderW`, `radius`, `main`
(min|center|max|spaceBetween), `cross` (min|center|max), `w`/`h`, `minH`, `wrap`, `clip`, `opacity`, `name`, `c`
(children). Defaults: in a column children fill the width; in a row they hug. A bare string is a bodyMedium text.

| t | keys | what |
|---|---|---|
| `col` / `row` | container keys | vertical / horizontal auto layout |
| `card` | container keys, `dir: "h"` | outlined card: surfaceContainerLow, outlineVariant, radius medium, pad s12 |
| `text` | `v`, `style` (Material text style), `color`, `align`, `maxLines`, `w`, `abs`, `fontSize` (text on a zoomed canvas: drawn at this size, `style` stays the app's style) | text |
| `mark` | `v`, `tone` (yellow, green, pink, blue, selection), `style` (default bodyLarge), `color` | a run of reading text on a highlight (reading-mode review marks). Colours come from `kHighlight*` in `lib/rich_editor/document_model.dart`, 40% towards black in dark mode; `selection` is primary at 40% over the surface. The one place a frame uses non-palette fills |
| `icon` | `v` (Material icon name), `size`, `color` | icon |
| `iconbtn` | `v`, `size`, `color`, `bg` | IconButton, 48x48 |
| `button` | `v`, `kind` (filled/primary, tonal, outlined/secondary, text, danger), `icon`, `w`, `state` | FilledButton, FilledButton.tonal, OutlinedButton, TextButton |
| `fab` | `icon`, `v` | FloatingActionButton (56) or extended with `v` |
| `chip` | `v`, `count`, `sel`, `icon` | LibraryFilterChip |
| `pill` | `v`, `tone` (secondary, tertiary, primary, error, neutral) or `bg` and `color`, `icon` | select or relation value: small rounded tonal label (radius small) |
| `badge` | `v`, `bg`, `color` | count badge |
| `input` | `label` (above), `hint`, `v`, `icon`, `trail`, `state`, `radius` | outlined text field, radius medium unless set; `trail: arrow_drop_down` makes a dropdown |
| `tile` | `lead`, `title`, `sub`, `trail` (icon, text, node or list), `selected`, `enabled`, `bg` | AppTile / ListTile |
| `switchrow` | tile keys, `on` | tile with a switch |
| `switch` / `checkbox` | `on` | controls |
| `tabs` | `items`, `sel` | TabBar |
| `segmented` | `items`, `sel`, `icons`, `w`, `labels` (false = icon-only, items name the tooltips) | SegmentedButton |
| `section` | `v`, `action`, `divider` | AppSection header |
| `searchfield` | `hint`, `v`, `w` | AppSearchField |
| `toolbar` | `hint`, `trailing` (icons), `chips` | LibraryToolbar |
| `emptystate` | `icon`, `title`, `hint`, `action` | AppEmptyState |
| `avatar` | `v` or `icon`, `size`, `bg` | avatar |
| `divider` / `spacer` / `box` | `color` / `size` or nothing (flex) / `w h bg radius circle border opacity abs` | line, gap, rectangle |
| `appbar` | `v`, `sub`, `leading` (icon button), `leadingColor`, `actions` | AppBar, 64 tall, titleLarge |
| `bottomnav` | `sel` (Journal, Library, Search, More) | Material 3 NavigationBar, 80 tall |
| `sheet` | `title`, `sub`, `trailing`, `c`, `gap` | AppSheet: handle, titleLarge, content |
| `dialog` | `title`, `icon`, `c`, `action`, `cancel` (default "Cancel", `""` hides it), `destructive` | AlertDialog: Cancel (TextButton) first, then a FilledButton named for its action |
| `snackbar` | `v`, `action` | snackbar with an action such as Undo |
| `raw` | `type`, `props`, `v` | escape hatch (FigCraft node.set keys) |
| `logo` | `size`, `bg`, `corner` (fraction of size, default .225), `shapes` | app logo tile. Shapes sit on a 100 x 100 grid: `{"k": "circle", "c": [x, y], "r"}`, `{"k": "rect", "x", "y", "w", "h", "r"}` or `{"k": "path", "d"}` (absolute M L H V C Q Z only), each with `fill`, `stroke`, `sw` (stroke width on the grid), `opacity`; colours are palette tokens. `logo_preview.py` draws the same shapes offline as SVG (`--cols N` for a grid; `label` is its caption only) |

### Database nodes (new)

Each is used in three or more frames (light and dark count separately).

| t | keys | what |
|---|---|---|
| `pill` | see above | used in every database frame |
| `field` | `label`, `v`, `kind` (text, email, url, number, date, checkbox, select, multi, relation), `lock`, `greyed`, `tone`, `style` (`notion`), `icon` | one record field row, 48 tall. Label left (112 px), value right. Empty `v` shows "+ add". `select`/`multi`/`relation` draw pills (`v` is a string or a list). `lock` appends a lock icon, `greyed` dims the row (read-only or machine-owned). `style: notion` shows a grey label with a type icon in a 40 px row |
| `recordcard` | `title`, `fields` (field keys), `style` (`notion`), `selected`, `check`, `lock` | title plus fields. Native: card with hairline outline (selected: primary outline, secondaryContainer fill). Notion: no outline, hairline divider below. `check` adds a checkbox before the title (bulk selection) |
| `gridtable` | `cols` ([{title, w, pin, lock, greyed}]), `rows` (lists of cells: text, a node, or a list of nodes), `lines` (1, 2, 3 or `auto`) | header row plus rows. `lines` fixes the row height (min 48) and clips text to that many lines; `auto` lets cells wrap and grow. `pin: true` closes the first column with a hairline. A last column with `w: fill` takes the rest, so cells wrap inside the page width |

## App icon

`specs/alternatives/app_icon_{light,dark}.json` hold the shipped app icon (Three muses, 2026-12-14, after Swirl of 2026-12-12) as the `logo` node
named "App icon"; `specs/alternatives/mascot_{light,dark}.json` show the mascot (the same mark with a face, one colour per muse).
After changing the icon, run `uv run --no-project --with pillow python design/figcraft/app_icon.py`: it renders
`docs/brand/*` and every platform icon (iOS, macOS, Android incl. adaptive foreground and themed monochrome, Windows
`.ico`) from that node, so the frame and the shipped icons stay the same. The adaptive foreground and monochrome glyph are
drawn at `FG_SCALE` (68%) to fit Android's 66 of 108 dp safe zone. Drawing rules and meaning: `docs/brand/name-and-logo.md`.

## Components

Pages: Databases, Main pages, Notes, Sheets & Dialogs, Components, Foundations, Alternatives (app icon and mascot only). There is no component-instance library: the
Components page is drawn by `specs/components_core_*.json` from the same nodes. Dimensions follow
`packages/anthorum_ui/lib/ds/*.dart` and `docs/design-system.md`: AppTile (24 icon, 56 min, pad s8), AppSection (labelMedium,
onSurfaceVariant), AppSheet (extra-large top radius, handle, titleLarge), AppEmptyState (48 icon), AppSearchField
(outlined, radius medium, 20 icon), LibraryToolbar and LibraryFilterChip, NavigationBar with Journal,
Library, Search, More.

## Field-type icons

One glyph per field type, the same in every frame (`FIELD_ICON` in `build.py`). `Icons.notes` is reserved for note kinds,
so a text field uses `short_text`. A locked field shows `lock` in place of its type icon.

| Type | Icon |
|---|---|
| text | `short_text` |
| number | `tag` |
| date | `event` |
| checkbox | `check_box` |
| select | `arrow_drop_down_circle` |
| multi-select | `checklist` |
| link to a note | `link` |
| URL | `language` |
| email | `mail` |
