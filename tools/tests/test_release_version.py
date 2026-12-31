"""Unit tests for Karto SemVer auto-versioning and release notes renderer (Decision D-017)."""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import release_version as rv  # noqa: E402


class GitRepoHelper:
    """Minimal isolated Git repository fixture for deterministic release planning tests."""

    def __init__(self, root: Path) -> None:
        self.root = root
        self.root.mkdir(parents=True, exist_ok=True)
        self._counter = 0
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Karto Test")
        self.git("config", "user.email", "test@karto.invalid")

    def git(self, *args: str) -> str:
        res = subprocess.run(
            ["git", *args],
            cwd=self.root,
            capture_output=True,
            text=True,
            check=True,
        )
        return res.stdout.strip()

    def commit(self, message: str, filename: str | None = None) -> str:
        self._counter += 1
        target = self.root / (filename or f"file_{self._counter}.txt")
        target.write_text(f"change {self._counter}\n", encoding="utf-8")
        self.git("add", str(target.relative_to(self.root)))
        self.git("commit", "-m", message)
        return self.git("rev-parse", "HEAD")

    def tag(self, name: str, message: str | None = None) -> None:
        if message:
            self.git("tag", "-a", name, "-m", message)
        else:
            self.git("tag", name)


class ReleaseVersionRulesTests(unittest.TestCase):
    def test_patch_bump_for_fix_perf_and_revert(self) -> None:
        for msg in (
            "fix(mac): prevent white window halo",
            "perf(engine): reduce Vulkan descriptor churn",
            "revert(win): restore previous IPC payload",
            'Revert "feat(mac): experimental toggle"',
        ):
            with self.subTest(msg=msg), tempfile.TemporaryDirectory() as tmp:
                repo = GitRepoHelper(Path(tmp))
                repo.commit("feat: initial release")
                repo.tag("v0.7.0", "Release v0.7.0")
                repo.commit(msg)

                plan = rv.plan_release(repo.root)
                self.assertTrue(plan.should_release)
                self.assertEqual(plan.bump, "patch")
                self.assertEqual(plan.tag, "v0.7.1")
                self.assertEqual(plan.version, "0.7.1")
                self.assertEqual(plan.semver, "0.7.1")
                self.assertEqual(plan.base_tag, "v0.7.0")
                self.assertTrue(plan.publish_pages)
                self.assertTrue(plan.create_tag)

    def test_minor_bump_for_feat_overrides_patch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.7.2", "Release v0.7.2")
            repo.commit("feat(mac): add TitleDB reverse index")
            repo.commit("fix(mac): fix bevel clipping")

            plan = rv.plan_release(repo.root)
            self.assertTrue(plan.should_release)
            self.assertEqual(plan.bump, "minor")
            self.assertEqual(plan.tag, "v0.8.0")
            self.assertEqual(plan.base_tag, "v0.7.2")

    def test_major_bump_even_in_0x_for_bang_and_breaking_footer(self) -> None:
        for msg in (
            "feat!: redesign save container format",
            "refactor(core)!: drop legacy layout",
            "fix(win): migrate config schema\n\nBREAKING CHANGE: config.json v1 is no longer supported.",
            "chore(release): 1.0 milestone\n\nBREAKING-CHANGE: stable public release.",
        ):
            with self.subTest(msg=msg.splitlines()[0]), tempfile.TemporaryDirectory() as tmp:
                repo = GitRepoHelper(Path(tmp))
                repo.commit("feat: baseline")
                repo.tag("v0.8.3", "Release v0.8.3")
                repo.commit("fix: minor tweak")
                repo.commit(msg)

                plan = rv.plan_release(repo.root)
                self.assertTrue(plan.should_release)
                self.assertEqual(plan.bump, "major")
                self.assertEqual(plan.tag, "v1.0.0")

    def test_non_releasing_commits_skip_release(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.8.0", "Release v0.8.0")
            repo.commit("docs: refresh README screenshots")
            repo.commit("chore(deps): tidy scripts")
            repo.commit("ci: cache cargo index")
            repo.commit("test: add golden fixture")
            repo.commit("refactor(mac): split helper methods")

            plan = rv.plan_release(repo.root)
            self.assertFalse(plan.should_release)
            self.assertEqual(plan.bump, "none")
            self.assertEqual(plan.tag, "")
            self.assertFalse(plan.publish_pages)

    def test_skip_release_marker_defers_until_next_push(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.8.0", "Release v0.8.0")
            repo.commit("feat(mac): part 1 [skip release]")

            deferred = rv.plan_release(repo.root, event="push")
            self.assertFalse(deferred.should_release)
            self.assertIn("[skip release]", deferred.reason)

            # Next commit is a fix, but accumulated unreleased commits still include part 1 feat -> minor!
            repo.commit("fix(mac): polish part 1")
            released = rv.plan_release(repo.root, event="push")
            self.assertTrue(released.should_release)
            self.assertEqual(released.bump, "minor")
            self.assertEqual(released.tag, "v0.9.0")

    def test_already_tagged_head_skips_duplicate_release(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.8.0", "Release v0.8.0")

            plan = rv.plan_release(repo.root, event="push")
            self.assertFalse(plan.should_release)
            self.assertIn("already tagged", plan.reason)

    def test_merge_commit_preserves_inner_pr_commits(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.8.0", "Release v0.8.0")
            repo.git("checkout", "-b", "fix/crash")
            repo.commit("fix(android): guard null surface")
            repo.git("checkout", "main")
            repo.git("merge", "--no-ff", "fix/crash", "-m", "Merge pull request #99 from wufulin/fix/crash")

            plan = rv.plan_release(repo.root)
            self.assertTrue(plan.should_release)
            self.assertEqual(plan.bump, "patch")
            self.assertEqual(plan.tag, "v0.8.1")

    def test_prerelease_tag_and_draft_do_not_publish_pages(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.8.0", "Release v0.8.0")
            repo.commit("feat: rc feature")
            repo.tag("v0.9.0-rc.1", "RC1")

            rc_plan = rv.plan_release(repo.root, event="tag", ref_name="v0.9.0-rc.1")
            self.assertTrue(rc_plan.should_release)
            self.assertTrue(rc_plan.prerelease)
            self.assertFalse(rc_plan.publish_pages)
            self.assertFalse(rc_plan.create_tag)
            self.assertEqual(rc_plan.base_tag, "v0.8.0")

            draft_plan = rv.plan_release(
                repo.root,
                event="workflow_dispatch",
                bump_override="minor",
                draft=True,
            )
            self.assertTrue(draft_plan.should_release)
            self.assertEqual(draft_plan.tag, "v0.9.0")
            self.assertTrue(draft_plan.draft)
            self.assertFalse(draft_plan.publish_pages)

    def test_render_notes_uses_curated_changelog_when_present_else_commits(self) -> None:
        mac_meta = {"artifact": "Karto-0.8.0-macos-arm64.dmg", "signed": True, "notarized": True}
        win_meta = {
            "nsis": "Karto-0.8.0-windows-x64-setup.exe",
            "msi": "Karto-0.8.0-windows-x64.msi",
            "signed": False,
        }
        with tempfile.TemporaryDirectory() as tmp:
            changelog = Path(tmp) / "CHANGELOG.md"
            changelog.write_text(
                "# Changelog\n\n## [0.8.0] - 2026-12-31\n\n### Added\n- Curated highlight.\n\n---\n\n## [0.7.0]\n- Old.\n",
                encoding="utf-8",
            )
            commits = [
                rv.classify_commit("abcdef1234567", "0000000", "feat(mac): auto bullet", ""),
                rv.classify_commit("1234567abcdef", "0000000", "fix(win): auto fix", ""),
            ]
            curated_notes = rv.render_release_notes(
                tag="v0.8.0",
                version="0.8.0",
                base_tag="v0.7.0",
                repo="wufulin/Karto",
                mac_meta=mac_meta,
                win_meta=win_meta,
                changelog_path=changelog,
                commits=commits,
            )
            self.assertIn("Curated highlight.", curated_notes)
            self.assertIn("Signed & Notarized", curated_notes)
            self.assertNotIn("com.apple.quarantine", curated_notes)
            self.assertNotIn("SmartScreen", curated_notes)
            self.assertNotIn("unsigned", curated_notes.lower())
            self.assertNotIn("Authenticode", curated_notes)
            self.assertIn("`Karto-0.8.0-windows-x64-setup.exe` | NSIS Installer", curated_notes)
            self.assertIn("`Karto-0.8.0-windows-x64.msi` | MSI Installer", curated_notes)
            self.assertIn("SHA256SUMS.txt", curated_notes)
            self.assertIn("compare/v0.7.0...v0.8.0", curated_notes)
            # Ensure multi-line changes never break dedent formatting of markdown headings
            self.assertIn("\n## Included Installers & Verification Files\n", curated_notes)
            self.assertIn("\n## Changes\n\n### Added\n", curated_notes)

            auto_notes = rv.render_release_notes(
                tag="v0.8.1",
                version="0.8.1",
                base_tag="v0.8.0",
                repo="wufulin/Karto",
                mac_meta={**mac_meta, "artifact": "Karto-0.8.1-macos-arm64.dmg"},
                win_meta=win_meta,
                changelog_path=changelog,
                commits=commits,
            )
            self.assertIn("\n## Included Installers & Verification Files\n", auto_notes)
            self.assertIn("### Features", auto_notes)
            self.assertIn("**mac**: auto bullet (`abcdef1`)", auto_notes)
            self.assertIn("### Fixes & Performance", auto_notes)
            self.assertIn("**win**: auto fix (`1234567`)", auto_notes)

    def test_cli_plan_and_notes_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = GitRepoHelper(tmp_path / "repo")
            repo.commit("feat: init")
            repo.tag("v0.8.0", "Release v0.8.0")
            repo.commit("fix(win): preserve UTF-8 path handling")

            gh_out = tmp_path / "gh_output.txt"
            summary_out = tmp_path / "summary.md"
            rc = rv.main(
                [
                    "plan",
                    "--repo-root",
                    str(repo.root),
                    "--event",
                    "push",
                    "--github-output",
                    str(gh_out),
                    "--summary-out",
                    str(summary_out),
                ]
            )
            self.assertEqual(rc, 0)
            kv = dict(line.split("=", 1) for line in gh_out.read_text(encoding="utf-8").splitlines())
            self.assertEqual(kv["should_release"], "true")
            self.assertEqual(kv["tag"], "v0.8.1")
            self.assertEqual(kv["bump"], "patch")
            self.assertEqual(kv["publish_pages"], "true")
            self.assertIn("v0.8.1", summary_out.read_text(encoding="utf-8"))

            mac_json = tmp_path / "macos.json"
            win_json = tmp_path / "windows.json"
            notes_out = tmp_path / "release-notes.md"
            mac_json.write_text(
                json.dumps({"artifact": "Karto-0.8.1-macos-arm64.dmg", "signed": True, "notarized": True}),
                encoding="utf-8",
            )
            win_json.write_text(
                json.dumps(
                    {
                        "nsis": "Karto-0.8.1-windows-x64-setup.exe",
                        "msi": "Karto-0.8.1-windows-x64.msi",
                        "signed": False,
                    }
                ),
                encoding="utf-8",
            )
            rc_notes = rv.main(
                [
                    "notes",
                    "--repo-root",
                    str(repo.root),
                    "--tag",
                    "v0.8.1",
                    "--version",
                    "0.8.1",
                    "--base-tag",
                    "v0.8.0",
                    "--macos-meta",
                    str(mac_json),
                    "--windows-meta",
                    str(win_json),
                    "--out",
                    str(notes_out),
                ]
            )
            self.assertEqual(rc_notes, 0)
            rendered = notes_out.read_text(encoding="utf-8")
            self.assertIn("# Karto v0.8.1", rendered)
            self.assertIn("preserve UTF-8 path handling", rendered)
            self.assertIn("compare/v0.8.0...v0.8.1", rendered)

    def test_current_repo_plans_v0_8_0_from_pending_commits(self) -> None:
        # Exercise the same history with both deferred and ordinary push heads.
        with tempfile.TemporaryDirectory() as tmp:
            repo = GitRepoHelper(Path(tmp))
            repo.commit("feat: baseline")
            repo.tag("v0.7.0")
            repo.commit("feat: pending feature")
            repo.commit("fix: defer publishing [skip release]")
            deferred = rv.plan_release(repo.root, event="push")
            self.assertFalse(deferred.should_release)
            self.assertFalse(deferred.create_tag)
            self.assertIn("[skip release]", deferred.reason)
            repo.commit("fix: follow-up")
            pending = rv.plan_release(repo.root, event="push")
            self.assertTrue(pending.should_release)
            self.assertEqual((pending.base_tag, pending.bump, pending.tag), ("v0.7.0", "minor", "v0.8.0"))

        # Keep the full-history sanity check, including a release-suppressed HEAD.
        stable = rv.find_stable_tags(ROOT, "HEAD")
        if stable and stable[0][1] == "v0.7.0":
            plan = rv.plan_release(ROOT, event="push")
            if plan.commits and plan.commits[0].skip_release:
                self.assertFalse(plan.should_release)
                self.assertIn("[skip release]", plan.reason)
                plan = rv.plan_release(ROOT, event="workflow_dispatch")
            self.assertTrue(plan.should_release)
            self.assertEqual(plan.bump, "minor")
            self.assertEqual(plan.tag, "v0.8.0")
            self.assertEqual(plan.base_tag, "v0.7.0")


if __name__ == "__main__":
    unittest.main()
