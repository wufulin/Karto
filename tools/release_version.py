#!/usr/bin/env python3
"""Semantic Versioning planner and Release Notes renderer for Karto (Decision D-017).

Zero third-party dependencies (Python 3.12 stdlib only).

Strict three-segment SemVer rules (applied identically to 0.x and 1.x+):
  - MAJOR (+1.0.0): any commit with `!:` (e.g. `feat!:`, `fix!:`, `refactor!:`)
    or body/footer line starting with `BREAKING CHANGE:` / `BREAKING-CHANGE:`.
  - MINOR (+0.1.0): `feat:` commits.
  - PATCH (+0.0.1): `fix:`, `perf:`, `revert:`, or GitHub UI `Revert "..."` commits.
  - No release: commits containing only `docs:`, `chore:`, `ci:`, `build:`, `test:`,
    `style:`, `refactor:` (without `!` / `BREAKING CHANGE:`), or when HEAD contains
    `[skip release]`.
"""
from __future__ import annotations

import argparse
import dataclasses
import json
import re
import subprocess
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

STABLE_TAG_RE = re.compile(r"^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")
ANY_TAG_RE = re.compile(
    r"^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?$"
)
CONVENTIONAL_RE = re.compile(
    r"^(?P<type>[A-Za-z]+)(?:\((?P<scope>[^)\r\n]+)\))?(?P<bang>!)?:\s*(?P<desc>.+)$"
)
GITHUB_REVERT_RE = re.compile(r'^Revert\s+"(.+)"\s*$')
BREAKING_LINE_RE = re.compile(r"^BREAKING[ -]CHANGE:\s*(.+?)\s*$", re.MULTILINE)
SKIP_RELEASE_RE = re.compile(r"\[(?:skip\s+release|release\s+skip)\]", re.IGNORECASE)

BUMP_ORDER = {"none": 0, "patch": 1, "minor": 2, "major": 3}
PATCH_TYPES = {"fix", "perf", "revert"}
MINOR_TYPES = {"feat"}
NON_RELEASING_TYPES = {"docs", "chore", "ci", "build", "test", "style", "refactor"}


@dataclasses.dataclass(frozen=True)
class CommitInfo:
    sha: str
    short_sha: str
    subject: str
    body: str
    is_merge: bool
    commit_type: str
    scope: str
    description: str
    is_breaking: bool
    breaking_notes: tuple[str, ...]
    skip_release: bool
    bump: str


@dataclasses.dataclass(frozen=True)
class ReleasePlan:
    should_release: bool
    tag: str
    version: str
    semver: str
    base_tag: str
    bump: str
    prerelease: bool
    draft: bool
    publish_pages: bool
    create_tag: bool
    reason: str
    commits: tuple[CommitInfo, ...]

    def to_output_dict(self) -> dict[str, str]:
        return {
            "should_release": "true" if self.should_release else "false",
            "tag": self.tag,
            "version": self.version,
            "semver": self.semver,
            "base_tag": self.base_tag,
            "bump": self.bump,
            "prerelease": "true" if self.prerelease else "false",
            "draft": "true" if self.draft else "false",
            "publish_pages": "true" if self.publish_pages else "false",
            "create_tag": "true" if self.create_tag else "false",
            "reason": self.reason,
        }


def run_git(repo_root: Path, *args: str, check: bool = True) -> str:
    res = subprocess.run(
        ["git", *args],
        cwd=repo_root,
        capture_output=True,
        text=True,
        check=False,
    )
    if check and res.returncode != 0:
        detail = (res.stderr or res.stdout).strip()
        raise RuntimeError(f"git {' '.join(args)} failed: {detail}")
    return res.stdout


def parse_stable_tag(tag: str) -> tuple[int, int, int] | None:
    match = STABLE_TAG_RE.match(tag.strip())
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)), int(match.group(3)))


def bundle_build(number: int) -> str:
    if not 10_000 <= number <= 99_999_999:
        raise ValueError("Build number must fit CFBundleVersion (10000..99999999)")
    return f"{number // 10000}.{number // 100 % 100}.{number % 100}"


