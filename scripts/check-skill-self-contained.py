#!/usr/bin/env python3
"""Fail if a skill references a file outside its own directory.

A skill is installed on its own -- `npx skills add`, a catalog install, or the
Lightspeed image mounting /skills/<product>/<skill>. A path that leaves the skill
directory does not exist in those installs, and the agent silently improvises
instead of failing. Hand off to another skill by *name*, and keep files several
skills need in shared/ (copied in by scripts/sync-shared.sh).

Flags, in every .md and .sh file of every skill (bundled schemas excluded):
  * a relative path containing ../ that resolves outside the skill directory
    (../SKILL.md from references/ is fine -- it stays inside)
  * <repo-root>/... paths, which only exist in a full clone
  * skills/<product>/<other-skill>/... paths naming a different skill's files

usage: scripts/check-skill-self-contained.py     exit 1 on any finding
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
REL = re.compile(r"(?:\.\./)+[A-Za-z0-9_.\-/]*")
REPO_ROOT = re.compile(r"<repo-root>/[A-Za-z0-9_.\-/]+")
SKILL_PATH = re.compile(r"skills/([a-z0-9-]+)/([a-z0-9-]+)/")


def skill_dirs():
    return sorted(p.parent for p in ROOT.glob("skills/*/*/SKILL.md"))


def files_in(skill):
    for f in sorted(skill.rglob("*")):
        if f.is_file() and f.suffix in {".md", ".sh"} and "assets/schemas" not in f.as_posix():
            yield f


def main():
    findings = []
    for skill in skill_dirs():
        product, name = skill.parent.name, skill.name
        for f in files_in(skill):
            rel_file = f.relative_to(ROOT)
            for lineno, line in enumerate(f.read_text(errors="replace").splitlines(), 1):
                for m in REL.finditer(line):
                    target = (f.parent / m.group(0)).resolve()
                    try:
                        target.relative_to(skill.resolve())
                    except ValueError:
                        findings.append(f"{rel_file}:{lineno}: '{m.group(0)}' leaves the skill directory")
                for m in REPO_ROOT.finditer(line):
                    findings.append(f"{rel_file}:{lineno}: '{m.group(0)}' only exists in a full clone")
                for m in SKILL_PATH.finditer(line):
                    if (m.group(1), m.group(2)) != (product, name):
                        findings.append(f"{rel_file}:{lineno}: names another skill's files "
                                        f"('{m.group(0)}') -- hand off by skill name instead")
    if findings:
        print("Skills must be self-contained:", file=sys.stderr)
        for line in findings:
            print(f"  {line}", file=sys.stderr)
        sys.exit(1)
    print(f"skills self-contained ({len(skill_dirs())} checked)")


if __name__ == "__main__":
    main()
