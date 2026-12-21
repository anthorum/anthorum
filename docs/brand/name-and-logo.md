# Name and logo

The story behind the app's name, its logo and its mascot. Written 2026-12-14.

The app ships as **Anthorum** (it was called TyLog until version 0.41). Domains and the trademark search are still open.

## The name: Anthorum

*Anthorum* is Latin for "of flowers", the genitive plural of *anthos* (Greek ἄνθος, flower). It is the root of **anthology**: in Greek, *anthologia* is a gathering of flowers, the old word for a collection of chosen writings.

That is what the app does. A journal day, a photo, a log line or a scanned page is one flower; over time the vault becomes an anthology of your own notes, linked into a knowledge graph. The name says "collection", not "diary" or "notes app", and it is not tied to Typst or to logging.

## The tagline: Remember. Connect. Reflect.

| Word | What the app does |
|---|---|
| Remember | keeps every note, photo, screenshot and log entry, and finds it again |
| Connect | links notes into a graph: people, places, projects, references |
| Reflect | the daily page, review, recall, and the agent's checked facts |

## The logo: three muses

![App icon](tylog-app-icon.png)

A round head in the centre with three limbs in a 120° turn: a simplified triskelion. The triskelion is one of the oldest signs of motion (three legs running in a circle); here it becomes a small creature that lives in your notes.

The head is the meeting point: your vault, the person's memory. The limbs are the three original muses. Pausanias (*Description of Greece* 9.29) records that the first muses worshipped on Mount Helicon were three, not nine:

| Limb | Muse | Greek meaning | In the app |
|---|---|---|---|
| top | **Mneme** | memory | Remember: capture and keep |
| bottom left | **Melete** | practice, reflection | Reflect: review, recall, think it over |
| bottom right | **Aoide** | song | Create: connect notes into something new, the anthology |

Their mother is Mnemosyne, the goddess of memory. The muses fit an app about memory better than one god of memory alone: memory (Mneme) is only half of it; the rest is thinking it over (Melete) and making something of it (Aoide).

### Drawing rules

- Curves only. Each limb leaves the head and bends in one smooth arc (about 42°) to a round end. No corners, no straight arms bent at 90°: with sharp bends a three-armed turning sign reads as a three-armed swastika.
- No legs, feet or knees, and no Medusa face: the Sicilian trinacria (Medusa's head with three running legs, on Sicily's flag) is the nearest well-known look-alike, and we don't want that reference.
- A ring of the tile colour separates the head from the limbs, so at 16 px it still reads as a head with three limbs, not a blob.
- The head, the centre of the turn, sits exactly at the tile's centre (fixed 2026-12-20; until then the glyph's box was centred, which put the head 6% low and made the limbs look off centre). The three ends form a triangle, so the top margin is smaller than the bottom one; that is expected for a turning mark.
- Light and dark use the same shapes; only the palette tokens change (`primary` tile, `onPrimary` limbs, `inversePrimary` head).
- The Android adaptive foreground draws the glyph at 68% so it stays inside the 66 dp safe zone of the 108 dp layer; the themed (monochrome) icon is the same glyph in one colour.

### The mascot

The same mark with two eyes on the head is the mascot. The face appears only at 128 px and up; below that the eyes are noise, so the app icon has no face. When a muse is meant (a feature page, an empty state, a progress hint), its limb takes a colour (Mneme `primary`, Melete `tertiary`, Aoide `secondary`) and the other two go `outlineVariant`.

Ideas for later: the limbs can move with the app's state (still when idle, turning while indexing or syncing, one limb raised for the muse at work).

### Variants under review (2026-12-15)

`design/figcraft/specs/alternatives/logo_legs_matrix_{light,dark}.json` draw fourteen variants, not shipped: running direction (as now, or mirrored), curved or kneed legs, filled, hollow, hollow accent-coloured or thick accent-ring head, all with the head exactly at the centre and a wider gap between head and legs. The shipped icon's head was 6% below the centre until 2026-12-20; it is now centred, the same as step 1 (Centred) of the tree. `logo_legs_tree_{light,dark}` trace every variant back to the shipped icon, one change per step.

`logo_feet_variants_{light,dark}` (2026-12-21) try four feet on the centred icon: feet cut from the leg by a background ring like the head (K), separate dots (H), legs that widen into the feet (I) and drops (J). A round foot joined to a straight-ish stroke can read as phallic or as a tadpole from a distance; separate or fused feet avoid that.

### Source of truth

| What | Where |
|---|---|
| App icon frame (light, dark) | `design/figcraft/specs/alternatives/app_icon_{light,dark}.json`, node "App icon" |
| Mascot frame (light, dark) | `design/figcraft/specs/alternatives/mascot_{light,dark}.json` |
| Every platform icon | rendered from the frame by `design/figcraft/app_icon.py` (see `design/figcraft/SPEC.md` → App icon) |

The previous icon, Swirl (2026-12-12), was the first sketch of this creature: the same hub and three threads, but bent less evenly, with the head lying on top of the limbs, thin limbs at small sizes and a foreground that overflowed Android's safe zone.

## Names considered

The full search (101 names, two rounds, 2026-12-12) is in [`docs/plans/2026-12-13-handoff/name-championship.md`](../plans/2026-12-13-handoff/name-championship.md). On 2026-12-14 the logo's myth story was tested against Anthorum:

| Name | Idea | Why not |
|---|---|---|
| Mneme, Mnema | muse of memory | .com taken; two memory apps on the App Store already use Mneme |
| Mnemora, Mnemoria, Memorum | memory | .com taken or existing apps |
| Mnemosyne | goddess of memory | long, hard to spell; a well-known flashcard app has the name |
| Trinoia, Trinous | "three minds" | .com taken (only .app free); describes the shape, not the app |
| Hekate | goddess of crossroads, triple form | strong magic and occult associations |
| Ariadne | the thread through the labyrinth | widely used name, weaker link to a collection |
| Triskel, Trisk | the triskelion itself | busy GitHub projects, .com taken |
| Nodorum | "of nodes" | the other finalist; .com taken, colder than "of flowers" |

Result: keep **Anthorum** as the name, and give the myth to the mascot instead: the muses are the creature's limbs, not the product's name. This keeps a free, unclaimed name and still tells the story.

## Hermes stays internal

Hermes is the name of the owner's own AI agent setup (the agent that acts; the app is the memory it reads and writes). It is a working name only: it never appears in the app, the store listing, the website or marketing, and the app never presents itself as Hermes. The myth link is a private joke worth keeping: in the Homeric Hymn to Hermes, the first song Hermes sings on his new lyre is to Mnemosyne, the mother of the muses.