def normalize_tag(raw_tag: str) -> tuple[str, str, str, bool]:
    """Validate and normalize a SemVer tag.

    Returns `(tag, safe_version, numeric_semver, is_prerelease)`.
    """
    cleaned = raw_tag.strip()
    match = ANY_TAG_RE.match(cleaned)
    if not match:
        raise ValueError(
            f"Invalid release tag {raw_tag!r}: expected SemVer vMAJOR.MINOR.PATCH[-prerelease]"
        )
    major, minor, patch = int(match.group(1)), int(match.group(2)), int(match.group(3))
    prerelease = match.group(4) or ""
    if prerelease and any(not item or (item.isdigit() and len(item) > 1 and item.startswith("0"))
                          for item in prerelease.split(".")):
        raise ValueError("Invalid prerelease identifiers")
    semver = f"{major}.{minor}.{patch}"
    version = f"{semver}-{prerelease}" if prerelease else semver
    safe_version = re.sub(r"[^A-Za-z0-9._-]+", "-", version).strip("-")
    tag = f"v{version}"
    return tag, safe_version, semver, bool(prerelease)


def apply_bump(base: tuple[int, int, int], bump: str) -> tuple[int, int, int]:
    major, minor, patch = base
    if bump == "major":
        return (major + 1, 0, 0)
    if bump == "minor":
        return (major, minor + 1, 0)
    if bump == "patch":
        return (major, minor, patch + 1)
    raise ValueError(f"Unsupported bump level: {bump!r}")


def format_semver_tag(ver: tuple[int, int, int]) -> str:
    return f"v{ver[0]}.{ver[1]}.{ver[2]}"


def classify_commit(sha: str, parents: str, subject: str, body: str) -> CommitInfo:
    short_sha = sha[:7]
    norm_body = body.replace("\r\n", "\n")
    is_merge = len([p for p in parents.split() if p]) > 1
    breaking_notes = tuple(
        m.group(1).strip() for m in BREAKING_LINE_RE.finditer(norm_body) if m.group(1).strip()
    )
    has_breaking_footer = bool(breaking_notes)
    skip_release = bool(SKIP_RELEASE_RE.search(f"{subject}\n{norm_body}"))

    if is_merge:
        bump = "major" if has_breaking_footer else "none"
        return CommitInfo(
            sha=sha,
            short_sha=short_sha,
            subject=subject,
            body=norm_body,
            is_merge=True,
            commit_type="merge",
            scope="",
            description=subject,
            is_breaking=has_breaking_footer,
            breaking_notes=breaking_notes,
            skip_release=skip_release,
            bump=bump,
        )

    conv = CONVENTIONAL_RE.match(subject)
    if conv:
        ctype = conv.group("type").lower()
        scope = (conv.group("scope") or "").strip()
        desc = conv.group("desc").strip()
        is_breaking = bool(conv.group("bang")) or has_breaking_footer
        if is_breaking:
            bump = "major"
        elif ctype in MINOR_TYPES:
            bump = "minor"
        elif ctype in PATCH_TYPES:
            bump = "patch"
        else:
            bump = "none"
        return CommitInfo(
            sha=sha,
            short_sha=short_sha,
            subject=subject,
            body=norm_body,
            is_merge=False,
            commit_type=ctype,
            scope=scope,
            description=desc,
            is_breaking=is_breaking,
            breaking_notes=breaking_notes,
            skip_release=skip_release,
            bump=bump,
        )

    rev_match = GITHUB_REVERT_RE.match(subject)
    if rev_match:
        is_breaking = has_breaking_footer
        return CommitInfo(
            sha=sha,
            short_sha=short_sha,
            subject=subject,
            body=norm_body,
            is_merge=False,
            commit_type="revert",
            scope="",
            description=subject,
            is_breaking=is_breaking,
            breaking_notes=breaking_notes,
            skip_release=skip_release,
            bump="major" if is_breaking else "patch",
        )

    return CommitInfo(
        sha=sha,
        short_sha=short_sha,
        subject=subject,
        body=norm_body,
        is_merge=False,
        commit_type="other",
        scope="",
        description=subject,
        is_breaking=has_breaking_footer,
        breaking_notes=breaking_notes,
        skip_release=skip_release,
        bump="major" if has_breaking_footer else "none",
    )


def find_stable_tags(repo_root: Path, rev: str | None = None) -> list[tuple[tuple[int, int, int], str]]:
    args = ["tag", "--merged", rev] if rev else ["tag", "-l"]
    raw = run_git(repo_root, *args)
    parsed: list[tuple[tuple[int, int, int], str]] = []
    for line in raw.splitlines():
        name = line.strip()
        ver = parse_stable_tag(name)
        if ver is not None:
            parsed.append((ver, name))
    parsed.sort(key=lambda item: item[0], reverse=True)
    return parsed


