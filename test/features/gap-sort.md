# Feature-map gaps sorted by Qwen 4

> Claude check after the sort: 7 more gaps were found in the code and are now `unframed` (NOTES-REMOVE "Delete page…", NOTES-REMOVE-ASK, LIB-REMOVE-ASK and VAULT-REMOVE-ASK ask first, AI-SERVE-REMOVE-ASK "Delete server?", NC-SYNC-NOW, ENT-EMPTY-LINKS "No links from this page yet."). The maps are the source of truth; this table is Qwen's first answer.

Qwen 4 (local) sorted every gap marked missing (devices excluded). Gaps it first called real_missing, or whose answer was flagged, were asked again with better code search; the table shows the last answer. A script then checked that each evidence line is real and was one of the code lines Qwen was given; that shows the line exists, not that Qwen judged it correctly. Flagged rows stay missing.

Kinds: real_missing 94, other_wording 25, icon_only 21, elsewhere 20. Result: missing 103, unframed 54, gap closed 3.

| feature | flow | kind | evidence | new expect | result | flag |
|---|---|---|---|---|---|---|
| ai | AI-SERVE-ADD | elsewhere | lib/widgets/ai_connections_settings.dart:160 |  | unframed |  |
| ai | AI-SERVE-EMPTY | real_missing |  |  | missing |  |
| ai | AI-SERVE-ERROR | elsewhere | lib/ai/connection_probe.dart:85 |  | unframed |  |
| ai | AI-SERVE-REMOVE | elsewhere | lib/widgets/ai_connections_settings.dart:281 |  | unframed |  |
| ai | AI-SERVE-REMOVE-ASK | real_missing |  |  | missing |  |
| ai | AI-SHARE-CANCEL | real_missing |  |  | missing |  |
| ai | AI-SLM-ERROR | real_missing |  |  | missing |  |
| ai | AI-TASK-EDIT | real_missing |  |  | missing |  |
| calendars | CAL-EMPTY | other_wording | lib/widgets/settings/calendars_page.dart:42 | No calendars configured | unframed |  |
| calendars | CAL-OPEN | other_wording | lib/widgets/settings/calendars_page.dart:148 |  | missing | same text already proves CAL-SCOPE |
| calendars | CAL-REFRESH | real_missing |  |  | missing |  |
| calendars | CAL-REMOVE | icon_only | lib/widgets/settings/calendars_page.dart:49 |  | unframed |  |
| calendars | CAL-REMOVE-ASK | real_missing |  |  | missing |  |
| conflicts | CONF-DISMISS | icon_only |  |  | missing | no evidence line |
| conflicts | CONF-EMPTY | real_missing |  |  | missing |  |
| conflicts | CONF-ERROR | real_missing |  |  | missing |  |
| conflicts | CONF-UNDO | real_missing |  |  | missing |  |
| databases | DB-BULK-CLEAR | real_missing |  |  | missing |  |
| databases | DB-EDIT-FIELD | elsewhere | lib/table/database_screen.dart:564 |  | unframed |  |
| databases | DB-EDIT-ROW | real_missing |  |  | missing |  |
| databases | DB-EMPTY | other_wording | lib/table/database_screen.dart:1020 | No records | unframed |  |
| databases | DB-ERROR-LOAD | elsewhere | lib/table/database_screen.dart:882 |  | unframed |  |
| databases | DB-ERROR-SAVE | other_wording | lib/table/add_field_dialog.dart:129 | Could not save the field. | unframed |  |
| databases | DB-REMOVE-DB | elsewhere | lib/table/database_screen.dart:565 |  | unframed |  |
| databases | DB-REMOVE-FIELD | elsewhere | lib/table/column_menu.dart:49 |  | unframed |  |
| databases | DB-REMOVE-ROW | icon_only | lib/table/database_screen.dart:565 |  | unframed |  |
| databases | DB-SEARCH | icon_only | lib/table/database_screen.dart:725 |  | unframed |  |
| databases | DB-UNDO-REMOVE | elsewhere | lib/table/record_peek.dart:89 |  | unframed |  |
| databases | DB-VIEW-APPLY | real_missing |  |  | missing |  |
| documents | DOC-ADD-CHAPTER | real_missing |  |  | missing |  |
| documents | DOC-ADD-NOTE | real_missing |  |  | missing |  |
| documents | DOC-ERROR | real_missing |  |  | missing |  |
| documents | DOC-REMOVE-CHAPTER | real_missing |  |  | missing |  |
| documents | DOC-RENAME | real_missing |  |  | missing |  |
| documents | GROUP-ERROR | real_missing |  |  | missing |  |
| documents | GROUP-REMOVE-MEMBER | real_missing |  |  | missing |  |
| documents | GROUP-RENAME | real_missing |  |  | missing |  |
| documents | READ-EMPTY | real_missing |  |  | missing |  |
| documents | READ-UNDO-HIGHLIGHT | real_missing |  |  | missing |  |
| documents | REVIEW-EMPTY | real_missing |  |  | missing |  |
| documents | REVIEW-TAG | elsewhere | lib/rich_editor/document_model.dart:11 |  | unframed |  |
| entities | ENT-ACT-MENU | icon_only | lib/widgets/entity_header.dart:385 |  | unframed |  |
| entities | ENT-ACT-SEARCH | icon_only | lib/ds/page_header.dart:66 |  | unframed |  |
| entities | ENT-ACT-SHOW-DETAILS | icon_only |  |  | missing | no evidence line |
| entities | ENT-ACT-TIMELINE | icon_only | lib/widgets/entity_header.dart:378 |  | unframed |  |
| entities | ENT-ADD-LINK | icon_only | lib/widgets/entity_header.dart:271 |  | unframed |  |
| entities | ENT-ADD-NEW | real_missing |  |  | missing |  |
| entities | ENT-EDIT | icon_only | lib/app_mobile/home_panes.dart:705 |  | unframed |  |
| entities | ENT-EDIT-LINK | real_missing |  |  | missing |  |
| entities | ENT-EMPTY-DETAILS | real_missing |  |  | missing |  |
| entities | ENT-EMPTY-LINKS | real_missing |  |  | missing |  |
| entities | ENT-ERROR-SYNC | real_missing |  |  | missing |  |
| entities | ENT-REMOVE-ENTITY | real_missing |  |  | missing |  |
| entities | ENT-REMOVE-LINK | other_wording | lib/widgets/entity_relationships.dart:221 | Remove from Part of | unframed |  |
| entities | ENT-UNDO-DELETE | real_missing |  |  | missing |  |
| entities | ENT-UNDO-REMOVE-LINK | icon_only | lib/widgets/links_panel.dart:68 |  | unframed |  |
| extensions | EXT-EMPTY | real_missing |  |  | missing |  |
| extensions | EXT-ERROR | other_wording | lib/widgets/settings/extensions_page.dart:122 |  | missing | no usable exact text |
| extensions | EXT-REMOVE | other_wording | lib/widgets/settings/extensions_browse_page.dart:299 | Remove | unframed |  |
| extensions | EXT-REMOVE-ASK | real_missing |  |  | missing |  |
| family_tree | FTT-ADD-PERSON | icon_only | lib/widgets/whiteboard.dart:1806 |  | unframed |  |
| family_tree | FTT-EDIT-PERSON | real_missing |  |  | missing |  |
| family_tree | FTT-EMPTY | elsewhere | lib/app_mobile.dart:2983 |  | unframed |  |
| family_tree | FTT-ERROR | real_missing |  |  | missing |  |
| family_tree | FTT-FILTER-BORN | other_wording | packages/anthorum_family_tree/lib/src/family_tree_view.dart:408 | 1931 – 2019 | gap closed |  |
| family_tree | FTT-OPEN-PERSON | real_missing |  |  | missing |  |
| family_tree | FTT-REMOVE | real_missing |  |  | missing |  |
| family_tree | FTT-REMOVE-ASK | real_missing |  |  | missing |  |
| family_tree | FTT-RENAME | real_missing |  |  | missing |  |
| family_tree | FTT-SCOPE-TREE | other_wording |  |  | missing | no evidence line |
| family_tree | FTT-VIEW-DATES | other_wording | packages/anthorum_family_tree/lib/src/family_tree_view.dart:408 | Born | gap closed |  |
| family_tree | FTT-VIEW-DEATH | other_wording | lib/widgets/date_format.dart:20 | Died | gap closed |  |
| graph | GRAPH-ADD-NOTE | real_missing |  |  | missing |  |
| graph | GRAPH-EDIT-LINK | real_missing |  |  | missing |  |
| graph | GRAPH-EMPTY | other_wording | lib/graph.dart:340 | Graph is empty | unframed |  |
| graph | GRAPH-ERROR | real_missing |  |  | missing |  |
| graph | GRAPH-LINK | real_missing |  |  | missing |  |
| graph | GRAPH-PALETTE | other_wording | lib/ds/constants.dart:235 |  | missing | evidence is only an icon name |
| graph | GRAPH-REMOVE-NOTE | real_missing |  |  | missing |  |
| graph | GRAPH-SEARCH | icon_only | lib/widgets/atlas_bar.dart:219 |  | unframed |  |
| graph | GRAPH-UNDO-REMOVE | elsewhere | lib/widgets/links_panel.dart:68 |  | unframed |  |
| journal | JRN-ADD-EVENT | real_missing |  |  | missing |  |
| journal | JRN-ADD-TASK | elsewhere | lib/app_mobile/review_flow.dart:183 |  | unframed |  |
| journal | JRN-AGENDA | other_wording | lib/widgets/today_dock.dart:77 |  | missing | same text already proves JRN-SCHEDULE |
| journal | JRN-COMPLETE-TASK | real_missing |  |  | missing |  |
| journal | JRN-DAY-MENU | icon_only | lib/app_mobile.dart:3160 |  | unframed |  |
| journal | JRN-EDIT-ENTRY | icon_only | lib/app_mobile/home_panes.dart:705 |  | unframed |  |
| journal | JRN-EDIT-TASK | real_missing |  |  | missing |  |
| journal | JRN-REMOVE-TASK | real_missing |  |  | missing |  |
| journal | JRN-SCOPE | real_missing |  |  | missing |  |
| journal | JRN-SEARCH | real_missing |  |  | missing |  |
| journal | JRN-SYNC-ERROR | real_missing |  |  | missing |  |
| journal | JRN-SYNC-NOW | real_missing |  |  | missing |  |
| journal | JRN-UNDO-REMOVE-TASK | real_missing |  |  | missing |  |
| library | LIB-EDIT-ITEM | icon_only | lib/app_mobile/home_panes.dart:724 |  | unframed |  |
| library | LIB-EMPTY-LIBRARY | real_missing |  |  | missing |  |
| library | LIB-ERROR-INDEX | other_wording | lib/knowledge_screen.dart:1420 | Index refresh failed | unframed |  |
| library | LIB-REMOVE-ASK | real_missing |  |  | missing |  |
| library | LIB-REMOVE-ITEM | real_missing |  |  | missing |  |
| library | LIB-SAVE-FROM-SEARCH | icon_only | lib/ds/constants.dart:232 |  | missing | evidence is only an icon name |
| library | LIB-SEARCH-OPEN | icon_only | lib/ds/page_header.dart:66 |  | unframed |  |
| lock | LOCK-CHANGE | elsewhere | lib/widgets/settings/folder_lock_page.dart:64 |  | unframed |  |
| lock | LOCK-EMPTY | real_missing |  |  | missing |  |
| lock | LOCK-MISMATCH | other_wording | lib/widgets/anthorum_password_dialog.dart:57 | The two passwords differ | unframed |  |
| lock | LOCK-TURN-OFF | other_wording | lib/widgets/settings/folder_lock_page.dart:218 | Remove Anthorum password | unframed |  |
| lock | LOCK-UNDO | real_missing |  |  | missing |  |
| news | CHAN-ADD | real_missing |  |  | missing |  |
| news | CHAN-EMPTY | real_missing |  |  | missing |  |
| news | CHAN-REMOVE | real_missing |  |  | missing |  |
| news | CHAN-UNDO | real_missing |  |  | missing |  |
| news | NEWS-ADD | real_missing |  |  | missing |  |
| news | NEWS-EMPTY | real_missing |  |  | missing |  |
| news | NEWS-REMOVE | real_missing |  |  | missing |  |
| news | NEWS-UNDO | real_missing |  |  | missing |  |
| nextcloud | NC-ERROR | elsewhere | lib/widgets/settings/sync_overview_page.dart:351 |  | unframed |  |
| nextcloud | NC-REMOVE | real_missing |  |  | missing |  |
| nextcloud | NC-REMOVE-ASK | real_missing |  |  | missing |  |
| nextcloud | NC-SYNC-NOW | real_missing |  |  | missing |  |
| notes | NOTES-ACT-OPEN-EDIT | real_missing |  |  | missing |  |
| notes | NOTES-ADD-BLANK | real_missing |  |  | missing |  |
| notes | NOTES-EMPTY | elsewhere | lib/widgets/work_surface.dart:950 |  | unframed |  |
| notes | NOTES-ERROR | other_wording | lib/app_mobile/home_panes.dart:475 | Could not save your page. Your edits are still here. | unframed |  |
| notes | NOTES-MORE | icon_only | lib/rich_editor/editor_widgets.dart:1264 |  | unframed |  |
| notes | NOTES-REMOVE | real_missing |  |  | missing |  |
| notes | NOTES-REMOVE-ASK | real_missing |  |  | missing |  |
| scanner | SCAN-DELETE | real_missing |  |  | missing |  |
| scanner | SCAN-MOVE | real_missing |  |  | missing |  |
| scanner | SCAN-UNDO | real_missing |  |  | missing |  |
| scanner | SCAN-VIEW-NEEDS-CHECK | other_wording | lib/scan/scan_screens.dart:293 | Read, check it · 2026-12-14 18:30 | unframed |  |
| settings | SET-COMMAND-ADD | real_missing |  |  | missing |  |
| settings | SET-COMMAND-EDIT | real_missing |  |  | missing |  |
| settings | SET-COMMAND-REMOVE | real_missing |  |  | missing |  |
| settings | SET-COMMANDS-EMPTY | other_wording | lib/widgets/settings/commands_page.dart:61 | No short commands | unframed |  |
| settings | SET-IMPORT-ERROR | elsewhere | lib/app_mobile/vault_import_flow.dart:523 |  | unframed |  |
| settings | SET-REMOVE-MODULE | elsewhere | lib/app_mobile/module_flow.dart:176 |  | unframed |  |
| settings | SET-RUN-ERROR | real_missing |  |  | missing |  |
| settings | SET-SEARCH-EMPTY | real_missing |  |  | missing |  |
| settings | SET-UNDO | real_missing |  |  | missing |  |
| sharing | SH-EMPTY | real_missing |  |  | missing |  |
| sharing | SH-ERROR-SEND | real_missing |  |  | missing |  |
| sharing | SH-REMOVE | real_missing |  |  | missing |  |
| sharing | SH-REMOVE-ASK | real_missing |  |  | missing |  |
| updates | UP-CANCEL-DOWNLOAD | real_missing |  |  | missing |  |
| updates | UP-EMPTY | elsewhere | lib/app_mobile/update_flow.dart:42 |  | unframed |  |
| updates | UP-ERROR-CHECK | other_wording | lib/app_mobile/update_flow.dart:42 | Couldn't check for updates | unframed |  |
| updates | UP-ERROR-INSTALL | elsewhere | lib/android_updater.dart:134 |  | unframed |  |
| vaults | VAULT-EMPTY | real_missing |  |  | missing |  |
| vaults | VAULT-ERROR | elsewhere | lib/app_mobile/vault_lifecycle.dart:248 |  | unframed |  |
| vaults | VAULT-MOVE | icon_only | lib/widgets/vaults_sheet.dart:68 |  | unframed |  |
| vaults | VAULT-REMOVE | other_wording | lib/widgets/vaults_sheet.dart:81 | Disconnect (keep files) | unframed |  |
| vaults | VAULT-REMOVE-ASK | real_missing |  |  | missing |  |
| vaults | VAULT-RENAME | icon_only | lib/widgets/vaults_sheet.dart:63 |  | unframed |  |
| whiteboard | WB-ACT-LINK | real_missing |  |  | missing |  |
| whiteboard | WB-ACT-PREVIEW | real_missing |  |  | missing |  |
| whiteboard | WB-ACT-ZOOM | real_missing |  |  | missing |  |
| whiteboard | WB-EDIT-NODE | other_wording | lib/widgets/whiteboard.dart:230 |  | missing | same text already proves WB-RENAME-NODE |
| whiteboard | WB-EMPTY | other_wording | lib/widgets/whiteboard.dart:2015 | This whiteboard is empty | unframed |  |
| whiteboard | WB-ERROR-MERMAID | real_missing |  |  | missing |  |
| whiteboard | WB-REMOVE-NODE | other_wording | lib/widgets/whiteboard.dart:1896 | Delete selected card | unframed |  |
| whiteboard | WB-UNDO-REMOVE | real_missing |  |  | missing |  |
