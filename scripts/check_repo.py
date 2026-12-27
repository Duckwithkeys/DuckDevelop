#!/usr/bin/env python3
"""Check repository bookkeeping that the compiler cannot see.

Run before pushing and before a release. It verifies:
- AGENTS.md exists and CLAUDE.md links to it.
- Every skill in .agents/skills/ has a valid link in .claude/skills/ (and no
  dangling links remain in .claude/skills/).
- CHANGELOG.md has a valid `## [X.Y.Z] — YYYY-MM-DD` release heading.
- scripts/build.sh exists and is executable.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import sys


CHANGELOG_HEADING = re.compile(r"^## \[\d+\.\d+\.\d+\]\s+[—-]\s+\d{4}-\d{2}-\d{2}\s*$", re.MULTILINE)


def problems(root: Path) -> list[str]:
    found: list[str] = []

    agents = root / "AGENTS.md"
    claude = root / "CLAUDE.md"
    if not agents.is_file():
        found.append("AGENTS.md is missing from the repository root.")
    elif not claude.exists() or claude.resolve() != agents.resolve():
        found.append("CLAUDE.md must link to AGENTS.md.")

    agents_skills = root / ".agents" / "skills"
    claude_skills = root / ".claude" / "skills"
    if agents_skills.is_dir():
        expected = sorted(
            p.parent.name for p in agents_skills.glob("*/SKILL.md") if p.is_file()
        )
        for name in expected:
            link = claude_skills / name
            target = agents_skills / name
            if not link.exists() or link.resolve() != target.resolve():
                found.append(f".claude/skills/{name} must link to .agents/skills/{name}.")
        if claude_skills.is_dir():
            for entry in sorted(claude_skills.iterdir()):
                if not entry.exists():
                    found.append(f".claude/skills/{entry.name} is a broken symlink.")

    changelog = root / "CHANGELOG.md"
    if not changelog.is_file():
        found.append("CHANGELOG.md is missing from the repository root.")
    elif not CHANGELOG_HEADING.search(changelog.read_text(encoding="utf-8")):
        found.append("CHANGELOG.md has no valid `## [X.Y.Z] — YYYY-MM-DD` release heading.")

    build_script = root / "scripts" / "build.sh"
    if not build_script.is_file():
        found.append("scripts/build.sh is missing.")
    elif not os.access(build_script, os.X_OK):
        found.append("scripts/build.sh must be executable (`chmod +x scripts/build.sh`).")

    return found


if __name__ == "__main__":
    argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    ).parse_args()
    found = problems(Path(__file__).resolve().parents[1])
    for problem in found:
        print(problem, file=sys.stderr)
    if found:
        sys.exit(1)
    print("Agent links, changelog, and build script are up to date.")
