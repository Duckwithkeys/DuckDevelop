#!/usr/bin/env python3
from __future__ import annotations

import os
from pathlib import Path
import tempfile
import unittest

from check_repo import problems


class CheckRepoTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tempdir.cleanup)
        self.root = Path(self.tempdir.name)
        (self.root / "AGENTS.md").write_text("# DuckDevelop\n", encoding="utf-8")
        (self.root / "CLAUDE.md").symlink_to("AGENTS.md")
        skill_dir = self.root / ".agents" / "skills" / "commit-messages"
        skill_dir.mkdir(parents=True)
        (skill_dir / "SKILL.md").write_text("# Commit messages\n", encoding="utf-8")
        claude_skills = self.root / ".claude" / "skills"
        claude_skills.mkdir(parents=True)
        (claude_skills / "commit-messages").symlink_to("../../.agents/skills/commit-messages")
        (self.root / "CHANGELOG.md").write_text(
            "# Changelog\n\n## [0.4.1] — 2026-12-26\n", encoding="utf-8"
        )
        scripts = self.root / "scripts"
        scripts.mkdir()
        build_sh = scripts / "build.sh"
        build_sh.write_text("#!/bin/sh\n", encoding="utf-8")
        os.chmod(build_sh, 0o755)

    def test_consistent_repository_has_no_problems(self) -> None:
        self.assertEqual(problems(self.root), [])

    def test_missing_claude_link_is_reported(self) -> None:
        (self.root / "CLAUDE.md").unlink()
        found = problems(self.root)
        self.assertEqual(found, ["CLAUDE.md must link to AGENTS.md."])

    def test_missing_skill_link_is_reported(self) -> None:
        release_dir = self.root / ".agents" / "skills" / "release"
        release_dir.mkdir(parents=True)
        (release_dir / "SKILL.md").write_text("# Release\n", encoding="utf-8")
        found = problems(self.root)
        self.assertEqual(found, [".claude/skills/release must link to .agents/skills/release."])

    def test_broken_skill_symlink_is_reported(self) -> None:
        (self.root / ".claude" / "skills" / "stale").symlink_to("../../.agents/skills/stale")
        found = problems(self.root)
        self.assertEqual(found, [".claude/skills/stale is a broken symlink."])

    def test_changelog_requires_valid_release_heading(self) -> None:
        (self.root / "CHANGELOG.md").write_text("# Changelog\n\nUnreleased\n", encoding="utf-8")
        found = problems(self.root)
        self.assertEqual(len(found), 1)
        self.assertIn("CHANGELOG.md has no valid", found[0])

    def test_non_executable_build_script_is_reported(self) -> None:
        os.chmod(self.root / "scripts" / "build.sh", 0o644)
        found = problems(self.root)
        self.assertEqual(len(found), 1)
        self.assertIn("scripts/build.sh must be executable", found[0])


if __name__ == "__main__":
    unittest.main()
