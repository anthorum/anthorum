# Lens: flows and states

| ID | Check |
|---|---|
| ST-EMPTY | empty states say what this place is for and offer the next step |
| ST-LOAD | loading longer than 1 s shows progress, never a blank area |
| ST-ERROR | errors say what happened and what to do; no raw exceptions or paths |
| ST-OFFLINE | offline is visible and nothing is lost |
| ST-IDLE | first run and returning user both land somewhere useful |
| NAV-BACK | system Back closes the top layer (sheet, menu, dialog) first, then the page |
| NAV-DEPTH | primary tasks within 3 taps of a main tab |
| NAV-WHERE | the user can always tell where they are (title, selected tab) |
