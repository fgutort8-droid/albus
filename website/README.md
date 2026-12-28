# albus-app.netlify.app

Static privacy (`/privacy/`), terms (`/terms/`) and support (`/support/`) pages.
No build step. The app links to these paths from `AppLinks.swift`.

Published on the owner's go, from this folder minus `README.md` and
`privacy-audit.md`, which stay internal. Republish whenever a page changes, and
before the app or server change it describes reaches anyone. The support address
is approved: fgutort8@gmail.com.

`_headers` is read by Netlify and is not a page. It tells browsers not to guess
file types or show these pages inside another site.

The privacy audit is recorded in `privacy-audit.md`. Keep it current when changing
marking, authentication, retention or billing. In particular, saved marking
feedback includes short excerpts: do not promise that no submitted text is stored.
