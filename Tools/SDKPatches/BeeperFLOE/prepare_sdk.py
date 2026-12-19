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
RUST_TOOLCHAIN = "stable"
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")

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


def stable_cargo_cmd(*args: str) -> list[str]:
    return ["rustup", "run", RUST_TOOLCHAIN, "cargo", *args]


def make_temp_dir(prefix: str, *, preferred_parent: pathlib.Path | None = None) -> pathlib.Path:
    parent = preferred_parent or DEFAULT_BUILD_DIR
    try:
        parent.mkdir(parents=True, exist_ok=True)
        return pathlib.Path(tempfile.mkdtemp(prefix=prefix, dir=parent))
    except OSError:
        return pathlib.Path(tempfile.mkdtemp(prefix=prefix))


def directory_tree_sha256(root: pathlib.Path) -> str:
    """Compute a deterministic SHA-256 digest of all directories, files, and symlinks under root."""
    if root.is_symlink() or not root.is_dir():
        raise HelperError(f"Expected directory does not exist: {root}")
    digest = hashlib.sha256()
    entries: list[tuple[str, pathlib.Path]] = []
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        dirnames.sort()
        filenames.sort()
        current = pathlib.Path(dirpath)
        for name in dirnames:
            path = current / name
            entries.append((path.relative_to(root).as_posix(), path))
        for name in filenames:
            path = current / name
            entries.append((path.relative_to(root).as_posix(), path))
    entries.sort(key=lambda item: item[0])
    for rel, path in entries:
        if path.is_symlink():
            digest.update(f"L:{rel}\0{os.readlink(path)}\0".encode("utf-8"))
        elif path.is_dir():
            digest.update(f"D:{rel}\0".encode("utf-8"))
        elif path.is_file():
            digest.update(f"F:{rel}\0{sha256_file(path)}\0".encode("utf-8"))
        else:
            raise HelperError(f"Unsupported filesystem entry in tree: {path}")
    return digest.hexdigest()


