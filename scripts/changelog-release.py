#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Gathers .changelog/*.md fragments and CHANGELOG.md's [Unreleased] section into a version section.

Usage: scripts/changelog-release.py VERSION [DATE]   (DATE defaults to today, UTC)
"""
import datetime
import pathlib
import re
import sys

ORDER = ["Added", "Changed", "Deprecated", "Removed", "Fixed", "Security", "Performance"]
ROOT = pathlib.Path(__file__).resolve().parent.parent
CHANGELOG = ROOT / "CHANGELOG.md"
FRAGMENTS = ROOT / ".changelog"


def sections(text):
    """Maps each `### Heading` to its entry lines, in order of appearance."""
    result, heading = {}, None
    for line in text.splitlines():
        match = re.match(r"^### (.+?)\s*$", line)
        if match:
            heading = match.group(1)
            result.setdefault(heading, [])
        elif line.strip() and heading is not None:
            result[heading].append(line.rstrip())
        elif line.strip():
            sys.exit(f"changelog: text outside a ### section: {line!r}")
    return result


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    version = sys.argv[1]
    date = sys.argv[2] if len(sys.argv) == 3 else datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    changelog = CHANGELOG.read_text()
    if f"## [{version}]" in changelog:
        sys.exit(f"changelog: {version} already has a section")

    start = changelog.index("## [Unreleased]")
    body_start = changelog.index("\n", start) + 1
    end = changelog.index("\n## [", body_start) + 1

    merged = {}
    fragments = sorted(p for p in FRAGMENTS.glob("*.md") if p.name != "README.md")
    for text in [changelog[body_start:end]] + [p.read_text() for p in fragments]:
        for heading, lines in sections(text).items():
            merged.setdefault(heading, []).extend(lines)
    merged = {h: lines for h, lines in merged.items() if lines}
    if not merged:
        print("changelog: nothing to release")
        return

    headings = [h for h in ORDER if h in merged] + [h for h in merged if h not in ORDER]
    released = "".join(f"### {h}\n" + "\n".join(merged[h]) + "\n\n" for h in headings)
    changelog = (
        changelog[:start]
        + "## [Unreleased]\n\n"
        + f"## [{version}] - {date}\n\n"
        + released
        + changelog[end:]
    )

    link = re.search(r"^\[Unreleased\]: (\S+)/compare/(\S+)\.\.\.main$", changelog, re.M)
    if link:
        repo, previous = link.group(1), link.group(2)
        changelog = changelog.replace(
            link.group(0),
            f"[Unreleased]: {repo}/compare/v{version}...main\n[{version}]: {repo}/compare/{previous}...v{version}",
        )

    CHANGELOG.write_text(changelog)
    for fragment in fragments:
        fragment.unlink()
    print(f"changelog: released {version} from {len(fragments)} fragment(s)")


if __name__ == "__main__":
    main()
