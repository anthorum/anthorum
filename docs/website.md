# Website (anthorum.org)

The project website lives in `site/`: a plain Hugo site with its own small layouts (no theme, no submodule), colours from `design/tokens/tokens.json`.

| Page | Source |
|---|---|
| Landing `/` | `site/content/_index.md` (lead, platforms, feature cards in the front matter; body below them) |
| Blog `/blog/` | one Markdown file per post in `site/content/blog/`, named `YYYY-MM-DD-slug.md`; RSS at `/blog/index.xml` |
| Roadmap `/roadmap/` | `site/data/roadmap.yaml`: columns Now, Next, Later, Shipped; cards with `title`, optional `text`, `link`, `version` |

Write site text for users, not for the repo: no task ids, no personal names, no private data.

## Local preview

```sh
hugo server --source site      # http://localhost:1313
```

Hugo extended 0.152 or newer (the version CI uses is `HUGO_VERSION` in `.github/workflows/site.yml`).

## Publishing

`.github/workflows/site.yml` builds on every pull request that touches `site/` and publishes to GitHub Pages on push to `main`. `site/static/CNAME` holds the domain.

One-time setup (done by the owner):

1. Repository Settings > Pages > Build and deployment > Source: **GitHub Actions**.
2. Custom domain `anthorum.org`, then tick **Enforce HTTPS** once the certificate is issued.
3. At the domain registrar, DNS for `anthorum.org`:
   - `A` records: `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153`
   - `AAAA` records: `2606:50c0:8000::153`, `2606:50c0:8001::153`, `2606:50c0:8002::153`, `2606:50c0:8003::153`
   - `www` `CNAME` `berlogabob.github.io`
4. Recommended: GitHub account Settings > Pages > Add a domain, to verify `anthorum.org` (a `TXT` record) so no other repository can claim it.

When the repository is renamed, Pages and the custom domain move with it; only the `repo` and `download` links in `site/hugo.toml` and the GitHub links in the content need the new name.

Without a custom domain the site is served at `https://berlogabob.github.io/TypstSeq/`: the workflow takes the base URL from Pages (`actions/configure-pages`), so links in layouts and content must stay relative to it (`relURL`, `relref`, roadmap `link: blog/...` without a leading slash). Setting the custom domain again and re-running the workflow moves the site to it.

## Search engines

Every page carries a description, a canonical link and Open Graph tags (link previews); the home page adds a `SoftwareApplication` JSON-LD block. Hugo writes `sitemap.xml` and `robots.txt`. Google Search Console: verify `anthorum.org` with its DNS `TXT` record (cPanel Zone Editor) and submit `https://anthorum.org/sitemap.xml`. A page's search snippet comes from its `description` front matter, else its first lines.