def tags_pointing_at(repo_root: Path, rev: str) -> list[str]:
    raw = run_git(repo_root, "tag", "--points-at", rev)
    return [line.strip() for line in raw.splitlines() if line.strip()]


def all_repo_tags(repo_root: Path) -> set[str]:
    raw = run_git(repo_root, "tag", "-l")
    return {line.strip() for line in raw.splitlines() if line.strip()}


def read_commits(repo_root: Path, base_tag: str, rev: str) -> list[CommitInfo]:
    rev_range = f"{base_tag}..{rev}" if base_tag else rev
    raw = run_git(
        repo_root,
        "log",
        "--format=%H%x1f%P%x1f%s%x1f%b%x1e",
        rev_range,
    )
    commits: list[CommitInfo] = []
    for record in raw.split("\x1e"):
        record = record.strip("\r\n")
        if not record:
            continue
        parts = record.split("\x1f", 3)
        if len(parts) < 4:
            continue
        sha, parents, subject, body = parts
        commits.append(classify_commit(sha.strip(), parents.strip(), subject.strip(), body.strip()))
    return commits


def plan_release(
    repo_root: Path,
    *,
    rev: str = "HEAD",
    event: str = "push",
    ref_name: str = "",
    explicit_tag: str = "",
    bump_override: str = "auto",
    draft: bool = False,
) -> ReleasePlan:
    all_tags = all_repo_tags(repo_root)
    reachable_stable = find_stable_tags(repo_root, rev)
    latest_ver, latest_tag = reachable_stable[0] if reachable_stable else ((0, 0, 0), "")

    # Case 1: Tag push (`refs/tags/v*`) or explicit tag passed via workflow_dispatch
    forced_tag = explicit_tag.strip() or (ref_name.strip() if event == "tag" else "")
    if forced_tag:
        tag, safe_version, semver, is_prerelease = normalize_tag(forced_tag)
        # Pick previous stable tag strictly different from target tag for changelog comparison
        base_tag = ""
        target_tuple = tuple(int(x) for x in semver.split("."))
        for ver, name in reachable_stable:
            if name != tag and ver <= target_tuple:
                base_tag = name
                break
        commits = tuple(read_commits(repo_root, base_tag, rev))
        create_tag = tag not in all_tags
        return ReleasePlan(
            should_release=True,
            tag=tag,
            version=safe_version,
            semver=semver,
            base_tag=base_tag,
            bump="manual",
            prerelease=is_prerelease,
            draft=draft,
            publish_pages=not draft and not is_prerelease,
            create_tag=create_tag,
            reason=f"Explicit release tag {tag}" + (f" (base {base_tag})" if base_tag else ""),
            commits=commits,
        )

    # Case 2: Manual bump override (`patch` | `minor` | `major`) via workflow_dispatch
    bump_mode = bump_override.strip().lower() or "auto"
    if bump_mode in {"patch", "minor", "major"}:
        next_ver = apply_bump(latest_ver, bump_mode)
        next_tag = format_semver_tag(next_ver)
        if next_tag in all_tags:
            raise ValueError(
                f"Computed tag {next_tag} already exists in repository; pass an explicit tag instead."
            )
        tag, safe_version, semver, is_prerelease = normalize_tag(next_tag)
        commits = tuple(read_commits(repo_root, latest_tag, rev))
        return ReleasePlan(
            should_release=True,
            tag=tag,
            version=safe_version,
            semver=semver,
            base_tag=latest_tag,
            bump=bump_mode,
            prerelease=is_prerelease,
            draft=draft,
            publish_pages=not draft and not is_prerelease,
            create_tag=True,
            reason=f"Manual {bump_mode} bump: {latest_tag or 'v0.0.0'} -> {tag}",
            commits=commits,
        )
    if bump_mode != "auto":
        raise ValueError(f"Unsupported bump option {bump_override!r}: expected auto|patch|minor|major")

    # Case 3: Automatic SemVer calculation from commits since latest reachable stable tag
    head_sha = run_git(repo_root, "rev-parse", "--short=7", rev).strip()
    head_stable_tags = [t for t in tags_pointing_at(repo_root, rev) if parse_stable_tag(t) is not None]
    if head_stable_tags:
        existing = sorted(head_stable_tags, key=lambda t: parse_stable_tag(t) or (0, 0, 0), reverse=True)[0]
        return ReleasePlan(
            should_release=False,
            tag="",
            version="",
            semver="",
            base_tag=existing,
            bump="none",
            prerelease=False,
            draft=draft,
            publish_pages=False,
            create_tag=False,
            reason=f"Commit {head_sha} is already tagged as {existing}.",
            commits=(),
        )

    commits = tuple(read_commits(repo_root, latest_tag, rev))
    if not commits:
        return ReleasePlan(
            should_release=False,
            tag="",
            version="",
            semver="",
            base_tag=latest_tag,
            bump="none",
            prerelease=False,
            draft=draft,
            publish_pages=False,
            create_tag=False,
            reason=f"No new commits since {latest_tag or 'initial commit'}.",
            commits=(),
        )

    if event == "push" and commits[0].skip_release:
        return ReleasePlan(
            should_release=False,
            tag="",
            version="",
            semver="",
            base_tag=latest_tag,
            bump="none",
            prerelease=False,
            draft=draft,
            publish_pages=False,
            create_tag=False,
            reason=f"HEAD commit {commits[0].short_sha} contains [skip release]; deferring release.",
            commits=commits,
        )

    highest_bump = "none"
    for commit in commits:
        if BUMP_ORDER[commit.bump] > BUMP_ORDER[highest_bump]:
            highest_bump = commit.bump

    if highest_bump == "none":
        return ReleasePlan(
            should_release=False,
            tag="",
            version="",
            semver="",
            base_tag=latest_tag,
            bump="none",
            prerelease=False,
            draft=draft,
            publish_pages=False,
            create_tag=False,
            reason=(
                f"No releasable commits since {latest_tag or 'initial commit'} "
                f"({len(commits)} non-releasing commit(s): docs/chore/ci/test/style/refactor)."
            ),
            commits=commits,
        )

    next_ver = apply_bump(latest_ver, highest_bump)
    next_tag = format_semver_tag(next_ver)
    if next_tag in all_tags:
        raise ValueError(
            f"Computed tag {next_tag} already exists in repository (latest reachable tag was {latest_tag or 'none'})."
        )
    tag, safe_version, semver, is_prerelease = normalize_tag(next_tag)
    return ReleasePlan(
        should_release=True,
        tag=tag,
        version=safe_version,
        semver=semver,
        base_tag=latest_tag,
        bump=highest_bump,
        prerelease=is_prerelease,
        draft=draft,
        publish_pages=not draft and not is_prerelease,
        create_tag=True,
        reason=(
            f"Auto {highest_bump} bump from {len(commits)} commit(s): "
            f"{latest_tag or 'v0.0.0'} -> {tag}"
        ),
        commits=commits,
    )


