# Lens: Anthorum design system

Sources: `docs/design-system.md`, `design/figcraft/specs/`, `design/screens.json`,
`design/screen_inventory.json`, `packages/anthorum_ui/lib/ds/`.

| ID | Check |
|---|---|
| DS-COMP | screen built from `ds` components (AppSheet, AppTile, AppSection, PageHeader, AppEmptyState, LibraryToolbar); raw Material widgets only where no ds component exists |
| DS-TOKEN | colours, spacing, radii, icon sizes from generated tokens (`tool/design_tokens_gen.dart`), not literals |
| DS-FRAME | every screen and state seen has a FigCraft frame, light and dark, listed under `framed` in `design/screen_inventory.json` |
| DS-DRIFT | screen matches its frame (layout, labels, order); name the frame |
| DS-ROWS | no stacked control rows under a field or chip row; controls pinned at the chip row end or in the app bar; view toggles icon-only (the owner's compact-UI rule) |
| DS-ICON | icons from `AppIcons`, one meaning per icon |
| DS-BUDGET | entries owned by an extension the vault does not use are hidden (core-vs-extensions plan, CX.1) |