def run_cmd(
    cmd: list[str],
    *,
    cwd: pathlib.Path | None = None,
    env: dict[str, str] | None = None,
    capture: bool = False,
    check: bool = True,
    input_bytes: bytes | None = None,
    text: bool = True,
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
        if input_bytes is None and text:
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


def find_local_verified_crate_archive(
    crate_spec: dict[str, Any],
    *,
    explicit_archive: pathlib.Path | None,
    cache_dir: pathlib.Path,
) -> pathlib.Path | None:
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
    return None


def find_or_fetch_crate_archive(
    crate_spec: dict[str, Any],
    *,
    explicit_archive: pathlib.Path | None,
    cache_dir: pathlib.Path,
    offline: bool,
) -> pathlib.Path:
    filename = f"{crate_spec['name']}-{crate_spec['version']}.crate"
    expected_sha = crate_spec["crate_sha256"]

    local = find_local_verified_crate_archive(
        crate_spec,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )
    if local is not None:
        return local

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
    if dest_dir.exists() or dest_dir.is_symlink():
        raise HelperError(f"Refusing to overwrite existing directory during extraction: {dest_dir}")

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


def apply_crate_patch(crate_dir: pathlib.Path, patch_path: pathlib.Path) -> None:
    run_cmd(
        ["patch", "--batch", "--forward", "-p1", "-d", str(crate_dir)],
        input_bytes=patch_path.read_bytes(),
        capture=True,
    )


def compute_expected_vendored_tree_sha256(
    crate_spec: dict[str, Any],
    archive_path: pathlib.Path,
    patch_path: pathlib.Path,
) -> str:
    expected_dir_name = f"{crate_spec['name']}-{crate_spec['version']}"
    tmp_root = make_temp_dir("vendor-verify-")
    try:
        extracted = safe_extract_crate(archive_path, expected_dir_name, tmp_root)
        apply_crate_patch(extracted, patch_path)
        return directory_tree_sha256(extracted)
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)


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
        data = json.loads(stamp_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise HelperError(f"Corrupted stamp file at {stamp_path}: {exc}") from exc
    if not isinstance(data, dict):
        raise HelperError(f"Corrupted stamp file at {stamp_path}: expected JSON object")
    return data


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


def git_apply_env(target_dir: pathlib.Path) -> dict[str, str]:
    env = dict(os.environ)
    env["GIT_CEILING_DIRECTORIES"] = str(target_dir.resolve().parent)
    return env


def verify_sdk_checkout_state(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    *,
    allow_updated_cargo_lock: bool,
    allowed_sdk_patch_paths: set[str] | None = None,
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
    if existing_stamp is not None and existing_stamp.get("sdk_commit") != expected_commit:
        raise HelperError(
            f"Existing stamp in {sdk_dir} records commit {existing_stamp.get('sdk_commit')}, expected {expected_commit}"
        )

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

    allowed_exact_paths: set[str] = {
        "Cargo.toml",
        "Cargo.lock",
        STAMP_FILENAME,
    }
    allowed_vendor_prefixes: set[str] = set()
    for crate_spec in manifest["vendored_crates"]:
        rel = crate_spec["vendor_relpath"].rstrip("/")
        allowed_vendor_prefixes.add(rel + "/")
    if allowed_sdk_patch_paths is not None:
        allowed_exact_paths.update(allowed_sdk_patch_paths)
    else:
        recorded_patches = existing_stamp.get("sdk_patches", {})
        if not isinstance(recorded_patches, dict):
            raise HelperError(f"Corrupted sdk_patches metadata in {sdk_dir / STAMP_FILENAME}")
        for patch_record in recorded_patches.values():
            if not isinstance(patch_record, dict):
                raise HelperError(f"Corrupted patch record in {sdk_dir / STAMP_FILENAME}")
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


def apply_cargo_toml_patch_text(
    text: str,
    crate_spec: dict[str, Any],
    cargo_toml_path: pathlib.Path,
) -> str:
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

    return text


def ensure_cargo_toml_patch(sdk_dir: pathlib.Path, crate_spec: dict[str, Any]) -> None:
    cargo_toml_path = sdk_dir / "Cargo.toml"
    original = cargo_toml_path.read_text(encoding="utf-8")
    updated = apply_cargo_toml_patch_text(original, crate_spec, cargo_toml_path)
    if updated != original:
        cargo_toml_path.write_text(updated, encoding="utf-8")


def verify_cargo_toml_patches(sdk_dir: pathlib.Path, manifest: dict[str, Any]) -> None:
    cargo_toml_path = sdk_dir / "Cargo.toml"
    if not cargo_toml_path.is_file():
        raise HelperError(f"Missing Cargo.toml in SDK checkout: {cargo_toml_path}")
    actual = cargo_toml_path.read_text(encoding="utf-8")
    if is_git_repo(sdk_dir):
        expected = run_cmd(["git", "show", "HEAD:Cargo.toml"], cwd=sdk_dir, capture=True).stdout
        for crate_spec in manifest["vendored_crates"]:
            expected = apply_cargo_toml_patch_text(expected, crate_spec, cargo_toml_path)
        if actual != expected:
            raise HelperError(
                f"SDK Cargo.toml at {cargo_toml_path} drifted from expected workspace/patch configuration.\n"
                f"Re-prepare from a clean checkout or restore Cargo.toml before building."
            )
    else:
        expected = actual
        for crate_spec in manifest["vendored_crates"]:
            expected = apply_cargo_toml_patch_text(expected, crate_spec, cargo_toml_path)
        if actual != expected:
            raise HelperError(
                f"SDK Cargo.toml at {cargo_toml_path} is missing required workspace exclude or [patch.crates-io] entries."
            )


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
    expected_dir_name = f"{crate_spec['name']}-{crate_spec['version']}"
    if vendor_dest.name != expected_dir_name:
        raise HelperError(
            f"vendor_relpath basename must match {expected_dir_name}, got {vendor_dest.name}"
        )

    prev_record = (existing_stamp or {}).get("vendored_crates", {}).get(crate_spec["name"])
    if vendor_dest.exists() or vendor_dest.is_symlink():
        if vendor_dest.is_symlink() or not vendor_dest.is_dir():
            raise HelperError(
                f"Refusing non-directory vendored crate path at {vendor_dest}; remove or inspect it manually."
            )
        actual_tree_sha = directory_tree_sha256(vendor_dest)
        if (
            isinstance(prev_record, dict)
            and prev_record.get("version") == crate_spec["version"]
            and prev_record.get("crate_sha256") == crate_spec["crate_sha256"]
            and prev_record.get("patch_sha256") == actual_patch_sha
            and isinstance(prev_record.get("tree_sha256"), str)
            and actual_tree_sha != prev_record["tree_sha256"]
        ):
            raise HelperError(
                f"Vendored crate `{crate_spec['name']}` at {vendor_dest} drifted from stamped tree_sha256.\n"
                f"  expected tree sha256: {prev_record['tree_sha256']}\n"
                f"  actual tree sha256:   {actual_tree_sha}\n"
                f"Existing files were left untouched to preserve local edits; inspect or remove {vendor_dest} manually."
            )

        archive_path = find_or_fetch_crate_archive(
            crate_spec,
            explicit_archive=explicit_archive,
            cache_dir=cache_dir,
            offline=offline,
        )
        expected_tree_sha = compute_expected_vendored_tree_sha256(crate_spec, archive_path, patch_path)
        if actual_tree_sha != expected_tree_sha:
            raise HelperError(
                f"Vendored crate `{crate_spec['name']}` at {vendor_dest} drifted from verified "
                f"{archive_path.name} + {patch_path.name}.\n"
                f"  expected tree sha256: {expected_tree_sha}\n"
                f"  actual tree sha256:   {actual_tree_sha}\n"
                f"Existing files were left untouched to preserve local edits; inspect or remove {vendor_dest} manually."
            )
        if isinstance(prev_record, dict) and not prev_record.get("tree_sha256"):
            print(
                f"-- Verified existing vendored {crate_spec['name']} {crate_spec['version']} against "
                f"{archive_path.name} + {patch_path.name}; migrating stamp with tree_sha256"
            )
        else:
            print(f"-- Vendored {crate_spec['name']} {crate_spec['version']} already prepared and verified")
        ensure_cargo_toml_patch(sdk_dir, crate_spec)
        return {
            "name": crate_spec["name"],
            "version": crate_spec["version"],
            "crate_sha256": crate_spec["crate_sha256"],
            "vendor_relpath": crate_spec["vendor_relpath"],
            "patch": crate_spec["patch"],
            "patch_sha256": actual_patch_sha,
            "tree_sha256": expected_tree_sha,
        }

    archive_path = find_or_fetch_crate_archive(
        crate_spec,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
        offline=offline,
    )

    vendor_dest.parent.mkdir(parents=True, exist_ok=True)
    tmp_root = make_temp_dir("vendor-stage-", preferred_parent=vendor_dest.parent)
    try:
        print(f"-- Extracting verified {archive_path.name} into {vendor_dest}")
        staged = safe_extract_crate(archive_path, expected_dir_name, tmp_root)
        print(f"-- Applying {patch_path.name} to {vendor_dest}")
        apply_crate_patch(staged, patch_path)
        tree_sha = directory_tree_sha256(staged)
        shutil.move(str(staged), str(vendor_dest))
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)

    ensure_cargo_toml_patch(sdk_dir, crate_spec)

    return {
        "name": crate_spec["name"],
        "version": crate_spec["version"],
        "crate_sha256": crate_spec["crate_sha256"],
        "vendor_relpath": crate_spec["vendor_relpath"],
        "patch": crate_spec["patch"],
        "patch_sha256": actual_patch_sha,
        "tree_sha256": tree_sha,
    }


def verify_sdk_patch_applied(
    target_dir: pathlib.Path,
    patch_label: str,
    patch_path: pathlib.Path,
    *,
    kind: str = "SDK patch",
) -> None:
    reverse_check = run_cmd(
        ["git", "apply", "--reverse", "--check", str(patch_path)],
        cwd=target_dir,
        env=git_apply_env(target_dir),
        capture=True,
        check=False,
    )
    if reverse_check.returncode != 0:
        details = reverse_check.stderr.strip() or reverse_check.stdout.strip()
        suffix = f":\n{details}" if details else ""
        raise HelperError(
            f"{kind} `{patch_label}` is not cleanly applied to {target_dir} "
            f"(`git apply --reverse --check` failed){suffix}"
        )


def verify_exact_sdk_patch_files(
    sdk_dir: pathlib.Path,
    verified_patches: list[tuple[dict[str, Any], pathlib.Path]],
) -> None:
    """Verify patched git files match HEAD + applied tracked patches byte-for-byte."""
    if not verified_patches or not is_git_repo(sdk_dir):
        return

    touched = sorted(
        {
            rel
            for _, patch_path in verified_patches
            for rel in parse_patch_touched_paths(patch_path)
        }
    )
    tmp_dir = make_temp_dir("sdk-patch-verify-")
    try:
        env = dict(os.environ)
        env["GIT_CEILING_DIRECTORIES"] = str(tmp_dir.resolve().parent)
        for rel in touched:
            exists_at_head = run_cmd(
                ["git", "cat-file", "-e", f"HEAD:{rel}"],
                cwd=sdk_dir,
                capture=True,
                check=False,
            )
            if exists_at_head.returncode == 0:
                blob = run_cmd(
                    ["git", "show", f"HEAD:{rel}"],
                    cwd=sdk_dir,
                    capture=True,
                    text=False,
                ).stdout
                out = tmp_dir / rel
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(blob)

        for _, patch_path in verified_patches:
            run_cmd(["git", "apply", str(patch_path)], cwd=tmp_dir, env=env, capture=True)

        mismatches: list[str] = []
        for rel in touched:
            expected = tmp_dir / rel
            actual = sdk_dir / rel
            if actual.is_symlink() or expected.is_file() != actual.is_file():
                mismatches.append(rel)
            elif expected.is_file() and expected.read_bytes() != actual.read_bytes():
                mismatches.append(rel)

        if mismatches:
            formatted = "\n  ".join(mismatches)
            raise HelperError(
                f"SDK source files under patched paths drifted from HEAD + tracked patches in {sdk_dir}:\n  {formatted}"
            )
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def validate_preserved_sdk_patch(
    sdk_dir: pathlib.Path,
    spec: dict[str, Any],
    *,
    patch_dir: pathlib.Path,
    require_pinned_checksums: bool,
) -> tuple[dict[str, Any], pathlib.Path]:
    patch_path = patch_dir / spec["path"]
    if not patch_path.is_file():
        raise HelperError(
            f"Previously recorded SDK patch `{spec['path']}` is missing at {patch_path}; "
            f"cannot verify preserved patch state."
        )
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
    verify_sdk_patch_applied(sdk_dir, spec["path"], patch_path, kind="Preserved SDK patch")
    return (
        {
            "path": spec["path"],
            "sha256": actual_sha,
            "required": bool(spec.get("required")),
            "touched_paths": sorted(parse_patch_touched_paths(patch_path)),
        },
        patch_path,
    )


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
    existing_patches = (existing_stamp or {}).get("sdk_patches", {})
    if not isinstance(existing_patches, dict):
        raise HelperError(f"Corrupted sdk_patches metadata in {sdk_dir / STAMP_FILENAME}")

    manifest_specs = {spec["name"]: spec for spec in manifest.get("sdk_patches", [])}
    unknown = sorted(name for name in existing_patches if name not in manifest_specs)
    if unknown:
        raise HelperError(
            f"Existing stamp in {sdk_dir} records unrecognized SDK patch(es): {', '.join(unknown)}"
        )

    applied: dict[str, Any] = {}
    verified_patches: list[tuple[dict[str, Any], pathlib.Path]] = []

    if only_ruma:
        for spec in manifest.get("sdk_patches", []):
            name = spec["name"]
            if name in existing_patches:
                record, patch_path = validate_preserved_sdk_patch(
                    sdk_dir,
                    spec,
                    patch_dir=patch_dir,
                    require_pinned_checksums=require_pinned_checksums,
                )
                applied[name] = record
                verified_patches.append((spec, patch_path))
        verify_exact_sdk_patch_files(sdk_dir, verified_patches)
        print("-- Skipping SDK patches (--only ruma-events)")
        return applied

    for spec in manifest.get("sdk_patches", []):
        name = spec["name"]
        prev = existing_patches.get(name)
        if name == "sdk-integration-tests" and skip_integration_tests_patch:
            if prev is not None:
                record, patch_path = validate_preserved_sdk_patch(
                    sdk_dir,
                    spec,
                    patch_dir=patch_dir,
                    require_pinned_checksums=require_pinned_checksums,
                )
                applied[name] = record
                verified_patches.append((spec, patch_path))
            print(f"-- Skipping optional patch {spec['path']} (--skip-integration-tests-patch)")
            continue

        patch_path = patch_dir / spec["path"]
        if not patch_path.is_file():
            if prev is not None:
                raise HelperError(
                    f"Previously recorded SDK patch `{spec['path']}` is missing at {patch_path}; "
                    f"cannot verify preserved patch state."
                )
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
            env=git_apply_env(sdk_dir),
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
            verified_patches.append((spec, patch_path))
            continue

        if isinstance(prev, dict) and prev.get("sha256") != actual_sha:
            raise HelperError(
                f"Updated patch {spec['path']} is not applied to {sdk_dir}.\n"
                f"Refusing destructive reset; prepare a clean checkout or explicitly apply the reviewed changes."
            )

        forward_check = run_cmd(
            ["git", "apply", "--check", str(patch_path)],
            cwd=sdk_dir,
            env=git_apply_env(sdk_dir),
            capture=True,
            check=False,
        )
        if forward_check.returncode != 0:
            raise HelperError(
                f"SDK patch {patch_path} does not apply cleanly to {sdk_dir}:\n{forward_check.stderr.strip()}"
            )

        print(f"-- Applying SDK patch {spec['path']}")
        run_cmd(["git", "apply", str(patch_path)], cwd=sdk_dir, env=git_apply_env(sdk_dir), capture=True)
        applied[name] = {
            "path": spec["path"],
            "sha256": actual_sha,
            "required": bool(spec.get("required")),
            "touched_paths": touched_paths,
        }
        verified_patches.append((spec, patch_path))

    verify_exact_sdk_patch_files(sdk_dir, verified_patches)
    return applied


def verify_tracked_lockfile(patch_dir: pathlib.Path, manifest: dict[str, Any]) -> tuple[pathlib.Path, str]:
    lock_spec = manifest.get("lockfile", {})
    tracked_lock = patch_dir / lock_spec["path"]
    if not tracked_lock.is_file():
        raise HelperError(f"Tracked lockfile missing: {tracked_lock}")
    tracked_sha = sha256_file(tracked_lock)
    pinned_lock_sha = lock_spec.get("sha256")
    if pinned_lock_sha and tracked_sha != pinned_lock_sha:
        raise HelperError(
            f"Tracked Cargo.lock checksum mismatch:\n"
            f"  manifest: {pinned_lock_sha}\n"
            f"  on disk:  {tracked_sha}\n"
            f"Run `prepare_sdk.py pin-checksums` if you intentionally updated {tracked_lock.name}."
        )
    return tracked_lock, tracked_sha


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
    tracked_lock, tracked_sha = verify_tracked_lockfile(patch_dir, manifest)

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
        cmd = stable_cargo_cmd("metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--locked", "--format-version", "1")
        if offline:
            cmd.append("--offline")
        check = run_cmd(cmd, cwd=sdk_dir, capture=True, check=False)
        if check.returncode == 0:
            locked_verified = True
            print(f"-- Verified Cargo.lock with `rustup run {RUST_TOOLCHAIN} cargo metadata --locked`")
        elif allow_lock_refresh:
            print("-- Refreshing Cargo.lock inside SDK checkout (--allow-lock-refresh)")
            refresh_cmd = stable_cargo_cmd("metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--format-version", "1")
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
                f"Cargo.lock verification (`rustup run {RUST_TOOLCHAIN} cargo metadata --locked`) failed in {sdk_dir}:\n"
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
    rustc_out = run_cmd(["rustup", "run", RUST_TOOLCHAIN, "rustc", "--version"], capture=True).stdout.strip()
    actual_ver = parse_version_tuple(rustc_out)
    required_ver = parse_version_tuple(required_rust_version)
    if actual_ver and required_ver and actual_ver[:2] < required_ver[:2]:
        raise HelperError(
            f"Rust {required_rust_version}+ is required by matrix-rust-sdk, found `{rustc_out}`."
        )

    installed_out = run_cmd(
        ["rustup", "target", "list", "--toolchain", RUST_TOOLCHAIN, "--installed"],
        capture=True,
    ).stdout
    installed = {line.strip() for line in installed_out.splitlines() if line.strip()}
    missing = [target for target in targets if target not in installed]
    if missing:
        raise HelperError(
            "Rust stable toolchain is missing required target(s):\n"
            f"  rustup target add --toolchain {RUST_TOOLCHAIN} {' '.join(missing)}"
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

    if existing_stamp is not None:
        allowed_patch_paths = {
            rel
            for rec in sdk_patch_records.values()
            for rel in rec.get("touched_paths", [])
        }
        verify_sdk_checkout_state(
            sdk_dir,
            manifest,
            allow_updated_cargo_lock=args.allow_updated_cargo_lock,
            allowed_sdk_patch_paths=allowed_patch_paths,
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
    if not isinstance(built, dict) or not built.get("inputs_sha256") or not built.get("artifacts_sha256"):
        raise HelperError("The SDK patches are prepared but a verified build is missing. Rebuild the patched SDK.")
    if built["inputs_sha256"] != build_inputs_fingerprint(sdk_dir, manifest):
        raise HelperError("The SDK sources or patch inputs changed after the last build. Rebuild the patched SDK.")
    if built["artifacts_sha256"] != build_artifacts_fingerprint(sdk_dir):
        raise HelperError("The SDK build artifacts changed after the last build. Rebuild the patched SDK.")


def verify_sdk_preparation(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    *,
    patch_dir: pathlib.Path,
    allow_missing_crypto_patch: bool = False,
    require_release_lock: bool = True,
    require_git_repo: bool = False,
    explicit_archive: pathlib.Path | None = None,
    cache_dir: pathlib.Path | None = None,
) -> dict[str, Any]:
    """Verify stamp, git state, vendored crate trees, applied SDK patches, and pinned Cargo.lock."""
    if not sdk_dir.is_dir():
        raise HelperError(f"SDK directory does not exist: {sdk_dir}")
    if require_git_repo and not is_git_repo(sdk_dir):
        raise HelperError(f"Target SDK directory is not a git repository: {sdk_dir}")

    stamp = read_stamp(sdk_dir)
    if stamp is None:
        raise HelperError(
            f"SDK checkout at {sdk_dir} is missing {STAMP_FILENAME}.\n"
            f"Refusing unpatched or externally modified SDK checkout; prepare via prepare_sdk.py."
        )

    expected_commit = manifest["sdk"]["commit"]
    if stamp.get("sdk_commit") != expected_commit:
        raise HelperError(
            f"SDK stamp commit mismatch: expected {expected_commit}, got {stamp.get('sdk_commit')}"
        )
    if is_git_repo(sdk_dir):
        actual_head = run_cmd(["git", "rev-parse", "HEAD"], cwd=sdk_dir, capture=True).stdout.strip()
        if actual_head != expected_commit:
            raise HelperError(
                f"SDK git HEAD mismatch: expected {expected_commit}, got {actual_head}"
            )

    verify_cargo_toml_patches(sdk_dir, manifest)

    # Verify vendored patched crates.
    vendored_crates = stamp.get("vendored_crates")
    if not isinstance(vendored_crates, dict):
        raise HelperError(f"SDK stamp at {sdk_dir} is missing vendored_crates metadata; re-prepare the SDK.")
    effective_cache_dir = cache_dir if cache_dir is not None else DEFAULT_CRATE_CACHE_DIR
    for crate_spec in manifest["vendored_crates"]:
        name = crate_spec["name"]
        patch_path = patch_dir / crate_spec["patch"]
        if not patch_path.is_file():
            raise HelperError(f"Missing tracked crate patch: {patch_path}")
        on_disk_sha = sha256_file(patch_path)
        if crate_spec.get("patch_sha256") and on_disk_sha != crate_spec["patch_sha256"]:
            raise HelperError(f"Manifest checksum mismatch for {patch_path.name}")

        rec = vendored_crates.get(name)
        if not isinstance(rec, dict):
            raise HelperError(f"SDK stamp does not record patched crate `{name}`.")
        if (
            rec.get("version") != crate_spec["version"]
            or rec.get("crate_sha256") != crate_spec["crate_sha256"]
            or rec.get("vendor_relpath") != crate_spec["vendor_relpath"]
            or rec.get("patch") != crate_spec["patch"]
        ):
            raise HelperError(f"SDK vendored crate `{name}` version/checksum metadata mismatch.")
        if rec.get("patch_sha256") != on_disk_sha:
            raise HelperError(
                f"SDK is stale: `{crate_spec['patch']}` changed since SDK was prepared.\n"
                f"Rebuild with `python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py build --simulator`."
            )

        vendor_dest = sdk_dir / crate_spec["vendor_relpath"]
        if vendor_dest.is_symlink() or not (vendor_dest / "Cargo.toml").is_file():
            raise HelperError(f"Missing vendored crate directory: {vendor_dest}")

        recorded_tree_sha = rec.get("tree_sha256")
        if not isinstance(recorded_tree_sha, str) or not SHA256_RE.fullmatch(recorded_tree_sha):
            raise HelperError(
                f"SDK stamp for vendored crate `{name}` is missing a verified `tree_sha256`.\n"
                f"Run `python3 Tools/SDKPatches/BeeperFLOE/prepare_sdk.py prepare --sdk-dir {sdk_dir} --offline` "
                f"to validate the vendored tree against the checksum-verified archive and migrate the stamp without rebuilding."
            )

        actual_tree_sha = directory_tree_sha256(vendor_dest)
        if actual_tree_sha != recorded_tree_sha:
            raise HelperError(
                f"Vendored crate `{name}` at {vendor_dest} drifted from verified tree_sha256.\n"
                f"  expected: {recorded_tree_sha}\n"
                f"  actual:   {actual_tree_sha}"
            )

        verify_sdk_patch_applied(vendor_dest, crate_spec["patch"], patch_path, kind="Vendored crate patch")

        archive_path = find_local_verified_crate_archive(
            crate_spec,
            explicit_archive=explicit_archive,
            cache_dir=effective_cache_dir,
        )
        if archive_path is not None:
            expected_tree_sha = compute_expected_vendored_tree_sha256(crate_spec, archive_path, patch_path)
            if actual_tree_sha != expected_tree_sha or recorded_tree_sha != expected_tree_sha:
                raise HelperError(
                    f"Vendored crate `{name}` at {vendor_dest} does not match verified "
                    f"{archive_path.name} + {patch_path.name}.\n"
                    f"  expected: {expected_tree_sha}\n"
                    f"  actual:   {actual_tree_sha}\n"
                    f"  stamped:  {recorded_tree_sha}"
                )

    # Verify required & recorded SDK patches.
    recorded_patches = stamp.get("sdk_patches")
    if not isinstance(recorded_patches, dict):
        raise HelperError(f"SDK stamp at {sdk_dir} is missing sdk_patches metadata; re-prepare the SDK.")
    manifest_patch_names = {spec["name"] for spec in manifest.get("sdk_patches", [])}
    unknown_patches = sorted(name for name in recorded_patches if name not in manifest_patch_names)
    if unknown_patches:
        raise HelperError(
            f"SDK stamp at {sdk_dir} records unrecognized SDK patch(es): {', '.join(unknown_patches)}"
        )

    verified_patches: list[tuple[dict[str, Any], pathlib.Path]] = []
    allowed_sdk_patch_paths: set[str] = set()
    for spec in manifest.get("sdk_patches", []):
        name = spec["name"]
        patch_path = patch_dir / spec["path"]
        rec = recorded_patches.get(name)
        is_required = bool(spec.get("required"))
        if rec is not None and not isinstance(rec, dict):
            raise HelperError(f"Corrupted stamp record for SDK patch `{name}` in {sdk_dir / STAMP_FILENAME}")
        if not is_required and rec is None:
            continue

        if not patch_path.is_file():
            if is_required and allow_missing_crypto_patch and name == "matrix-sdk-crypto" and rec is None:
                continue
            if is_required and rec is None:
                raise HelperError(
                    f"Missing required SDK patch `{spec['path']}` in {patch_dir}.\n"
                    f"Full Beeper FLOE support requires both ruma-events.patch and matrix-sdk-crypto.patch."
                )
            raise HelperError(
                f"Recorded SDK patch `{spec['path']}` is missing at {patch_path}; cannot verify SDK state."
            )

        on_disk_sha = sha256_file(patch_path)
        if spec.get("sha256") and on_disk_sha != spec["sha256"]:
            raise HelperError(f"Manifest checksum mismatch for {spec['path']}")
        if rec is None:
            if allow_missing_crypto_patch and name == "matrix-sdk-crypto":
                continue
            raise HelperError(
                f"SDK at {sdk_dir} does not have required patch `{spec['path']}` applied.\n"
                f"Re-prepare and rebuild the SDK."
            )
        if rec.get("sha256") != on_disk_sha:
            raise HelperError(
                f"SDK is stale: `{spec['path']}` changed since SDK was prepared; re-prepare and rebuild the SDK."
            )
        expected_touched = sorted(parse_patch_touched_paths(patch_path))
        if rec.get("path") != spec["path"] or rec.get("touched_paths") != expected_touched:
            raise HelperError(
                f"SDK stamp metadata for `{spec['path']}` does not match tracked patch; re-prepare the SDK."
            )
        verify_sdk_patch_applied(
            sdk_dir,
            spec["path"],
            patch_path,
            kind="Required SDK patch" if is_required else "Recorded SDK patch",
        )
        verified_patches.append((spec, patch_path))
        allowed_sdk_patch_paths.update(expected_touched)

    verify_exact_sdk_patch_files(sdk_dir, verified_patches)

    if is_git_repo(sdk_dir):
        verify_sdk_checkout_state(
            sdk_dir,
            manifest,
            allow_updated_cargo_lock=not require_release_lock,
            allowed_sdk_patch_paths=allowed_sdk_patch_paths,
        )

    # Verify tracked and applied Cargo.lock against manifest checksum and locked_verified.
    _, tracked_lock_sha = verify_tracked_lockfile(patch_dir, manifest)
    manifest_lock_sha = manifest.get("lockfile", {}).get("sha256")
    if not manifest_lock_sha:
        raise HelperError(
            f"Manifest lockfile sha256 is not pinned in {MANIFEST_PATH}; run `prepare_sdk.py pin-checksums`."
        )
    if tracked_lock_sha != manifest_lock_sha:
        raise HelperError(
            f"Tracked Cargo.lock checksum mismatch: manifest {manifest_lock_sha}, on disk {tracked_lock_sha}"
        )

    sdk_lock = sdk_dir / "Cargo.lock"
    if not sdk_lock.is_file():
        raise HelperError(f"Missing Cargo.lock in SDK checkout: {sdk_lock}")
    applied_lock_sha = sha256_file(sdk_lock)

    lock_rec = stamp.get("lockfile")
    if not isinstance(lock_rec, dict):
        raise HelperError(f"SDK stamp at {sdk_dir} is missing lockfile verification metadata; re-prepare the SDK.")
    if require_release_lock:
        if lock_rec.get("tracked_sha256") != manifest_lock_sha:
            raise HelperError(
                f"SDK stamp tracked Cargo.lock checksum mismatch: "
                f"expected {manifest_lock_sha}, got {lock_rec.get('tracked_sha256')}. Re-prepare the SDK."
            )
        if lock_rec.get("applied_sha256") != manifest_lock_sha or applied_lock_sha != manifest_lock_sha:
            raise HelperError(
                f"SDK Cargo.lock does not match pinned manifest lockfile ({manifest_lock_sha}).\n"
                f"Refusing uncaptured `--allow-lock-refresh` or `--lock-mode preserve` state as release-ready; "
                f"capture via `refresh-lock` and re-prepare, or re-prepare with `--lock-mode apply`."
            )
        if lock_rec.get("locked_verified") is not True:
            raise HelperError(
                f"SDK Cargo.lock was not verified with `--locked` (locked_verified={lock_rec.get('locked_verified')!r}).\n"
                f"Refusing `--no-verify-lock` or uncaptured `--allow-lock-refresh` state as release-ready; "
                f"re-prepare without `--no-verify-lock`."
            )

    return stamp


def verify_sdk_build(
    sdk_dir: pathlib.Path,
    manifest: dict[str, Any],
    *,
    patch_dir: pathlib.Path,
    require_slices: list[str] | None = None,
    allow_missing_crypto_patch: bool = False,
    explicit_archive: pathlib.Path | None = None,
    cache_dir: pathlib.Path | None = None,
) -> tuple[dict[str, Any], list[dict[str, str]]]:
    """Verify an SDK checkout and its built artifacts without requiring it to be linked first."""
    package_swift = sdk_dir / "Package.swift"
    xcframework = sdk_dir / "bindings/apple/generated/MatrixSDKFFI.xcframework"
    swift_dir = sdk_dir / "bindings/apple/generated/swift"

    if not package_swift.is_file():
        raise HelperError(f"Missing Package.swift in SDK: {package_swift}")
    slices = inspect_xcframework_slices(xcframework)
    if not slices:
        raise HelperError(f"MatrixSDKFFI.xcframework contains no library slices: {xcframework}")
    swift_files = list(swift_dir.glob("*.swift")) if swift_dir.is_dir() else []
    if not swift_files:
        raise HelperError(f"Missing generated UniFFI Swift bindings in {swift_dir}")

    for required_slice in require_slices or []:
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

    stamp = verify_sdk_preparation(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        allow_missing_crypto_patch=allow_missing_crypto_patch,
        require_release_lock=True,
        require_git_repo=False,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )
    verify_built_inputs(sdk_dir, manifest, stamp)
    return stamp, slices


def cmd_build(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    patch_dir = args.manifest.resolve().parent
    cache_dir = pathlib.Path(args.cache_dir).expanduser().resolve()
    explicit_archive = pathlib.Path(args.crate_archive).expanduser().resolve() if args.crate_archive else None
    targets = resolve_targets(args)

    if args.prebuilt:
        raise HelperError("Patched SDK builds must compile their sources; omit --prebuilt.")

    if args.profile not in VALID_PROFILES:
        raise HelperError(f"Unsupported profile {args.profile!r}. Valid: {', '.join(sorted(VALID_PROFILES))}")

    check_rust_toolchain(manifest["sdk"]["rust_version"], targets)

    if not args.skip_prepare:
        cmd_prepare(args)

    # Require valid preparation state and actual patch/source verification before every build,
    # including --skip-prepare.
    stamp = verify_sdk_preparation(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        allow_missing_crypto_patch=args.allow_missing_crypto_patch,
        require_release_lock=True,
        require_git_repo=True,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )

    cmd = stable_cargo_cmd("xtask", "swift", "build-framework", "--profile", args.profile)
    for triple in targets:
        cmd.extend(["--target", triple])
    if args.ios_deployment_target:
        cmd.extend(["--ios-deployment-target", args.ios_deployment_target])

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

    stamp["last_build"] = {
        "profile": args.profile,
        "targets": targets,
        "slices": slices,
        "inputs_sha256": inputs_before_build,
        "artifacts_sha256": build_artifacts_fingerprint(sdk_dir),
    }
    write_stamp(sdk_dir, stamp)

    verify_sdk_build(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        allow_missing_crypto_patch=args.allow_missing_crypto_patch,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )

    if not args.no_link:
        link_sdk_package(args.repo_root.resolve(), sdk_dir)

    print("-- Build complete")
    return 0


def cmd_link(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    patch_dir = args.manifest.resolve().parent
    sdk_dir = pathlib.Path(args.sdk_dir).expanduser().resolve()
    cache_dir = pathlib.Path(args.cache_dir).expanduser().resolve()
    explicit_archive = pathlib.Path(args.crate_archive).expanduser().resolve() if args.crate_archive else None

    verify_sdk_build(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        require_slices=args.require_slice,
        allow_missing_crypto_patch=args.allow_missing_crypto_patch,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )
    link_sdk_package(args.repo_root.resolve(), sdk_dir)
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    repo_root = args.repo_root.resolve()
    patch_dir = args.manifest.resolve().parent
    cache_dir = pathlib.Path(args.cache_dir).expanduser().resolve()
    explicit_archive = pathlib.Path(args.crate_archive).expanduser().resolve() if args.crate_archive else None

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
    _, slices = verify_sdk_build(
        sdk_dir,
        manifest,
        patch_dir=patch_dir,
        require_slices=args.require_slice,
        allow_missing_crypto_patch=args.allow_missing_crypto_patch,
        explicit_archive=explicit_archive,
        cache_dir=cache_dir,
    )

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
    tmp_root = make_temp_dir("ruma-test-")
    try:
        crate_dir = safe_extract_crate(archive_path, f"ruma-events-{crate_spec['version']}", tmp_root)
        apply_crate_patch(crate_dir, patch_path)

        # In offline mode, always seed Cargo.lock from the pinned tracked lockfile.
        # If trybuild/criterion are not cached, strip only those unused bench/ui-test deps
        # in the ephemeral copy so all FLOE + existing tests run offline.
        if args.offline:
            tracked_lock, _ = verify_tracked_lockfile(patch_dir, manifest)
            shutil.copy2(tracked_lock, crate_dir / "Cargo.lock")
            has_trybuild = any((cargo_home() / "registry" / "cache").glob("*/trybuild-*.crate"))
            has_criterion = any((cargo_home() / "registry" / "cache").glob("*/criterion-0.8.*.crate"))
            if not (has_trybuild and has_criterion):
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

        base_cmd = stable_cargo_cmd("test", "--manifest-path", str(crate_dir / "Cargo.toml"))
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

    cmd = stable_cargo_cmd("metadata", "--manifest-path", str(sdk_dir / "Cargo.toml"), "--format-version", "1")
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
        help="Skip running `rustup run stable cargo metadata --locked` at the end of prepare.",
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
    p_build.add_argument(
        "--skip-prepare",
        action="store_true",
        help="Skip prepare step and build an already-prepared checkout after verifying its patches, vendored crates, and lockfile.",
    )
    p_build.add_argument("--simulator", action="store_true", help="Build for iOS Simulator (aarch64-apple-ios-sim).")
    p_build.add_argument("--device", action="store_true", help="Build for iOS Device (aarch64-apple-ios).")
    p_build.add_argument("--all-ios", action="store_true", help="Build both iOS Simulator and iOS Device slices.")
    p_build.add_argument("--macos", action="store_true", help="Include macOS Apple Silicon (aarch64-apple-darwin).")
    p_build.add_argument("--target", action="append", default=[], help="Explicit Rust target triple (repeatable).")
    p_build.add_argument(
        "--profile",
        default="reldbg",
        choices=sorted(VALID_PROFILES),
        help="Cargo build profile passed to `rustup run stable cargo xtask swift build-framework` (default: reldbg).",
    )
    p_build.add_argument("--ios-deployment-target", default=None, help="Optional IPHONEOS_DEPLOYMENT_TARGET override.")
    # Retained only to emit an explicit rejection error instead of packaging stale prebuilt staticlibs.
    p_build.add_argument("--prebuilt", action="store_true", help=argparse.SUPPRESS)
    p_build.add_argument("--no-link", action="store_true", help="Do not update the repo-root matrix-rust-components-swift symlink.")
    p_build.set_defaults(func=cmd_build)

    p_link = sub.add_parser("link", help="Verify an already-built SDK checkout and link matrix-rust-components-swift.")
    p_link.add_argument("--sdk-dir", default=str(DEFAULT_SDK_DIR), help="Path to built matrix-rust-sdk checkout.")
    p_link.add_argument("--cache-dir", default=str(DEFAULT_CRATE_CACHE_DIR), help="Local crate archive cache path.")
    p_link.add_argument("--crate-archive", default=None, help="Explicit path to ruma-events-0.36.0.crate.")
    p_link.add_argument(
        "--require-slice",
        action="append",
        default=[],
        help="Require XCFramework slice (`simulator`, `device`, or exact LibraryIdentifier).",
    )
    p_link.add_argument(
        "--allow-missing-crypto-patch",
        action="store_true",
        help="Allow linking staged Ruma-only builds before matrix-sdk-crypto.patch is integrated.",
    )
    p_link.set_defaults(func=cmd_link)

    p_verify = sub.add_parser("verify", help="Verify local patched MatrixRustSDK artifacts and patch stamps.")
    p_verify.add_argument("--cache-dir", default=str(DEFAULT_CRATE_CACHE_DIR), help="Local crate archive cache path.")
    p_verify.add_argument("--crate-archive", default=None, help="Explicit path to ruma-events-0.36.0.crate.")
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