def format_plan_summary(plan: ReleasePlan) -> str:
    lines = [
        "## Karto Release Plan",
        "",
        f"- **Release**: `{'YES' if plan.should_release else 'SKIP'}`",
        f"- **Decision**: {plan.reason}",
    ]
    if plan.should_release:
        lines.extend(
            [
                f"- **Target tag**: `{plan.tag}` (`bump={plan.bump}`, `prerelease={str(plan.prerelease).lower()}`, `draft={str(plan.draft).lower()}`)",
                f"- **Previous tag**: `{plan.base_tag or 'none'}`",
                f"- **Refresh GitHub Pages**: `{'yes' if plan.publish_pages else 'no'}`",
            ]
        )
    if plan.commits:
        lines.extend(
            [
                "",
                "| Commit | Type | Bump | Subject |",
                "|---|---|---|---|",
            ]
        )
        for commit in plan.commits:
            if commit.is_merge and commit.bump == "none":
                continue
            ctype = f"{commit.commit_type}!" if commit.is_breaking else commit.commit_type
            safe_subject = commit.subject.replace("|", "\\|")
            lines.append(f"| `{commit.short_sha}` | `{ctype}` | `{commit.bump}` | {safe_subject} |")
    return "\n".join(lines) + "\n"


def extract_changelog_section(changelog_path: Path, version: str) -> str:
    """Return curated body under `## [<version>]` from CHANGELOG.md if present."""
    if not changelog_path.is_file():
        return ""
    text = changelog_path.read_text(encoding="utf-8")
    heading_re = re.compile(rf"^##\s+\[{re.escape(version)}\](?:\s+-\s+.*)?\s*$")
    lines = text.splitlines()
    start_idx: int | None = None
    for idx, line in enumerate(lines):
        if heading_re.match(line.strip()):
            start_idx = idx + 1
            break
    if start_idx is None:
        return ""

    collected: list[str] = []
    for line in lines[start_idx:]:
        stripped = line.strip()
        if stripped.startswith("## ") or stripped == "---":
            break
        collected.append(line)
    return "\n".join(collected).strip()


