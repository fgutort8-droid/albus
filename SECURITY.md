# Security

## Reporting

Write to fgutort8@gmail.com. Please don't open a public issue for anything
exploitable.

## What we hold

Albus stores schoolwork belonging to teenagers. That shapes every decision:

- **Little about who they are.** Students sign in with Apple. Albus keeps the
  identifier Apple makes for it and the email address Apple shares, which can
  be a private relay address. It never asks Apple for a name.
- **Work goes out only with permission.** AI plans and marking send their text
  to Anthropic after the student agrees in the app. Submitted work is never
  saved in our database; the marks and feedback are, and feedback can quote it.
- **Students reach only their own data.** The database enforces that, not the
  app. See [the security model](docs/security-model.md).

The [privacy policy](https://albus-app.netlify.app/privacy/) says all of this in
full.

## If a key leaks, or something else goes wrong

Follow [the incident plan](docs/security/incident-runbook.md).

Server keys live in Supabase's secret store and nowhere else. CI fails any pull
request that adds something shaped like a live key.
