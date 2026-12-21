# Changelog fragments

Each pull request adds its CHANGELOG entry here as its own file, instead of editing `CHANGELOG.md`.
Two pull requests never touch the same file, so their entries never conflict.

Name the file after the change, e.g. `http-routing.md`, and write it as Keep a Changelog
sections:

```markdown
### Added
- `HTTPRouting`: routes that match requests and build them from one description.

### Changed
- **Breaking:** `startServer` is now `HTTPServer.start`.
```

Use the headings `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`, `Security` or
`Performance`, and mark breaking changes with `**Breaking:**`.

The *Create Release Candidate* workflow runs `scripts/changelog-release.py`, which gathers these
files into a new version section of `CHANGELOG.md` and deletes them.
