# Tool catalogue

`gen.py` holds the table of 221 tools. `emit.py` turns it into
`ios/App/Albus/Models/StudyTool.swift`. Nothing edits that Swift file by hand.

```bash
python3 emit.py          # regenerate StudyTool.swift, then copy it into ios/
```

## Names, IDs and destinations

A tool's name is the site its tile opens. A tile opens `https://<host>` and
nothing more specific, so the host has to be one that answers on its own:
`usgs.gov`, `noisli.com` and `physicsclassroom.com` only answer with `www.`.

A tool's Swift case is derived from its name. To rename a tool without moving
its case, give it its old ID in `IDS` in `gen.py`, which `emit.py` reads.

When a site closes, delete its row from `gen.py` and its line in
`capabilities.py`, then regenerate. Four went this way on 15 November 2026: Open
Access Button (shut down 18 November 2025), typewritermode.com (the domain no
longer exists), Cram (retired 9 November 2026) and Socratic (now a Google Search
page).

## No logos

**A tool is its name and one line about why to open it.** It has no logo, and
nothing standing in for one: no letter, no symbol, no colour.

These are other companies' products and their logos are their trademarks. Albus
has no permission to use them, and App Store Review Guideline 5.2.1 says not to
without it. Builds 1 to 7 bundled 170 of them; they were removed on 26 December
2026, with the scripts that fetched them and the SF Symbol and colour each row
used to carry.

Two sets of tests in `ios/App/AlbusTests` guard against one coming back:

- `ToolLogoTests` (`ToolCatalogTests.swift`) fails if there is a picture file
  under `ios/App/Albus` other than the app's icon and the app's own line icons
  (`Assets.xcassets/Icons`, one for each `Icon`), if the built app has an image
  under a tool's name, ID or site, or if the code of the tool chip, the tool card
  or the sheet that asks before leaving Albus uses an `Image`, an `AsyncImage`,
  a `Label` or the first letters of the tool's name.
- `ToolRequestTests` (`ToolRequestTests.swift`) draws the card, the sheet
  that asks before leaving Albus and the chips of every tool, and fails if a `URLSession` request
  starts. It listens until about a second passes with nothing new, so it does not
  hear a request that starts later than that, or one from a background session.

A checkout from before that date can still have the old artwork in
`scripts/tools/logos/`. It is ignored by git and safe to delete.