def format_commit_bullet(commit: CommitInfo) -> str:
    prefix = f"**{commit.scope}**: " if commit.scope else ""
    return f"- {prefix}{commit.description} (`{commit.short_sha}`)"


def generate_commit_changelog(commits: list[CommitInfo]) -> str:
    breaking: list[str] = []
    features: list[str] = []
    fixes_perf: list[str] = []
    others: list[str] = []

    for commit in commits:
        if commit.is_merge and not commit.is_breaking:
            continue
        if commit.is_breaking:
            bullet = format_commit_bullet(commit)
            if commit.breaking_notes:
                detail = "; ".join(commit.breaking_notes)
                bullet = f"{bullet} — {detail}"
            breaking.append(bullet)
        elif commit.commit_type in MINOR_TYPES:
            features.append(format_commit_bullet(commit))
        elif commit.commit_type in PATCH_TYPES:
            fixes_perf.append(format_commit_bullet(commit))
        elif not commit.is_merge:
            others.append(format_commit_bullet(commit))

    sections: list[str] = []
    if breaking:
        sections.append("### Breaking Changes\n\n" + "\n".join(breaking))
    if features:
        sections.append("### Features\n\n" + "\n".join(features))
    if fixes_perf:
        sections.append("### Fixes & Performance\n\n" + "\n".join(fixes_perf))
    if others:
        sections.append("### Other Changes\n\n" + "\n".join(others))
    return "\n\n".join(sections).strip()


def render_release_notes(
    *,
    tag: str,
    version: str,
    base_tag: str,
    repo: str,
    mac_meta: dict,
    win_meta: dict,
    changelog_path: Path,
    commits: list[CommitInfo],
) -> str:
    mac_status = (
        "Signed & Notarized"
        if mac_meta.get("signed") and mac_meta.get("notarized")
        else ("Signed (Developer ID)" if mac_meta.get("signed") else "Unsigned (ad-hoc arm64)")
    )
    mac_note = ""
    if not mac_meta.get("signed"):
        mac_note = (
            "\n> [!NOTE]\n"
            "> The macOS installer uses an ad-hoc signature. Check the download source and SHA-256 before installation.\n"
        )

    header = textwrap.dedent(
        f"""\
        # Karto {tag}

        > [!IMPORTANT]
        > **BYOG & Personal Use Only（自备资产 · 仅限自用）**
        > - This release distributes **only the Karto desktop launcher installers** (MIT License) together with `LICENSE`, `NOTICE`, and `THIRD_PARTY_LICENSES.md`.
        > - It contains **no games, firmware, decryption keys, or derived binaries**.
        > - Any `.app`, `.apk`, or `.exe` packages you build locally from your own dumped console files are **strictly for personal use only — never share or redistribute them**.
        > - Karto is a non-commercial open-source project and is **not affiliated with Nintendo**.
        """
    )

    curated = extract_changelog_section(changelog_path, version)
    changes_body = curated or generate_commit_changelog(commits)
    if not changes_body:
        changes_body = f"See [CHANGELOG.md](https://github.com/{repo}/blob/main/CHANGELOG.md) for details."

    footer_links: list[str] = []
    if base_tag:
        footer_links.append(
            f"**Full Changelog**: [`{base_tag}...{tag}`](https://github.com/{repo}/compare/{base_tag}...{tag})"
        )
    footer_links.append(f"**Changelog**: [CHANGELOG.md](https://github.com/{repo}/blob/main/CHANGELOG.md)")
    links_block = "\n".join(footer_links)

    msi_row = f'| Windows 11 x64 | `{win_meta["msi"]}` | MSI Installer |' if win_meta.get("msi") else ""
    installers_section = textwrap.dedent(
        f"""\

        ## Included Installers & Verification Files

        | Platform | File | Details |
        |---|---|---|
        | macOS (Apple Silicon, macOS 14+) | `{mac_meta["artifact"]}` | {mac_status} |
        | Windows 11 x64 | `{win_meta["nsis"]}` | NSIS Installer |
        {msi_row}
        | Software Bill of Materials | `Karto-{version}-sbom.spdx.json` | SPDX 2.3 JSON |
        | Checksums | `SHA256SUMS.txt` | SHA-256 |

        ## Verify Integrity

        ```bash
        shasum -a 256 -c SHA256SUMS.txt
        ```

        ## Changes
        """
    )
    return f"{header}{mac_note}{installers_section}\n{changes_body}\n\n{links_block}\n"


