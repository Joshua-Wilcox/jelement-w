#!/usr/bin/env python3
"""Reproducible prepare/build/link/verify helper for the Beeper FLOE MatrixRustSDK fork.

Pins upstream matrix-rust-sdk commit, vendored ruma-events 0.36.0 crate checksum,
and explicit local patches without modifying ~/.cargo or performing destructive git resets.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from typing import Any

PATCH_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = PATCH_DIR.parents[2]
MANIFEST_PATH = PATCH_DIR / "manifest.json"
DEFAULT_BUILD_DIR = REPO_ROOT / ".sdk-build"
DEFAULT_SDK_DIR = DEFAULT_BUILD_DIR / "matrix-rust-sdk"
DEFAULT_CRATE_CACHE_DIR = DEFAULT_BUILD_DIR / "cache"
SYMLINK_NAME = "matrix-rust-components-swift"
STAMP_FILENAME = ".beeper-floe-applied.json"

TARGET_ALIASES = {
    "simulator": "aarch64-apple-ios-sim",
    "device": "aarch64-apple-ios",
    "macos": "aarch64-apple-darwin",
}
VALID_TARGETS = {
    "aarch64-apple-ios",
    "aarch64-apple-ios-sim",
    "aarch64-apple-darwin",
    "x86_64-apple-ios",
    "x86_64-apple-darwin",
}
VALID_PROFILES = {"dbg", "reldev", "reldbg", "release", "small-release-stripped"}


class HelperError(RuntimeError):
    """Raised on explicit verification or preparation failure."""


def sha256_file(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_manifest(manifest_path: pathlib.Path = MANIFEST_PATH) -> dict[str, Any]:
    try:
        return json.loads(manifest_path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise HelperError(f"Missing manifest: {manifest_path}") from exc
    except json.JSONDecodeError as exc:
        raise HelperError(f"Invalid JSON in manifest {manifest_path}: {exc}") from exc


def run_cmd(
    cmd: list[str],
    *,
    cwd: pathlib.Path | None = None,
    env: dict[str, str] | None = None,
    capture: bool = False,
    check: bool = True,
    input_bytes: bytes | None = None,
) -> subprocess.CompletedProcess[Any]:
    kwargs: dict[str, Any] = {
        "cwd": str(cwd) if cwd is not None else None,
        "env": env,
        "check": False,
    }
    if input_bytes is not None:
        kwargs["input"] = input_bytes
    if capture:
        kwargs["stdout"] = subprocess.PIPE
        kwargs["stderr"] = subprocess.PIPE
        if input_bytes is None:
            kwargs["text"] = True
    proc = subprocess.run(cmd, **kwargs)
    if check and proc.returncode != 0:
        details = ""
        if capture:
            stderr = proc.stderr.decode("utf-8", errors="replace") if isinstance(proc.stderr, bytes) else (proc.stderr or "")
            stdout = proc.stdout.decode("utf-8", errors="replace") if isinstance(proc.stdout, bytes) else (proc.stdout or "")
            combined = "\n".join(part for part in (stdout.strip(), stderr.strip()) if part)
            if combined:
                details = f"\n{combined}"
        raise HelperError(f"Command failed (exit {proc.returncode}): {' '.join(cmd)}{details}")
    return proc


def parse_patch_touched_paths(patch_path: pathlib.Path) -> set[str]:
    """Extract repo-relative paths modified by a unified git diff patch."""
    touched: set[str] = set()
    for line in patch_path.read_text(encoding="utf-8").splitlines():
        if line.startswith("+++ b/"):
            touched.add(line[6:].strip())
        elif line.startswith("--- a/"):
            rel = line[6:].strip()
            if rel != "/dev/null":
                touched.add(rel)
    return touched


def parse_version_tuple(version_str: str) -> tuple[int, ...]:
    match = re.search(r"(\d+)\.(\d+)(?:\.(\d+))?", version_str)
    if not match:
        return ()
    return tuple(int(part) for part in match.groups() if part is not None)


def cargo_home() -> pathlib.Path:
    env_home = os.environ.get("CARGO_HOME")
    return pathlib.Path(env_home).expanduser() if env_home else pathlib.Path.home() / ".cargo"


def find_or_fetch_crate_archive(
    crate_spec: dict[str, Any],
    *,
    explicit_archive: pathlib.Path | None,
    cache_dir: pathlib.Path,
    offline: bool,
) -> pathlib.Path:
    filename = f"{crate_spec['name']}-{crate_spec['version']}.crate"
    expected_sha = crate_spec["crate_sha256"]

    candidates: list[pathlib.Path] = []
    if explicit_archive is not None:
        if not explicit_archive.is_file():
            raise HelperError(f"Specified --crate-archive does not exist: {explicit_archive}")
        candidates.append(explicit_archive)
    else:
        candidates.extend(sorted((cargo_home() / "registry" / "cache").glob(f"*/{filename}")))
        local_cached = cache_dir / filename
        if local_cached.is_file():
            candidates.append(local_cached)

    for candidate in candidates:
        actual_sha = sha256_file(candidate)
        if actual_sha == expected_sha:
            return candidate
        if explicit_archive is not None:
            raise HelperError(
                f"Checksum mismatch for {candidate}: expected {expected_sha}, got {actual_sha}"
            )
        print(f"warning: ignoring cached {candidate} with unexpected sha256 {actual_sha}", file=sys.stderr)

    if offline:
        raise HelperError(
            f"Verified {filename} (sha256 {expected_sha}) not found in local cargo cache or {cache_dir}.\n"
            f"Run without --offline or pass --crate-archive PATH."
        )

    cache_dir.mkdir(parents=True, exist_ok=True)
    dest = cache_dir / filename
    tmp_dest = cache_dir / f"{filename}.tmp.{os.getpid()}"
    url = crate_spec["url"]
    print(f"-- Downloading {url}")
    try:
        with urllib.request.urlopen(url, timeout=60) as response, tmp_dest.open("wb") as out:
            shutil.copyfileobj(response, out)
        actual_sha = sha256_file(tmp_dest)
        if actual_sha != expected_sha:
            raise HelperError(
                f"Downloaded {filename} failed SHA-256 verification: expected {expected_sha}, got {actual_sha}"
            )
        tmp_dest.replace(dest)
    finally:
        if tmp_dest.exists():
            tmp_dest.unlink()
    return dest


def safe_extract_crate(archive_path: pathlib.Path, expected_prefix: str, target_parent: pathlib.Path) -> pathlib.Path:
    """Safely extract a verified .crate archive into target_parent without path traversal."""
    target_parent.mkdir(parents=True, exist_ok=True)
    dest_dir = target_parent / expected_prefix
    if dest_dir.exists():
        shutil.rmtree(dest_dir)

    with tarfile.open(archive_path, "r:gz") as tf:
        members = tf.getmembers()
        if not members:
            raise HelperError(f"Crate archive is empty: {archive_path}")
        for member in members:
            member_path = pathlib.PurePosixPath(member.name)
            if member_path.is_absolute() or ".." in member_path.parts:
                raise HelperError(f"Unsafe path in crate archive: {member.name}")
            if not member_path.parts or member_path.parts[0] != expected_prefix:
                raise HelperError(
                    f"Unexpected top-level entry {member.name!r} in {archive_path} (expected {expected_prefix}/)"
                )
            if member.issym() or member.islnk():
                raise HelperError(f"Refusing symlink/hardlink in crate archive: {member.name}")
        if sys.version_info >= (3, 12):
            tf.extractall(target_parent, filter="data")
        else:
            tf.extractall(target_parent)

    if not (dest_dir / "Cargo.toml").is_file():
        raise HelperError(f"Extracted crate is missing Cargo.toml at {dest_dir}")
    return dest_dir


def clone_sdk_checkout(sdk_dir: pathlib.Path, repo_url: str, commit: str, *, offline: bool) -> None:
    if offline:
        raise HelperError(
            f"SDK checkout does not exist at {sdk_dir} and --offline was specified.\n"
            f"Pass --sdk-dir PATH pointing to an existing matrix-rust-sdk checkout at {commit}."
        )
    sdk_dir.parent.mkdir(parents=True, exist_ok=True)
    print(f"-- Cloning {repo_url} at pinned commit {commit} into {sdk_dir}")
    # Prefer shallow fetch of the exact commit; fall back to full clone if server rejects commit fetch.
    sdk_dir.mkdir(parents=True, exist_ok=False)
    try:
        run_cmd(["git", "init", "-q"], cwd=sdk_dir)
        run_cmd(["git", "remote", "add", "origin", repo_url], cwd=sdk_dir)
        fetch = run_cmd(["git", "fetch", "--depth", "1", "origin", commit], cwd=sdk_dir, check=False)
        if fetch.returncode == 0:
            run_cmd(["git", "checkout", "--detach", "FETCH_HEAD"], cwd=sdk_dir)
        else:
            shutil.rmtree(sdk_dir)
            run_cmd(["git", "clone", repo_url, str(sdk_dir)])
            run_cmd(["git", "checkout", "--detach", commit], cwd=sdk_dir)
    except Exception:
        if sdk_dir.exists():
            shutil.rmtree(sdk_dir)
        raise


def read_stamp(sdk_dir: pathlib.Path) -> dict[str, Any] | None:
    stamp_path = sdk_dir / STAMP_FILENAME
    if not stamp_path.is_file():
        return None
    try:
        return json.loads(stamp_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise HelperError(f"Corrupted stamp file at {stamp_path}: {exc}") from exc


def write_stamp(sdk_dir: pathlib.Path, data: dict[str, Any]) -> None:
    stamp_path = sdk_dir / STAMP_FILENAME
    stamp_path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def git_status_entries(sdk_dir: pathlib.Path) -> list[tuple[str, str]]:
    proc = run_cmd(
        ["git", "status", "--porcelain", "--untracked-files=all"],
        cwd=sdk_dir,
        capture=True,
    )
    entries: list[tuple[str, str]] = []
    for line in proc.stdout.splitlines():
        if not line:
            continue
        status = line[:2]
        path = line[3:]
        if " -> " in path:
            path = path.split(" -> ", 1)[1]
        entries.append((status, path))
    return entries


def is_git_repo(sdk_dir: pathlib.Path) -> bool:
    return (sdk_dir / ".git").exists()


def verify_sdk_checkout_state(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    *,
    allow_updated_cargo_lock: bool,
) -> dict[str, Any] | None:
    """Verify pinned commit and refuse unexpected dirty targets without destructive resets."""
    if not is_git_repo(sdk_dir):
        raise HelperError(f"Target SDK directory is not a git repository: {sdk_dir}")

    head = run_cmd(["git", "rev-parse", "HEAD"], cwd=sdk_dir, capture=True).stdout.strip()
    expected_commit = manifest["sdk"]["commit"]
    if head != expected_commit:
        raise HelperError(
            f"Refusing SDK checkout at wrong commit: {sdk_dir}\n"
            f"  expected: {expected_commit}\n"
            f"  actual:   {head}\n"
            f"Checkout the pinned commit explicitly (this helper never performs destructive resets)."
        )

    existing_stamp = read_stamp(sdk_dir)
    entries = git_status_entries(sdk_dir)
    if not entries:
        return existing_stamp

    if existing_stamp is None:
        allowed_lock_shas = {
            manifest["sdk"]["upstream_cargo_lock_sha256"],
            manifest["sdk"]["seed_cargo_lock_sha256"],
            manifest["lockfile"]["sha256"],
        }
        unexpected: list[str] = []
        for status, relpath in entries:
            if relpath == "Cargo.lock" and status.strip() == "M":
                lock_sha = sha256_file(sdk_dir / "Cargo.lock")
                if allow_updated_cargo_lock or lock_sha in allowed_lock_shas:
                    continue
                unexpected.append(
                    f"{status} {relpath} (unexpected sha256 {lock_sha}; pass --allow-updated-cargo-lock to reuse)"
                )
            else:
                unexpected.append(f"{status} {relpath}")
        if unexpected:
            formatted = "\n  ".join(unexpected)
            raise HelperError(
                f"Refusing dirty SDK checkout at {sdk_dir} (no destructive resets performed):\n  {formatted}"
            )
        return None

    if existing_stamp.get("sdk_commit") != expected_commit:
        raise HelperError(
            f"Existing stamp in {sdk_dir} records commit {existing_stamp.get('sdk_commit')}, expected {expected_commit}"
        )

    allowed_exact_paths: set[str] = {
        "Cargo.toml",
        "Cargo.lock",
        STAMP_FILENAME,
    }
    allowed_vendor_prefixes: set[str] = set()
    for crate_spec in manifest["vendored_crates"]:
        rel = crate_spec["vendor_relpath"].rstrip("/")
        allowed_vendor_prefixes.add(rel + "/")
    for patch_record in existing_stamp.get("sdk_patches", {}).values():
        for touched in patch_record.get("touched_paths", []):
            allowed_exact_paths.add(touched)

    unexpected = []
    for status, relpath in entries:
        if relpath in allowed_exact_paths:
            continue
        if any(relpath.startswith(prefix) for prefix in allowed_vendor_prefixes):
            continue
        unexpected.append(f"{status} {relpath}")

    if unexpected:
        formatted = "\n  ".join(unexpected)
        raise HelperError(
            f"Refusing SDK checkout at {sdk_dir} with unexpected dirty files outside applied patches:\n  {formatted}"
        )

    return existing_stamp


def ensure_cargo_toml_patch(sdk_dir: pathlib.Path, crate_spec: dict[str, Any]) -> None:
    cargo_toml_path = sdk_dir / "Cargo.toml"
    text = cargo_toml_path.read_text(encoding="utf-8")

    vendor_rel = crate_spec["vendor_relpath"]
    crate_name = crate_spec["name"]

    # 1. Ensure vendor crate path is excluded from the matrix-rust-sdk workspace.
    exclude_match = re.search(r'(?m)^exclude\s*=\s*\[([^\]]*)\]\s*$', text)
    if not exclude_match:
        raise HelperError(f"Expected `exclude = [...]` in {cargo_toml_path}")
    exclude_body = exclude_match.group(1)
    quoted_vendor = f'"{vendor_rel}"'
    if quoted_vendor not in exclude_body:
        existing_items = [item.strip() for item in exclude_body.split(",") if item.strip()]
        existing_items.append(quoted_vendor)
        new_exclude = f"exclude = [{', '.join(existing_items)}]"
        text = text[: exclude_match.start()] + new_exclude + text[exclude_match.end() :]

    # 2. Ensure `[patch.crates-io]` maps `ruma-events` to the local vendored path.
    patch_entry = f'{crate_name} = {{ path = "{vendor_rel}" }}'
    patch_section = re.search(r'(?m)^\[patch\.crates-io\]\s*$', text)
    if not patch_section:
        raise HelperError(f"Expected `[patch.crates-io]` section in {cargo_toml_path}")

    after_header = text[patch_section.end() :]
    next_section = re.search(r'(?m)^\[', after_header)
    section_end = patch_section.end() + (next_section.start() if next_section else len(after_header))
    section_body = text[patch_section.end() : section_end]

    existing_crate_line = re.search(rf'(?m)^\s*{re.escape(crate_name)}\s*=.*$', section_body)
    if existing_crate_line:
        found = existing_crate_line.group(0).strip()
        if found != patch_entry:
            raise HelperError(
                f"Conflicting [patch.crates-io] entry in {cargo_toml_path}:\n"
                f"  expected: {patch_entry}\n"
                f"  found:    {found}"
            )
    else:
        insert_prefix = "" if section_body.endswith("\n") or section_body == "" else "\n"
        text = text[:section_end] + f"{insert_prefix}{patch_entry}\n" + text[section_end:]

    cargo_toml_path.write_text(text, encoding="utf-8")


def prepare_vendored_crate(
    sdk_dir: pathlib.Path,
    crate_spec: dict[str, Any],
    existing_stamp: dict[str, Any] | None,
    *,
    patch_dir: pathlib.Path,
    explicit_archive: pathlib.Path | None,
    cache_dir: pathlib.Path,
    offline: bool,
) -> dict[str, Any]:
    patch_path = patch_dir / crate_spec["patch"]
    if not patch_path.is_file():
        raise HelperError(f"Missing required crate patch: {patch_path}")

    actual_patch_sha = sha256_file(patch_path)
    pinned_patch_sha = crate_spec.get("patch_sha256")
    if pinned_patch_sha and actual_patch_sha != pinned_patch_sha:
        raise HelperError(
            f"Patch checksum mismatch for {patch_path}:\n"
            f"  manifest: {pinned_patch_sha}\n"
            f"  on disk:  {actual_patch_sha}"
        )

    vendor_dest = sdk_dir / crate_spec["vendor_relpath"]
    prev_record = (existing_stamp or {}).get("vendored_crates", {}).get(crate_spec["name"])
    if (
        prev_record
        and prev_record.get("version") == crate_spec["version"]
        and prev_record.get("crate_sha256") == crate_spec["crate_sha256"]
        and prev_record.get("patch_sha256") == actual_patch_sha
        and (vendor_dest / "Cargo.toml").is_file()
    ):
        print(f"-- Vendored {crate_spec['name']} {crate_spec['version']} already prepared and verified")
        ensure_cargo_toml_patch(sdk_dir, crate_spec)
        return prev_record

    archive_path = find_or_fetch_crate_archive(
        crate_spec,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
        offline=offline,
    )
    expected_dir_name = f"{crate_spec['name']}-{crate_spec['version']}"
    if vendor_dest.name != expected_dir_name:
        raise HelperError(
            f"vendor_relpath basename must match {expected_dir_name}, got {vendor_dest.name}"
        )

    print(f"-- Extracting verified {archive_path.name} into {vendor_dest}")
    safe_extract_crate(archive_path, expected_dir_name, vendor_dest.parent)

    print(f"-- Applying {patch_path.name} to {vendor_dest}")
    run_cmd(
        ["patch", "--batch", "--forward", "-p1", "-d", str(vendor_dest)],
        input_bytes=patch_path.read_bytes(),
        capture=True,
    )
    ensure_cargo_toml_patch(sdk_dir, crate_spec)

    return {
        "name": crate_spec["name"],
        "version": crate_spec["version"],
        "crate_sha256": crate_spec["crate_sha256"],
        "vendor_relpath": crate_spec["vendor_relpath"],
        "patch": crate_spec["patch"],
        "patch_sha256": actual_patch_sha,
    }


def apply_sdk_patches(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    existing_stamp: dict[str, Any] | None,
    *,
    patch_dir: pathlib.Path,
    only_ruma: bool,
    allow_missing_crypto_patch: bool,
    skip_integration_tests_patch: bool,
    require_pinned_checksums: bool,
) -> dict[str, Any]:
    applied: dict[str, Any] = dict((existing_stamp or {}).get("sdk_patches", {}))
    if only_ruma:
        print("-- Skipping SDK patches (--only ruma-events)")
        return applied

    for spec in manifest.get("sdk_patches", []):
        name = spec["name"]
        if name == "sdk-integration-tests" and skip_integration_tests_patch:
            print(f"-- Skipping optional patch {spec['path']} (--skip-integration-tests-patch)")
            continue

        patch_path = patch_dir / spec["path"]
        if not patch_path.is_file():
            if spec.get("required"):
                if allow_missing_crypto_patch and name == "matrix-sdk-crypto":
                    print(
                        f"warning: required patch {patch_path.name} is absent; continuing due to --allow-missing-crypto-patch",
                        file=sys.stderr,
                    )
                    continue
                raise HelperError(
                    f"Missing required SDK patch: {patch_path}\n"
                    f"Cannot prepare full Beeper FLOE SDK without {spec['path']}.\n"
                    f"For Ruma-only staged testing, pass `--only ruma-events` or `--allow-missing-crypto-patch`."
                )
            print(f"-- Optional patch {spec['path']} not present; skipping")
            continue

        actual_sha = sha256_file(patch_path)
        pinned_sha = spec.get("sha256")
        if pinned_sha is not None and actual_sha != pinned_sha:
            raise HelperError(
                f"Patch checksum mismatch for {patch_path}:\n"
                f"  manifest: {pinned_sha}\n"
                f"  on disk:  {actual_sha}"
            )
        if pinned_sha is None and require_pinned_checksums:
            raise HelperError(
                f"Patch {patch_path.name} does not have a pinned sha256 in {MANIFEST_PATH}.\n"
                f"Run `python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py pin-checksums` after reviewing it."
            )

        touched_paths = sorted(parse_patch_touched_paths(patch_path))

        # Check if already applied (idempotent reuse of an already-prepared checkout).
        reverse_check = run_cmd(
            ["git", "apply", "--reverse", "--check", str(patch_path)],
            cwd=sdk_dir,
            capture=True,
            check=False,
        )
        if reverse_check.returncode == 0:
            print(f"-- SDK patch {spec['path']} already applied")
            applied[name] = {
                "path": spec["path"],
                "sha256": actual_sha,
                "required": bool(spec.get("required")),
                "touched_paths": touched_paths,
            }
            continue

        prev = applied.get(name)
        if prev and prev.get("sha256") != actual_sha:
            raise HelperError(
                f"Updated patch {spec['path']} is not applied to {sdk_dir}.\n"
                f"Refusing destructive reset; prepare a clean checkout or explicitly apply the reviewed changes."
            )

        forward_check = run_cmd(
            ["git", "apply", "--check", str(patch_path)],
            cwd=sdk_dir,
            capture=True,
            check=False,
        )
        if forward_check.returncode != 0:
            raise HelperError(
                f"SDK patch {patch_path} does not apply cleanly to {sdk_dir}:\n{forward_check.stderr.strip()}"
            )

        print(f"-- Applying SDK patch {spec['path']}")
        run_cmd(["git", "apply", str(patch_path)], cwd=sdk_dir, capture=True)
        applied[name] = {
            "path": spec["path"],
            "sha256": actual_sha,
            "required": bool(spec.get("required")),
            "touched_paths": touched_paths,
        }

    return applied


def sync_cargo_lock(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    *,
    patch_dir: pathlib.Path,
    lock_mode: str,
    offline: bool,
    verify_lock: bool,
    allow_lock_refresh: bool,
) -> dict[str, Any]:
    tracked_lock = patch_dir / manifest["lockfile"]["path"]
    if not tracked_lock.is_file():
        raise HelperError(f"Tracked lockfile missing: {tracked_lock}")
    tracked_sha = sha256_file(tracked_lock)
    pinned_lock_sha = manifest["lockfile"].get("sha256")
    if pinned_lock_sha and tracked_sha != pinned_lock_sha:
        raise HelperError(
            f"Tracked Cargo.lock checksum mismatch:\n"
            f"  manifest: {pinned_lock_sha}\n"
            f"  on disk:  {tracked_sha}\n"
            f"Run `prepare_sdk.py pin-checksums` if you intentionally updated {tracked_lock.name}."
        )

    target_lock = sdk_dir / "Cargo.lock"
    current_sha = sha256_file(target_lock) if target_lock.is_file() else None

    if lock_mode == "apply":
        replaceable = {
            None,
            manifest["sdk"]["upstream_cargo_lock_sha256"],
            manifest["sdk"]["seed_cargo_lock_sha256"],
            tracked_sha,
        }
        if current_sha != tracked_sha:
            if current_sha in replaceable or allow_lock_refresh:
                print(f"-- Installing tracked Cargo.lock into {target_lock}")
                shutil.copy2(tracked_lock, target_lock)
                current_sha = tracked_sha
            else:
                raise HelperError(
                    f"Refusing to overwrite unrecognized Cargo.lock in {sdk_dir} (sha256 {current_sha}).\n"
                    f"Pass --lock-mode preserve or --allow-lock-refresh if reusing a custom lockfile."
                )
    elif lock_mode == "check":
        if current_sha != tracked_sha:
            raise HelperError(
                f"Cargo.lock in {sdk_dir} ({current_sha}) does not match tracked {tracked_lock} ({tracked_sha})."
            )
    elif lock_mode == "preserve":
        print(f"-- Preserving existing Cargo.lock in {sdk_dir}")
    else:
        raise HelperError(f"Unknown lock_mode: {lock_mode}")

    locked_verified = False
    if verify_lock:
        cmd = ["cargo", "metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--locked", "--format-version", "1"]
        if offline:
            cmd.append("--offline")
        check = run_cmd(cmd, cwd=sdk_dir, capture=True, check=False)
        if check.returncode == 0:
            locked_verified = True
            print("-- Verified Cargo.lock with `cargo metadata --locked`")
        elif allow_lock_refresh:
            print("-- Refreshing Cargo.lock inside SDK checkout (--allow-lock-refresh)")
            refresh_cmd = ["cargo", "metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--format-version", "1"]
            if offline:
                refresh_cmd.append("--offline")
            run_cmd(refresh_cmd, cwd=sdk_dir, capture=True)
            current_sha = sha256_file(target_lock)
            print(
                f"-- Updated {target_lock} (sha256 {current_sha}).\n"
                f"   To capture this exact lockfile in the repo, run:\n"
                f"   python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py refresh-lock --sdk-dir {sdk_dir}"
            )
        else:
            raise HelperError(
                f"Cargo.lock verification (`cargo metadata --locked`) failed in {sdk_dir}:\n"
                f"{check.stderr.strip()}\n\n"
                f"If a newly added SDK patch (e.g. matrix-sdk-crypto.patch adding `ring`) updated dependencies,\n"
                f"re-run with `--allow-lock-refresh`, then capture the final lock via `refresh-lock`."
            )

    return {
        "tracked_sha256": tracked_sha,
        "applied_sha256": current_sha,
        "locked_verified": locked_verified,
    }


def check_rust_toolchain(required_rust_version: str, targets: list[str]) -> None:
    rustc_out = run_cmd(["rustup", "run", "stable", "rustc", "--version"], capture=True).stdout.strip()
    actual_ver = parse_version_tuple(rustc_out)
    required_ver = parse_version_tuple(required_rust_version)
    if actual_ver and required_ver and actual_ver[:2] < required_ver[:2]:
        raise HelperError(
            f"Rust {required_rust_version}+ is required by matrix-rust-sdk, found `{rustc_out}`."
        )

    installed_out = run_cmd(["rustup", "target", "list", "--toolchain", "stable", "--installed"], capture=True).stdout
    installed = {line.strip() for line in installed_out.splitlines() if line.strip()}
    missing = [target for target in targets if target not in installed]
    if missing:
        raise HelperError(
            "Rust stable toolchain is missing required target(s):\n"
            f"  rustup target add {' '.join(missing)}"
        )


def resolve_targets(args: argparse.Namespace) -> list[str]:
    selected: list[str] = []
    if getattr(args, "all_ios", False):
        selected.extend([TARGET_ALIASES["simulator"], TARGET_ALIASES["device"]])
    if getattr(args, "simulator", False):
        selected.append(TARGET_ALIASES["simulator"])
    if getattr(args, "device", False):
        selected.append(TARGET_ALIASES["device"])
    if getattr(args, "macos", False):
        selected.append(TARGET_ALIASES["macos"])
    for triple in getattr(args, "target", []) or []:
        if triple not in VALID_TARGETS:
            raise HelperError(f"Unsupported target triple {triple!r}. Valid: {', '.join(sorted(VALID_TARGETS))}")
        selected.append(triple)

    # Preserve order while deduplicating.
    deduped = list(dict.fromkeys(selected))
    if not deduped:
        print(
            f"-- No target flags supplied; defaulting to --simulator ({TARGET_ALIASES['simulator']}). "
            f"Pass --device or --all-ios to build device slices."
        )
        deduped = [TARGET_ALIASES["simulator"]]
    return deduped


def inspect_xcframework_slices(xcframework_path: pathlib.Path) -> list[dict[str, str]]:
    info_plist = xcframework_path / "Info.plist"
    if not info_plist.is_file():
        raise HelperError(f"Missing XCFramework Info.plist at {info_plist}")
    with info_plist.open("rb") as handle:
        plist = plistlib.load(handle)
    slices: list[dict[str, str]] = []
    for lib in plist.get("AvailableLibraries", []):
        slices.append(
            {
                "identifier": str(lib.get("LibraryIdentifier", "")),
                "platform": str(lib.get("SupportedPlatform", "")),
                "variant": str(lib.get("SupportedPlatformVariant", "")),
            }
        )
    return slices


def link_sdk_package(repo_root: pathlib.Path, sdk_dir: pathlib.Path) -> pathlib.Path:
    resolved_sdk = sdk_dir.resolve()
    package_swift = resolved_sdk / "Package.swift"
    xcframework = resolved_sdk / "bindings/apple/generated/MatrixSDKFFI.xcframework"
    swift_dir = resolved_sdk / "bindings/apple/generated/swift"

    missing = [
        str(path)
        for path in (package_swift, xcframework / "Info.plist", swift_dir)
        if not path.exists()
    ]
    if missing:
        raise HelperError(
            "Refusing to link incomplete SDK build; missing expected generated artifact(s):\n  "
            + "\n  ".join(missing)
        )

    symlink_path = repo_root / SYMLINK_NAME
    if symlink_path.exists() and not symlink_path.is_symlink():
        raise HelperError(
            f"Refusing to overwrite non-symlink path at {symlink_path}.\n"
            f"Remove or move it manually before linking the local MatrixRustSDK package."
        )

    # Prefer a relative symlink when sdk_dir lives inside repo_root (keeps worktree relocatable).
    try:
        rel_target = resolved_sdk.relative_to(repo_root.resolve())
        link_target = str(rel_target)
    except ValueError:
        link_target = str(resolved_sdk)

    if symlink_path.is_symlink():
        if os.readlink(symlink_path) == link_target:
            print(f"-- Symlink {SYMLINK_NAME} -> {link_target} already up to date")
            return symlink_path
        symlink_path.unlink()

    symlink_path.symlink_to(link_target)
    print(f"-- Linked {SYMLINK_NAME} -> {link_target}")
    return symlink_path


def verify_project_yml_local_package(repo_root: pathlib.Path) -> None:
    project_yml = repo_root / "project.yml"
    if not project_yml.is_file():
        raise HelperError(f"Missing project.yml at {project_yml}")
    text = project_yml.read_text(encoding="utf-8")
    match = re.search(r'(?ms)^  MatrixRustSDK:\n(.*?)(?=^  \S|\Z)', text)
    if not match:
        raise HelperError("Could not locate `MatrixRustSDK:` package stanza in project.yml")
    stanza = match.group(1)
    if not re.search(rf'(?m)^    path:\s*{re.escape(SYMLINK_NAME)}\s*$', stanza):
        raise HelperError(
            f"project.yml MatrixRustSDK package does not point to local `{SYMLINK_NAME}`.\n"
            f"Refusing silent stock SDK fallback."
        )
    if re.search(r'(?m)^    url:\s*', stanza):
        raise HelperError(
            "project.yml MatrixRustSDK stanza still specifies a remote `url:`; expected local path only."
        )


def cmd_prepare(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    patch_dir = args.manifest.resolve().parent
    cache_dir = pathlib.Path(args.cache_dir).expanduser().resolve()

    if not sdk_dir.exists():
        clone_sdk_checkout(sdk_dir, manifest["sdk"]["repo_url"], manifest["sdk"]["commit"], offline=args.offline)

    existing_stamp = verify_sdk_checkout_state(
        sdk_dir,
        manifest,
        allow_updated_cargo_lock=args.allow_updated_cargo_lock,
    )

    vendored_records: dict[str, Any] = {}
    for crate_spec in manifest["vendored_crates"]:
        record = prepare_vendored_crate(
            sdk_dir,
            crate_spec,
            existing_stamp,
            patch_dir=patch_dir,
            explicit_archive=pathlib.Path(args.crate_archive).expanduser().resolve()
            if args.crate_archive
            else None,
            cache_dir=cache_dir,
            offline=args.offline,
        )
        vendored_records[crate_spec["name"]] = record

    sdk_patch_records = apply_sdk_patches(
        sdk_dir,
        manifest,
        existing_stamp,
        patch_dir=patch_dir,
        only_ruma=(args.only == "ruma-events"),
        allow_missing_crypto_patch=args.allow_missing_crypto_patch,
        skip_integration_tests_patch=args.skip_integration_tests_patch,
        require_pinned_checksums=args.require_pinned_checksums,
    )

    lock_record = sync_cargo_lock(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        lock_mode=args.lock_mode,
        offline=args.offline,
        verify_lock=not args.no_verify_lock,
        allow_lock_refresh=args.allow_lock_refresh,
    )

    stamp: dict[str, Any] = {
        "schema_version": manifest["schema_version"],
        "components_version": manifest["components_version"],
        "sdk_commit": manifest["sdk"]["commit"],
        "vendored_crates": vendored_records,
        "sdk_patches": sdk_patch_records,
        "lockfile": lock_record,
    }
    if existing_stamp and "last_build" in existing_stamp:
        stamp["last_build"] = existing_stamp["last_build"]
    write_stamp(sdk_dir, stamp)
    print(f"-- Prepared Beeper FLOE SDK checkout at {sdk_dir}")
    return 0


def build_inputs_fingerprint(sdk_dir: pathlib.Path, manifest: dict[str, Any]) -> str:
    digest = hashlib.sha256(json.dumps(manifest, sort_keys=True).encode())
    if (sdk_dir / ".git").exists():
        diff = run_cmd(["git", "diff", "--binary", "--no-ext-diff", "--no-color", "HEAD", "--"],
                       cwd=sdk_dir, capture=True).stdout
        digest.update(diff.encode())

    paths = {sdk_dir / "Cargo.toml", sdk_dir / "Cargo.lock"}
    stamp = read_stamp(sdk_dir) or {}
    for record in stamp.get("sdk_patches", {}).values():
        paths.update(sdk_dir / path for path in record.get("touched_paths", []))
    for crate in manifest["vendored_crates"]:
        paths.update(path for path in (sdk_dir / crate["vendor_relpath"]).rglob("*") if path.is_file())
    for path in sorted(paths):
        digest.update(str(path.relative_to(sdk_dir)).encode())
        digest.update(sha256_file(path).encode() if path.is_file() else b"missing")
    return digest.hexdigest()


def build_artifacts_fingerprint(sdk_dir: pathlib.Path) -> str:
    generated = sdk_dir / "bindings/apple/generated"
    paths = [sdk_dir / "Package.swift"]
    paths.extend(path for path in generated.rglob("*") if path.is_file())
    digest = hashlib.sha256()
    for path in sorted(paths):
        digest.update(str(path.relative_to(sdk_dir)).encode())
        digest.update(sha256_file(path).encode() if path.is_file() else b"missing")
    return digest.hexdigest()


def verify_built_inputs(sdk_dir: pathlib.Path, manifest: dict[str, Any], stamp: dict[str, Any]) -> None:
    built = stamp.get("last_build", {})
    if not built.get("inputs_sha256") or not built.get("artifacts_sha256"):
        raise HelperError("The SDK patches are prepared but a verified build is missing. Rebuild the patched SDK.")
    if built["inputs_sha256"] != build_inputs_fingerprint(sdk_dir, manifest):
        raise HelperError("The SDK sources or patch inputs changed after the last build. Rebuild the patched SDK.")
    if built["artifacts_sha256"] != build_artifacts_fingerprint(sdk_dir):
        raise HelperError("The SDK build artifacts changed after the last build. Rebuild the patched SDK.")


def cmd_build(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    targets = resolve_targets(args)

    if args.prebuilt:
        raise HelperError("Patched SDK builds must compile their sources; omit --prebuilt.")

    if args.profile not in VALID_PROFILES:
        raise HelperError(f"Unsupported profile {args.profile!r}. Valid: {', '.join(sorted(VALID_PROFILES))}")

    check_rust_toolchain(manifest["sdk"]["rust_version"], targets)

    if not args.skip_prepare:
        cmd_prepare(args)
    else:
        verify_sdk_checkout_state(sdk_dir, manifest, allow_updated_cargo_lock=True)

    cmd = ["rustup", "run", "stable", "cargo", "xtask", "swift", "build-framework", "--profile", args.profile]
    for triple in targets:
        cmd.extend(["--target", triple])
    if args.ios_deployment_target:
        cmd.extend(["--ios-deployment-target", args.ios_deployment_target])
    if args.prebuilt:
        cmd.append("--prebuilt")

    env = dict(os.environ)
    # Match Tools/Sources/Commands/BuildSDK.swift: unset SDKROOT so cross-target Swift/Rust builds succeed.
    env.pop("SDKROOT", None)
    if args.offline:
        env["CARGO_NET_OFFLINE"] = "true"
    inputs_before_build = build_inputs_fingerprint(sdk_dir, manifest)

    print(f"-- Building MatrixSDKFFI.xcframework ({args.profile}) for: {', '.join(targets)}")
    run_cmd(cmd, cwd=sdk_dir, env=env)

    if inputs_before_build != build_inputs_fingerprint(sdk_dir, manifest):
        raise HelperError("The SDK inputs changed during the build. Refresh the lock if needed and rebuild.")

    xcframework = sdk_dir / "bindings/apple/generated/MatrixSDKFFI.xcframework"
    slices = inspect_xcframework_slices(xcframework)

    stamp = read_stamp(sdk_dir) or {}
    stamp["last_build"] = {
        "profile": args.profile,
        "targets": targets,
        "slices": slices,
        "inputs_sha256": inputs_before_build,
        "artifacts_sha256": build_artifacts_fingerprint(sdk_dir),
    }
    write_stamp(sdk_dir, stamp)

    if not args.no_link:
        link_sdk_package(args.repo_root.resolve(), sdk_dir)

    print("-- Build complete")
    return 0


def cmd_link(args: argparse.Namespace) -> int:
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    link_sdk_package(args.repo_root.resolve(), sdk_dir)
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    repo_root = args.repo_root.resolve()
    patch_dir = args.manifest.resolve().parent

    verify_project_yml_local_package(repo_root)

    symlink_path = repo_root / SYMLINK_NAME
    if not symlink_path.exists():
        raise HelperError(
            f"Missing local MatrixRustSDK package at {symlink_path}.\n"
            f"Build and link the patched Beeper FLOE SDK first:\n"
            f"  python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --simulator\n"
            f"  python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --all-ios"
        )

    sdk_dir = symlink_path.resolve()
    package_swift = sdk_dir / "Package.swift"
    xcframework = sdk_dir / "bindings/apple/generated/MatrixSDKFFI.xcframework"
    swift_dir = sdk_dir / "bindings/apple/generated/swift"

    if not package_swift.is_file():
        raise HelperError(f"Missing Package.swift in linked SDK: {package_swift}")
    slices = inspect_xcframework_slices(xcframework)
    if not slices:
        raise HelperError(f"MatrixSDKFFI.xcframework contains no library slices: {xcframework}")
    swift_files = list(swift_dir.glob("*.swift")) if swift_dir.is_dir() else []
    if not swift_files:
        raise HelperError(f"Missing generated UniFFI Swift bindings in {swift_dir}")

    for required_slice in args.require_slice or []:
        if required_slice == "simulator":
            ok = any(s["platform"] == "ios" and s["variant"] == "simulator" for s in slices)
        elif required_slice == "device":
            ok = any(s["platform"] == "ios" and s["variant"] == "" for s in slices)
        else:
            ok = any(s["identifier"] == required_slice for s in slices)
        if not ok:
            found = ", ".join(s["identifier"] for s in slices)
            raise HelperError(
                f"MatrixSDKFFI.xcframework is missing required slice `{required_slice}` (found: {found})."
            )

    stamp = read_stamp(sdk_dir)
    if stamp is None:
        raise HelperError(
            f"Linked SDK at {sdk_dir} is missing {STAMP_FILENAME}.\n"
            f"Refusing unpatched or externally modified SDK checkout; prepare via prepare_sdk.py."
        )

    expected_commit = manifest["sdk"]["commit"]
    if stamp.get("sdk_commit") != expected_commit:
        raise HelperError(
            f"Linked SDK stamp commit mismatch: expected {expected_commit}, got {stamp.get('sdk_commit')}"
        )
    if (sdk_dir / ".git").exists():
        actual_head = run_cmd(["git", "rev-parse", "HEAD"], cwd=sdk_dir, capture=True).stdout.strip()
        if actual_head != expected_commit:
            raise HelperError(
                f"Linked SDK git HEAD mismatch: expected {expected_commit}, got {actual_head}"
            )

    # Verify vendored patched crates.
    cargo_toml = (sdk_dir / "Cargo.toml").read_text(encoding="utf-8")
    for crate_spec in manifest["vendored_crates"]:
        name = crate_spec["name"]
        patch_path = patch_dir / crate_spec["patch"]
        if not patch_path.is_file():
            raise HelperError(f"Missing tracked crate patch: {patch_path}")
        on_disk_sha = sha256_file(patch_path)
        if crate_spec.get("patch_sha256") and on_disk_sha != crate_spec["patch_sha256"]:
            raise HelperError(f"Manifest checksum mismatch for {patch_path.name}")

        rec = stamp.get("vendored_crates", {}).get(name)
        if not rec:
            raise HelperError(f"Linked SDK stamp does not record patched crate `{name}`.")
        if rec.get("version") != crate_spec["version"] or rec.get("crate_sha256") != crate_spec["crate_sha256"]:
            raise HelperError(f"Linked SDK vendored crate `{name}` version/checksum mismatch.")
        if rec.get("patch_sha256") != on_disk_sha:
            raise HelperError(
                f"Linked SDK is stale: `{crate_spec['patch']}` changed since SDK was built.\n"
                f"Rebuild with `python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --simulator`."
            )
        if not (sdk_dir / crate_spec["vendor_relpath"] / "Cargo.toml").is_file():
            raise HelperError(f"Missing vendored crate directory: {sdk_dir / crate_spec['vendor_relpath']}")
        expected_entry = f'{name} = {{ path = "{crate_spec["vendor_relpath"]}" }}'
        if expected_entry not in cargo_toml:
            raise HelperError(f"SDK Cargo.toml is missing `[patch.crates-io]` entry: {expected_entry}")

    # Verify required & applied SDK patches.
    recorded_patches = stamp.get("sdk_patches", {})
    for spec in manifest.get("sdk_patches", []):
        name = spec["name"]
        patch_path = patch_dir / spec["path"]
        if spec.get("required"):
            if not patch_path.is_file():
                if args.allow_missing_crypto_patch and name == "matrix-sdk-crypto":
                    continue
                raise HelperError(
                    f"Missing required SDK patch `{spec['path']}` in {patch_dir}.\n"
                    f"Full Beeper FLOE support requires both ruma-events.patch and matrix-sdk-crypto.patch."
                )
            on_disk_sha = sha256_file(patch_path)
            if spec.get("sha256") and on_disk_sha != spec["sha256"]:
                raise HelperError(f"Manifest checksum mismatch for {spec['path']}")
            rec = recorded_patches.get(name)
            if not rec:
                if args.allow_missing_crypto_patch and name == "matrix-sdk-crypto":
                    continue
                raise HelperError(
                    f"Linked SDK at {sdk_dir} does not have required patch `{spec['path']}` applied.\n"
                    f"Re-prepare and rebuild the SDK."
                )
            if rec.get("sha256") != on_disk_sha:
                raise HelperError(
                    f"Linked SDK is stale: `{spec['path']}` changed since SDK was built.\n"
                    f"Re-prepare and rebuild the SDK."
                )
        elif name in recorded_patches and patch_path.is_file():
            on_disk_sha = sha256_file(patch_path)
            if recorded_patches[name].get("sha256") != on_disk_sha:
                raise HelperError(
                    f"Optional patch `{spec['path']}` changed since SDK was prepared; re-prepare the SDK."
                )

    verify_built_inputs(sdk_dir, manifest, stamp)

    slice_names = ", ".join(s["identifier"] for s in slices)
    print(f"-- Verified Beeper FLOE MatrixRustSDK at {sdk_dir} (slices: {slice_names})")
    return 0


def cmd_test_ruma(args: argparse.Namespace) -> int:
    """Run independent scoped parser tests for the patched ruma-events crate."""
    manifest = load_manifest(args.manifest)
    patch_dir = args.manifest.resolve().parent
    cache_dir = pathlib.Path(args.cache_dir).expanduser().resolve()
    crate_spec = next(c for c in manifest["vendored_crates"] if c["name"] == "ruma-events")

    archive_path = find_or_fetch_crate_archive(
        crate_spec,
        explicit_archive=pathlib.Path(args.crate_archive).expanduser().resolve()
        if args.crate_archive
        else None,
        cache_dir=cache_dir,
        offline=args.offline,
    )
    patch_path = patch_dir / crate_spec["patch"]
    if not patch_path.is_file():
        raise HelperError(f"Missing patch: {patch_path}")
    actual_patch_sha = sha256_file(patch_path)
    if crate_spec.get("patch_sha256") and actual_patch_sha != crate_spec["patch_sha256"]:
        raise HelperError(f"Checksum mismatch for {patch_path.name}")

    # Create ephemeral dir under .sdk-build/ so it works cleanly inside workspace-scoped sandboxes.
    DEFAULT_BUILD_DIR.mkdir(parents=True, exist_ok=True)
    tmp_root = pathlib.Path(tempfile.mkdtemp(prefix="ruma-test-", dir=DEFAULT_BUILD_DIR))
    try:
        crate_dir = safe_extract_crate(archive_path, f"ruma-events-{crate_spec['version']}", tmp_root)
        run_cmd(
            ["patch", "--batch", "--forward", "-p1", "-d", str(crate_dir)],
            input_bytes=patch_path.read_bytes(),
            capture=True,
        )

        # In offline mode without trybuild/criterion cached, strip only those unused bench/ui-test deps
        # in the ephemeral copy and seed Cargo.lock from our tracked lockfile so all FLOE + existing tests run.
        if args.offline:
            has_trybuild = any((cargo_home() / "registry" / "cache").glob("*/trybuild-*.crate"))
            has_criterion = any((cargo_home() / "registry" / "cache").glob("*/criterion-0.8.*.crate"))
            if not (has_trybuild and has_criterion):
                tracked_lock = patch_dir / manifest["lockfile"]["path"]
                shutil.copy2(tracked_lock, crate_dir / "Cargo.lock")
                cargo_toml = (crate_dir / "Cargo.toml").read_text(encoding="utf-8")
                cargo_toml = re.sub(r'(?m)^__criterion = .*\n', "", cargo_toml)
                cargo_toml = re.sub(r'(?ms)\[\[bench\]\]\nname = "event_deserialize".*?(?=\n\[|\Z)', "", cargo_toml)
                cargo_toml = re.sub(r'(?ms)\[dependencies\.criterion\]\n.*?(?=\n\[|\Z)', "", cargo_toml)
                cargo_toml = re.sub(r'(?ms)\[dev-dependencies\.trybuild\]\n.*?(?=\n\[|\Z)', "", cargo_toml)
                (crate_dir / "Cargo.toml").write_text(cargo_toml, encoding="utf-8")
                main_rs = (crate_dir / "tests/it/main.rs").read_text(encoding="utf-8")
                for mod_name in ("event", "event_content", "event_enums"):
                    main_rs = re.sub(rf"(?m)^mod {mod_name};\n", "", main_rs)
                (crate_dir / "tests/it/main.rs").write_text(main_rs, encoding="utf-8")

        base_cmd = ["cargo", "test", "--manifest-path", str(crate_dir / "Cargo.toml")]
        if args.offline:
            base_cmd.append("--offline")

        feature_sets = [
            ("default", []),
            ("sdk-features", ["--features", "unstable-msc3245-v1-compat,unstable-msc4274,compat-encrypted-stickers"]),
        ]
        for label, extra in feature_sets:
            print(f"-- Running ruma-events tests ({label})")
            cmd = [*base_cmd, *extra]
            if args.filter:
                cmd.extend(["--", args.filter])
            run_cmd(cmd, cwd=crate_dir)
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)
    return 0


def cmd_refresh_lock(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    patch_dir = args.manifest.resolve().parent

    verify_sdk_checkout_state(sdk_dir, manifest, allow_updated_cargo_lock=True)

    cmd = ["cargo", "metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--format-version", "1"]
    if args.offline:
        cmd.append("--offline")
    print(f"-- Resolving Cargo.lock inside {sdk_dir}")
    run_cmd(cmd, cwd=sdk_dir, capture=True)

    src_lock = sdk_dir / "Cargo.lock"
    dst_lock = patch_dir / manifest["lockfile"]["path"]
    shutil.copy2(src_lock, dst_lock)
    new_sha = sha256_file(dst_lock)
    manifest["lockfile"]["sha256"] = new_sha
    args.manifest.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"-- Captured {dst_lock} (sha256 {new_sha}) and updated {args.manifest.name}")
    return 0


def cmd_pin_checksums(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    patch_dir = args.manifest.resolve().parent

    lock_path = patch_dir / manifest["lockfile"]["path"]
    if lock_path.is_file():
        manifest["lockfile"]["sha256"] = sha256_file(lock_path)

    for crate_spec in manifest["vendored_crates"]:
        patch_path = patch_dir / crate_spec["patch"]
        if not patch_path.is_file():
            raise HelperError(f"Missing crate patch: {patch_path}")
        crate_spec["patch_sha256"] = sha256_file(patch_path)

    for spec in manifest.get("sdk_patches", []):
        patch_path = patch_dir / spec["path"]
        if patch_path.is_file():
            spec["sha256"] = sha256_file(patch_path)
            print(f"-- Pinned {spec['path']}: {spec['sha256']}")
        else:
            spec["sha256"] = None
            print(f"-- Left {spec['path']} unpinned (file not present)")

    args.manifest.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"-- Updated {args.manifest}")
    return 0


def add_common_prepare_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--sdk-dir", default=str(DEFAULT_SDK_DIR), help="Target matrix-rust-sdk checkout path.")
    parser.add_argument("--cache-dir", default=str(DEFAULT_CRATE_CACHE_DIR), help="Local crate archive cache path.")
    parser.add_argument("--crate-archive", default=None, help="Explicit path to ruma-events-0.36.0.crate.")
    parser.add_argument("--offline", action="store_true", help="Do not perform network fetches or downloads.")
    parser.add_argument(
        "--only",
        choices=["all", "ruma-events"],
        default="all",
        help="Apply all known patches (default) or only the vendored ruma-events patch for staged testing.",
    )
    parser.add_argument(
        "--allow-missing-crypto-patch",
        action="store_true",
        help="Allow proceeding when matrix-sdk-crypto.patch is not present yet (staged verification only).",
    )
    parser.add_argument(
        "--skip-integration-tests-patch",
        action="store_true",
        help="Skip optional sdk-integration-tests.patch even when present.",
    )
    parser.add_argument(
        "--require-pinned-checksums",
        action="store_true",
        help="Fail if any applied SDK patch does not have a pinned sha256 in manifest.json.",
    )
    parser.add_argument(
        "--lock-mode",
        choices=["apply", "preserve", "check"],
        default="apply",
        help="How to handle Cargo.lock in the target SDK checkout.",
    )
    parser.add_argument(
        "--allow-updated-cargo-lock",
        action="store_true",
        help="Allow reusing an existing SDK checkout whose only dirty file is an updated Cargo.lock.",
    )
    parser.add_argument(
        "--allow-lock-refresh",
        action="store_true",
        help="Allow Cargo to refresh Cargo.lock inside the SDK checkout if a patch changed dependencies.",
    )
    parser.add_argument(
        "--no-verify-lock",
        action="store_true",
        help="Skip running `cargo metadata --locked` at the end of prepare.",
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Prepare, build, link, and verify the local Beeper FLOE patched MatrixRustSDK."
    )
    parser.add_argument("--manifest", type=pathlib.Path, default=MANIFEST_PATH, help="Path to manifest.json.")
    parser.add_argument("--repo-root", type=pathlib.Path, default=REPO_ROOT, help="Path to Element X iOS repo root.")

    sub = parser.add_subparsers(dest="command", required=True)

    p_prepare = sub.add_parser("prepare", help="Clone/verify SDK checkout, vendor+patch ruma-events, and apply SDK patches.")
    add_common_prepare_args(p_prepare)
    p_prepare.set_defaults(func=cmd_prepare)

    p_build = sub.add_parser("build", help="Prepare SDK, build MatrixSDKFFI.xcframework, and link local SwiftPM package.")
    add_common_prepare_args(p_build)
    p_build.add_argument("--skip-prepare", action="store_true", help="Skip prepare step and build existing checkout directly.")
    p_build.add_argument("--simulator", action="store_true", help="Build for iOS Simulator (aarch64-apple-ios-sim).")
    p_build.add_argument("--device", action="store_true", help="Build for iOS Device (aarch64-apple-ios).")
    p_build.add_argument("--all-ios", action="store_true", help="Build both iOS Simulator and iOS Device slices.")
    p_build.add_argument("--macos", action="store_true", help="Include macOS Apple Silicon (aarch64-apple-darwin).")
    p_build.add_argument("--target", action="append", default=[], help="Explicit Rust target triple (repeatable).")
    p_build.add_argument(
        "--profile",
        default="reldbg",
        choices=sorted(VALID_PROFILES),
        help="Cargo build profile passed to `cargo xtask swift build-framework` (default: reldbg).",
    )
    p_build.add_argument("--ios-deployment-target", default=None, help="Optional IPHONEOS_DEPLOYMENT_TARGET override.")
    p_build.add_argument("--prebuilt", action="store_true", help="Pass --prebuilt to xtask to package existing staticlibs.")
    p_build.add_argument("--no-link", action="store_true", help="Do not update the repo-root matrix-rust-components-swift symlink.")
    p_build.set_defaults(func=cmd_build)

    p_link = sub.add_parser("link", help="Link matrix-rust-components-swift symlink to an already-built SDK checkout.")
    p_link.add_argument("--sdk-dir", default=str(DEFAULT_SDK_DIR), help="Path to built matrix-rust-sdk checkout.")
    p_link.set_defaults(func=cmd_link)

    p_verify = sub.add_parser("verify", help="Verify local patched MatrixRustSDK artifacts and patch stamps.")
    p_verify.add_argument(
        "--require-slice",
        action="append",
        default=[],
        help="Require XCFramework slice (`simulator`, `device`, or exact LibraryIdentifier).",
    )
    p_verify.add_argument(
        "--allow-missing-crypto-patch",
        action="store_true",
        help="Allow verifying staged Ruma-only builds before matrix-sdk-crypto.patch is integrated.",
    )
    p_verify.set_defaults(func=cmd_verify)

    p_test_ruma = sub.add_parser("test-ruma", help="Run scoped ruma-events parser tests in an isolated temp copy.")
    p_test_ruma.add_argument("--cache-dir", default=str(DEFAULT_CRATE_CACHE_DIR), help="Local crate archive cache path.")
    p_test_ruma.add_argument("--crate-archive", default=None, help="Explicit path to ruma-events-0.36.0.crate.")
    p_test_ruma.add_argument("--offline", action="store_true", help="Run tests using only locally cached crates.")
    p_test_ruma.add_argument("--filter", default=None, help="Optional cargo test name filter.")
    p_test_ruma.set_defaults(func=cmd_test_ruma)

    p_refresh = sub.add_parser("refresh-lock", help="Capture updated Cargo.lock from an SDK checkout into BeeperFLOE/Cargo.lock.")
    p_refresh.add_argument("--sdk-dir", default=str(DEFAULT_SDK_DIR), help="Prepared SDK checkout path.")
    p_refresh.add_argument("--offline", action="store_true", help="Resolve lockfile offline.")
    p_refresh.set_defaults(func=cmd_refresh_lock)

    p_pin = sub.add_parser("pin-checksums", help="Record exact SHA-256 checksums of present patch files and Cargo.lock in manifest.json.")
    p_pin.set_defaults(func=cmd_pin_checksums)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except HelperError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
