# Website (anthorum.org)

The project website lives in `site/`: a plain Hugo site with its own small layouts (no theme, no submodule), colours from `design/tokens/tokens.json`.

| Page | Source |
|---|---|
| Landing `/` | `site/content/_index.md` (lead, platforms, feature cards in the front matter; body below them) |
| Blog `/blog/` | one Markdown file per post in `site/content/blog/`, named `YYYY-MM-DD-slug.md`; RSS at `/blog/index.xml`. Each release whose notes start with "In short:" gets its post by itself, written to `site/release-posts/` at the build and not committed |
| Story `/story/` | `site/content/story.md`: how the app began, in the owner's own words; a short version is on the landing page |
| Privacy `/privacy/` | `site/content/privacy.md`; Google Play links to it. Update it with any change to what the app sends |
| Extensions `/extensions/` | the market's list, `index.json` in `anthorum/market`, read when the site is built (once a day and at each change of the site); without it the built-in extensions in `registry/index.json` |
| Extension guides `/extensions/<id>/` | `site/content/extensions/<id>.md`, one for each built-in extension, linked from its card; pictures in `site/static/images/extensions/`, made with the tutorial's notes. Update them with any change to an extension's screens |
| Make your own extension `/extensions/make/` | `site/content/extensions/make.md`; update it with any change to packs or the market |
| Roadmap `/roadmap/` | generated at build by `site/scripts/roadmap.py` into `site/data/roadmap.json` (not committed): Now and Next are the tasks in those lists on the board `docs/roadmap/anthorum-roadmap-board.typ`, Later the public goals with their done and open tasks counted, Shipped the releases on GitHub. `site/roadmap-public.toml` says which goals are public and holds friendlier words, never a state |

Write site text for users, not for the repo: no task ids, no personal names, no private data.

## Local preview

```sh
python3 site/scripts/roadmap.py   # roadmap and release posts, needs the internet
hugo server --source site         # http://localhost:1313
```

Hugo extended 0.152 or newer (the version CI uses is `HUGO_VERSION` in `.github/workflows/site.yml`).

## Publishing

`.github/workflows/site.yml` builds on every pull request that touches `site/` and publishes to GitHub Pages on push to `main`, after each run of the release workflow, and once a day. `site/static/CNAME` holds the domain.

One-time setup (done by the owner):

1. Repository Settings > Pages > Build and deployment > Source: **GitHub Actions**.
2. Custom domain `anthorum.org`, then tick **Enforce HTTPS** once the certificate is issued.
3. At the domain registrar, DNS for `anthorum.org`:
   - `A` records: `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153`
   - `AAAA` records: `2606:50c0:8000::153`, `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153`
   - `www` `CNAME` `anthorum.github.io`
4. Recommended: GitHub account Settings > Pages > Add a domain, to verify `anthorum.org` (a `TXT` record) so no other repository can claim it.

When the repository is renamed, Pages and the custom domain move with it; only the `repo` and `download` links in `site/hugo.toml` and the GitHub links in the content need the new name.

Without a custom domain the site is served at `https://anthorum.github.io/anthorum/`: the workflow takes the base URL from Pages (`actions/configure-pages`), so links in layouts and content must stay relative to it (`relURL`, `relref`, roadmap `link: blog/...` without a leading slash). Setting the custom domain again and re-running the workflow moves the site to it.

## Search engines

Every page carries a description, a canonical link and Open Graph tags (link previews); the home page adds a `SoftwareApplication` JSON-LD block. Hugo writes `sitemap.xml` and `robots.txt`. Google Search Console: verify `anthorum.org` with its DNS `TXT` record (cPanel Zone Editor) and submit `https://anthorum.org/sitemap.xml`. A page's search snippet comes from its `description` front matter, else its first lines.

## Roadmap sync

The roadmap board is a project note in the owner's box ("Anthorum roadmap board", id `20261220-anthorum-roadmap-board`), shown in the app as a Gantt chart. Its master copy is the box; `docs/roadmap/anthorum-roadmap-board.typ` is the repo copy the site reads. The Mac's job brings a change in the app to `main` by itself ([dev/roadmap-sync.md](dev/roadmap-sync.md)), and the workflow publishes it. A task that enters Now or Next shows with its title from the board; give it friendlier words in `site/roadmap-public.toml` when the title reads like a note to a developer. Thesis and lab goals are left out by `show`, sections without a goal by `hide`.