def write_github_outputs(path: Path, outputs: dict[str, str]) -> None:
    with path.open("a", encoding="utf-8") as handle:
        for key, value in outputs.items():
            safe_val = str(value).replace("\r", " ").replace("\n", " ")
            handle.write(f"{key}={safe_val}\n")


def cmd_plan(args: argparse.Namespace) -> int:
    repo_root = Path(args.repo_root).resolve()
    draft = str(args.draft).strip().lower() in {"1", "true", "yes"}
    plan = plan_release(
        repo_root,
        rev=args.rev,
        event=args.event,
        ref_name=args.ref_name,
        explicit_tag=args.tag,
        bump_override=args.bump,
        draft=draft,
    )
    outputs = plan.to_output_dict()
    if args.github_output:
        write_github_outputs(Path(args.github_output), outputs)
    summary = format_plan_summary(plan)
    if args.summary_out:
        with Path(args.summary_out).open("a", encoding="utf-8") as handle:
            handle.write(summary)

    if args.format == "text":
        print(summary, end="")
    else:
        print(json.dumps(outputs, indent=2, ensure_ascii=False))
    return 0


def cmd_notes(args: argparse.Namespace) -> int:
    repo_root = Path(args.repo_root).resolve()
    mac_meta = json.loads(Path(args.macos_meta).read_text(encoding="utf-8"))
    win_meta = json.loads(Path(args.windows_meta).read_text(encoding="utf-8"))
    changelog_path = Path(args.changelog)
    if not changelog_path.is_absolute():
        changelog_path = repo_root / changelog_path

    commits = read_commits(repo_root, args.base_tag, args.rev)
    notes = render_release_notes(
        tag=args.tag,
        version=args.version,
        base_tag=args.base_tag,
        repo=args.repo,
        mac_meta=mac_meta,
        win_meta=win_meta,
        changelog_path=changelog_path,
        commits=commits,
    )
    if args.out:
        Path(args.out).write_text(notes, encoding="utf-8")
    else:
        print(notes, end="")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Karto SemVer release planner and notes renderer")
    sub = parser.add_subparsers(dest="command", required=True)

    p_plan = sub.add_parser("plan", help="Calculate whether and which SemVer tag to release")
    p_plan.add_argument("--repo-root", default=str(ROOT), help="Git repository root")
    p_plan.add_argument("--rev", default="HEAD", help="Target Git revision")
    p_plan.add_argument(
        "--event",
        choices=("push", "tag", "workflow_dispatch"),
        default="push",
        help="Trigger event type",
    )
    p_plan.add_argument("--ref-name", default="", help="Git ref name (used when --event=tag)")
    p_plan.add_argument("--tag", default="", help="Explicit release tag override")
    p_plan.add_argument(
        "--bump",
        default="auto",
        help="Bump mode: auto | patch | minor | major",
    )
    p_plan.add_argument("--draft", default="false", help="Publish as draft (true/false)")
    p_plan.add_argument("--format", choices=("json", "text"), default="json")
    p_plan.add_argument("--github-output", default="", help="Append key=value outputs to file")
    p_plan.add_argument("--summary-out", default="", help="Append Markdown summary to file")
    p_plan.set_defaults(func=cmd_plan)

    p_notes = sub.add_parser("notes", help="Render GitHub Release notes")
    p_notes.add_argument("--repo-root", default=str(ROOT), help="Git repository root")
    p_notes.add_argument("--tag", required=True, help="Release tag (e.g. v0.8.0)")
    p_notes.add_argument("--version", required=True, help="Safe display version (e.g. 0.8.0)")
    p_notes.add_argument("--base-tag", default="", help="Previous stable tag for commit range")
    p_notes.add_argument("--rev", default="HEAD", help="Target Git revision")
    p_notes.add_argument("--repo", default="wufulin/Karto", help="GitHub owner/repo slug")
    p_notes.add_argument("--macos-meta", required=True, help="Path to macos.json")
    p_notes.add_argument("--windows-meta", required=True, help="Path to windows.json")
    p_notes.add_argument("--changelog", default="CHANGELOG.md", help="Path to CHANGELOG.md")
    p_notes.add_argument("--out", default="", help="Write rendered Markdown to path")
    p_notes.set_defaults(func=cmd_notes)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
