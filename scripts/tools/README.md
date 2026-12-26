# Tool catalogue

`gen.py` holds the table of 221 tools. `emit.py` turns it into
`ios/App/Albus/Models/StudyTool.swift`. Nothing edits that Swift file by hand.

```bash
python3 emit.py          # regenerate StudyTool.swift, then copy it into ios/
```

## Names, IDs and destinations

A tool's name is the site its tile opens. A tile opens `https://<host>` and
nothing more specific, so the host has to be one that answers on its own:
`usgs.gov` and `noisli.com` only answer with `www.`.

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

`ToolLogoTests` (in `ios/App/AlbusTests/ToolCatalogTests.swift`) fails if one
comes back: a picture other than the app's icon under `ios/App/Albus`, a mark
drawn where a tool is shown, or a picture the app downloads.
