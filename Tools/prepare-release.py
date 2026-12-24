#!/usr/bin/env python3
"""Prepares the next release of a repository from the entries under "Unreleased" in CHANGELOG.md.

Prints the new version, or nothing when there is nothing to release. Only fixes raise the patch
number, a "Breaking:" entry the major one (the minor one before 1.0.0), anything else the minor one.
1.0.0 is never made here, it is a decision of a person.

usage: prepare-release.py <repository> <date YYYY-MM-DD> [--write]
"""
import json
import pathlib
import re
import subprocess
import sys

VERSION = re.compile(r"(\d+)\.(\d+)\.(\d+)")
FIXES = {"fixed", "security"}
# Where the applications keep the texts of the window after an update.
NOTES = {
    "Resources/Localization/en-US.json": ("updates", "notes"),
    "App/Localizable.xcstrings": ("strings", "updates.notes", "localizations"),
}


def unreleased(changelog):
    """The lines of the section and its range in the text, None when it is missing."""
    start = re.search(r"^## \[?Unreleased\]?[ \t]*$", changelog, re.M | re.I)
    if not start:
        return None
    following = re.compile(r"^## ", re.M).search(changelog, start.end())
    return start, following.start() if following else len(changelog)


def kind(section):
    """major, minor, patch, or None without entries."""
    heading, found = "", set()
    for line in section.splitlines():
        if line.startswith("### "):
            heading = line[4:].strip().lower()
        elif re.match(r"[-*] ", line):
            prefix = re.match(r"[-*] (?:\*\*)?(\w+):", line)
            word = prefix.group(1).lower() if prefix else ""
            if word == "breaking" or heading == "breaking":
                found.add("major")
            elif word in FIXES or heading in FIXES:
                found.add("patch")
            else:
                found.add("minor")
    return next((k for k in ("major", "minor", "patch") if k in found), None)


def following(previous, kind):
    major, minor, patch = previous
    if kind == "major" and major > 0:
        return major + 1, 0, 0
    if kind == "patch":
        return major, minor, patch + 1
    return major, minor + 1, 0


def heading(changelog, version, date):
    """In the form the last release has: brackets and a date only where they were."""
    last = re.search(r"^## (\[?)\d+\.\d+\.\d+\]?(.*)$", changelog, re.M)
    bracket, dated = (last.group(1), bool(re.search(r"\d{4}-\d\d-\d\d", last.group(2)))) if last else ("", False)
    return "## " + (f"[{version}]" if bracket else version) + (f" - {date}" if dated else "")


def notes(text, keys):
    value = json.loads(text)
    for key in keys:
        value = value.get(key) if isinstance(value, dict) else None
    return value


def main():
    root, date, write = pathlib.Path(sys.argv[1]), sys.argv[2], "--write" in sys.argv
    if not re.fullmatch(r"\d{4}-\d\d-\d\d", date):
        sys.exit("The date is not YYYY-MM-DD")

    def git(*arguments):
        return subprocess.run(["git", "-C", str(root), *arguments], check=True, capture_output=True, text=True).stdout

    path = root / "CHANGELOG.md"
    text = path.read_text(encoding="utf-8")
    found = unreleased(text)
    change = kind(text[found[0].end():found[1]]) if found else None
    tags = [tuple(map(int, m.groups())) for m in map(VERSION.fullmatch, git("tag", "--merged", "HEAD").split()) if m]
    if not tags:
        print("The first release is made by hand.", file=sys.stderr)
        return
    previous = max(tags)
    newest = re.search(r"^## \[?(\d+)\.(\d+)\.(\d+)\]?", text, re.M)
    if newest and tuple(map(int, newest.groups())) > previous:
        # Its tests failed after the merge. It is easy to miss, as nothing is left under "Unreleased".
        sys.exit(f"{'.'.join(newest.groups())} is in the changelog but has no tag. Fix main, run its tests and tag it by hand.")
    if not change:
        return
    version = ".".join(map(str, following(previous, change)))
    if git("tag", "--list", version).strip():
        sys.exit(f"The tag {version} exists")

    # The window after an update shows them, those of the last release must not come again.
    last = ".".join(map(str, previous))
    for name, keys in NOTES.items():
        if (root / name).exists():
            now = notes((root / name).read_text(encoding="utf-8"), keys)
            known = git("ls-tree", "--name-only", last, "--", name).strip()
            if now and known and now == notes(git("show", f"{last}:{name}"), keys):
                sys.exit(f"updates.notes are still those of {last}")

    if write:
        start, end = found
        released = heading(text, version, date)
        # An empty section for what comes next, as before.
        path.write_text(text[:start.start()] + start.group(0).rstrip() + "\n\n" + released + text[start.end():], encoding="utf-8")
        config = root / "Config/Version.xcconfig"
        if config.exists():
            content, count = re.subn(r"^MARKETING_VERSION = .*$", f"MARKETING_VERSION = {version}", config.read_text(encoding="utf-8"), flags=re.M)
            if count != 1:
                sys.exit("Config/Version.xcconfig does not have one MARKETING_VERSION")
            config.write_text(content, encoding="utf-8")
    print(version)


if __name__ == "__main__":
    main()
