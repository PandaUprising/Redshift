#!/usr/bin/env python3
"""
Publish a GitHub release for Redshift: work out the version, write the
changelog from the commits since the last release, and attach Redshift.dmg.

Runs on GitHub Actions after the .dmg has been built. It is also safe to run
locally to preview what the next release would say:

    python3 scripts/make_release.py --dmg Redshift.dmg --dry-run

Version rules:
  - First release: uses VERSION from build.sh (e.g. v1.0).
  - After that: takes the higher of bumping the patch number for releases
    with new commits (v1.0 -> v1.0.1 -> v1.0.2 ...) and the VERSION file.
    Edit VERSION (e.g. to 1.3.0) when you want a minor version.
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys


def gh_api(path, method=None, **params):
    """Call the GitHub API. Without a method it is a GET, so params go in the
    query string; with a method they become body fields."""
    cmd = ["gh", "api"]
    if method:
        cmd += ["-X", method, path]
        for key, value in params.items():
            cmd += ["-f", f"{key}={value}"]
    else:
        if params:
            query = "&".join(f"{key}={value}" for key, value in params.items())
            path = f"{path}?{query}"
        cmd.append(path)
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"gh api {path} failed:\n{result.stderr}")
    return json.loads(result.stdout or "{}")


def gh_cli(*args):
    result = subprocess.run(["gh", *args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"gh {' '.join(args)} failed:\n{result.stderr}")
    return result.stdout


def version_from_repo():
    """Read VERSION; fall back to VERSION="..." in build.sh for older trees."""
    try:
        text = open("VERSION", encoding="utf-8").read().strip()
        if text:
            return text
    except OSError:
        pass
    try:
        text = open("build.sh", encoding="utf-8").read()
    except OSError:
        return None
    match = re.search(r'VERSION="([^"]+)"', text)
    return match.group(1) if match else None


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def normalise(tag):
    match = re.search(r"v?(\d+(?:\.\d+)*)", tag or "")
    return match.group(1) if match else None


def bump_patch(version):
    parts = version.split(".")
    while len(parts) < 2:
        parts.append("0")
    parts[-1] = str(int(parts[-1]) + 1)
    return ".".join(parts)


def version_tuple(version):
    parts = [int(p) for p in version.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


def commits_since(repo, tag, sha):
    comparison = gh_api(f"repos/{repo}/compare/{tag}...{sha}", per_page=100)
    return comparison.get("commits", [])


def all_commits(repo, sha, limit=50):
    return gh_api(f"repos/{repo}/commits", sha=sha, per_page=limit)


def build_changelog(commits):
    pulls, direct = [], []
    for commit in commits:
        message = (commit["commit"]["message"] or "").strip()
        subject = message.split("\n")[0]
        match = re.search(r"\(#(\d+)\)", subject) or re.search(r"Merge pull request #(\d+)", message)
        if match:
            pulls.append((int(match.group(1)), subject, commit["sha"][:7]))
        else:
            direct.append((subject, commit["sha"][:7]))

    lines = []
    if pulls:
        lines.append("### Merged pull requests")
        for number, subject, sha in sorted(pulls, key=lambda x: -x[0]):
            lines.append(f"- [#{number}](https://github.com/{os.environ.get('GITHUB_REPOSITORY', '')}/pull/{number}) {subject} (`{sha}`)")
        lines.append("")
    if direct:
        lines.append("### Changes")
        for subject, sha in direct:
            lines.append(f"- {subject} (`{sha}`)")
        lines.append("")
    if not lines:
        lines.append("- No recorded changes.")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dmg", default="Redshift.dmg", help="path to the packaged .dmg")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY"))
    parser.add_argument("--sha", default=os.environ.get("GITHUB_SHA"))
    parser.add_argument("--dry-run", action="store_true", help="print the release instead of publishing it")
    args = parser.parse_args()

    if not args.repo:
        sys.exit("error: no repository. Set GITHUB_REPOSITORY or pass --repo owner/name")
    if not args.sha:
        args.sha = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()

    releases = [r for r in gh_api(f"repos/{args.repo}/releases", per_page=100) if not r.get("draft")]

    if releases:
        previous = releases[0]
        commits = commits_since(args.repo, previous["tag_name"], args.sha)
        if not commits:
            print(f"Nothing to release: no commits since {previous['tag_name']}.")
            return
        bumped = bump_patch(normalise(previous["tag_name"]))
        declared = normalise(version_from_repo() or "")
        version = declared if declared and version_tuple(declared) > version_tuple(bumped) else bumped
    else:
        version = normalise(version_from_repo()) or "1.0"
        commits = all_commits(args.repo, args.sha)

    tag = f"v{version}"
    body = "\n".join([
        f"## Redshift {tag}",
        "",
        build_changelog(commits),
        "---",
        "",
        f"Built on GitHub Actions (macOS runner) from commit `{args.sha[:7]}`.",
        f"Requires macOS 15.4+ on Apple Silicon. The build is not signed with an Apple "
        "developer certificate, so Gatekeeper will ask you to confirm the first launch "
        "(right-click → Open, or `xattr -dr com.apple.quarantine Redshift.app`).",
    ])

    if not os.path.exists(args.dmg):
        sys.exit(f"error: {args.dmg} not found — run build.sh and package the .dmg first")

    size = os.path.getsize(args.dmg)
    checksum = sha256_of(args.dmg)
    body += f"\n\n`Redshift.dmg` — {size / 1024 / 1024:.1f} MB · sha256 `{checksum}`"

    if args.dry_run:
        print(f"Next release: {tag} ({len(commits)} commits since the previous release)\n")
        print(body)
        return

    existing = next((r for r in releases if r["tag_name"] == tag), None)
    if existing:
        gh_api(f"repos/{args.repo}/releases/{existing['id']}", method="PUT", body=body, name=f"Redshift {tag}")
        gh_cli("release", "upload", tag, args.dmg, "--clobber")
        print(f"Updated release {tag} with a new .dmg.")
    else:
        gh_cli("release", "create", tag, args.dmg,
               "--title", f"Redshift {tag}", "--notes", body, "--target", args.sha)
        print(f"Created release {tag}.")


if __name__ == "__main__":
    main()
