# Security Policy

## Reporting a vulnerability

Please report security issues privately through GitHub's
[private vulnerability reporting](https://github.com/harshabala/better-finder/security/advisories/new)
for this repository. Do not open a public issue for a vulnerability.

Include the affected file or feature, steps to reproduce, and the macOS version.
This is a personal project maintained on a best-effort basis; there is no bug bounty
and no guaranteed response time.

## Supported versions

There is no packaged release yet. Only the `main` branch is supported.

## Threat model

- **Local, single-user desktop app.** Better Finder runs as the logged-in user and
  can read and change whatever that user can. It has no server component and no accounts.
- **Trusted local machine.** The metadata index (`~/Library/Application Support/BetterFinder/metadata-index.sqlite`)
  stores file paths and metadata unencrypted and relies on macOS user isolation.
  SQLite queries are parameterized.
- **No network by default.** Browsing, indexing and search are local. Network use is
  limited to user-initiated network volumes (NetFS / Bonjour) and the optional cloud AI
  client described below.
- **Secrets stay in the Keychain.** Optional OpenAI / Anthropic API keys and the passwords
  for encrypted disk images are stored in the macOS Keychain, not on disk or in source.
  No secrets are committed to this repository; CI uses no secrets.

## Known limitations

This repository was not part of the portfolio security audit; the items below come
from reading the code and are not yet addressed:

- **App Sandbox is disabled** (`com.apple.security.app-sandbox` is `false` in
  `BetterFinder.entitlements`), as is typical for a Finder replacement. A bug in file
  operations has the full reach of the user account.
- **Full Disk Access detection probes protected files** (TCC.db, Safari history,
  Messages, Mail) to check whether access is granted. It only checks readability, but
  the app is expected to run with Full Disk Access.
- **Background indexers run as launchd agents** with `KeepAlive`, installed by
  `scripts/install_indexer.sh`. They keep indexing until the agents are unloaded.
- **Cloud AI client (not yet wired into the UI).** If enabled in the future,
  `FileQAService` sends up to 1,000 characters from each of up to 5 files, with the
  question, to OpenAI or Anthropic. Treat that as data leaving the machine.
- **Unsigned builds.** There is no signed and notarized release yet; local builds are
  unsigned and Gatekeeper will warn.
