### Changed
- CHANGELOG entries are fragments in `.changelog/`, one file per pull request, gathered into a version section by
  the release workflow (`scripts/changelog-release.py`), so parallel pull requests no longer conflict. The missing
  sections for 0.7.0 to 0.10.0 are restored from the tags and commit history.
