#!/usr/bin/env python3
"""Unit tests for Tools/SDKPatches/BeeperFLOE/prepare_sdk.py safety and verification logic."""

from __future__ import annotations

import copy
import io
import json
import os
import pathlib
import plistlib
import shutil
import sys
import tarfile
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import prepare_sdk


class PrepareSDKTests(unittest.TestCase):
    def setUp(self) -> None:
        prepare_sdk.DEFAULT_BUILD_DIR.mkdir(parents=True, exist_ok=True)
        self.tmp = pathlib.Path(tempfile.mkdtemp(prefix="prepare-sdk-test-", dir=prepare_sdk.DEFAULT_BUILD_DIR))
        self.manifest = prepare_sdk.load_manifest()
        self.cargo_home = self.tmp / "cargo-home"
        self.cargo_home.mkdir()
        self.cargo_home_patch = mock.patch.dict(os.environ, {"CARGO_HOME": str(self.cargo_home)})
        self.cargo_home_patch.start()

    def tearDown(self) -> None:
        self.cargo_home_patch.stop()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_refuses_wrong_commit(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        wrong_head = mock.Mock(returncode=0, stdout="deadbeef" * 5 + "\n", stderr="")
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", return_value=True),
            mock.patch.object(prepare_sdk, "run_cmd", return_value=wrong_head),
        ):
            with self.assertRaises(prepare_sdk.HelperError) as ctx:
                prepare_sdk.verify_sdk_checkout_state(sdk, self.manifest, allow_updated_cargo_lock=False)
        self.assertIn("wrong commit", str(ctx.exception))

    def test_refuses_dirty_unprepared_checkout(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        pinned = self.manifest["sdk"]["commit"]
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", return_value=True),
            mock.patch.object(
                prepare_sdk,
                "run_cmd",
                side_effect=[
                    mock.Mock(returncode=0, stdout=pinned + "\n", stderr=""),
                    mock.Mock(returncode=0, stdout=" M crates/matrix-sdk/src/lib.rs\n", stderr=""),
                ],
            ),
        ):
            with self.assertRaises(prepare_sdk.HelperError) as ctx:
                prepare_sdk.verify_sdk_checkout_state(sdk, self.manifest, allow_updated_cargo_lock=False)
        self.assertIn("dirty SDK checkout", str(ctx.exception))
        self.assertIn("crates/matrix-sdk/src/lib.rs", str(ctx.exception))

    def test_allows_seed_cargo_lock_on_unprepared_checkout(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        pinned = self.manifest["sdk"]["commit"]
        seed_sha = self.manifest["sdk"]["seed_cargo_lock_sha256"]
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", return_value=True),
            mock.patch.object(
                prepare_sdk,
                "run_cmd",
                side_effect=[
                    mock.Mock(returncode=0, stdout=pinned + "\n", stderr=""),
                    mock.Mock(returncode=0, stdout=" M Cargo.lock\n", stderr=""),
                ],
            ),
            mock.patch.object(prepare_sdk, "sha256_file", return_value=seed_sha),
        ):
            stamp = prepare_sdk.verify_sdk_checkout_state(sdk, self.manifest, allow_updated_cargo_lock=False)
        self.assertIsNone(stamp)

    def test_refuses_unexpected_dirty_file_in_stamped_checkout(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        pinned = self.manifest["sdk"]["commit"]
        prepare_sdk.write_stamp(
            sdk,
            {
                "sdk_commit": pinned,
                "sdk_patches": {
                    "matrix-sdk-crypto": {
                        "path": "matrix-sdk-crypto.patch",
                        "sha256": "abc",
                        "touched_paths": ["crates/matrix-sdk-crypto/src/file_encryption/attachments.rs"],
                    }
                },
            },
        )
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", return_value=True),
            mock.patch.object(
                prepare_sdk,
                "run_cmd",
                side_effect=[
                    mock.Mock(returncode=0, stdout=pinned + "\n", stderr=""),
                    mock.Mock(
                        returncode=0,
                        stdout=(
                            " M Cargo.toml\n"
                            " M crates/matrix-sdk-crypto/src/file_encryption/attachments.rs\n"
                            " M crates/matrix-sdk/src/unrelated.rs\n"
                        ),
                        stderr="",
                    ),
                ],
            ),
        ):
            with self.assertRaises(prepare_sdk.HelperError) as ctx:
                prepare_sdk.verify_sdk_checkout_state(sdk, self.manifest, allow_updated_cargo_lock=False)
        self.assertIn("crates/matrix-sdk/src/unrelated.rs", str(ctx.exception))

    def test_ensure_cargo_toml_patch_is_idempotent_and_rejects_conflict(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        crate_spec = self.manifest["vendored_crates"][0]

        prepare_sdk.ensure_cargo_toml_patch(sdk, crate_spec)
        first = (sdk / "Cargo.toml").read_text(encoding="utf-8")
        self.assertIn('exclude = ["testing/data", "vendor/ruma-events-0.36.0"]', first)
        self.assertIn('ruma-events = { path = "vendor/ruma-events-0.36.0" }', first)

        prepare_sdk.ensure_cargo_toml_patch(sdk, crate_spec)
        second = (sdk / "Cargo.toml").read_text(encoding="utf-8")
        self.assertEqual(first, second)

        conflict_sdk = make_fake_sdk(
            self.tmp / "conflict-sdk",
            cargo_toml='[workspace]\nexclude = ["testing/data"]\n[patch.crates-io]\nruma-events = { path = "other" }\n',
        )
        with self.assertRaises(prepare_sdk.HelperError) as ctx:
            prepare_sdk.ensure_cargo_toml_patch(conflict_sdk, crate_spec)
        self.assertIn("Conflicting [patch.crates-io] entry", str(ctx.exception))

    def test_link_and_verify_fail_clearly_on_missing_or_unpatched_artifacts(self) -> None:
        env = make_synthetic_workspace(self.tmp / "ws")

        # Missing symlink must fail clearly.
        rc, err = run_workspace_cli(env, "verify")
        self.assertEqual(rc, 1)
        self.assertIn("Missing local MatrixRustSDK package", err)

        # Symlink an unstamped checkout directly; verify must reject missing stamp.
        link_path = env["repo"] / prepare_sdk.SYMLINK_NAME
        link_path.symlink_to(".sdk-build/matrix-rust-sdk")
        rc, err = run_workspace_cli(env, "verify")
        self.assertEqual(rc, 1)
        self.assertIn(prepare_sdk.STAMP_FILENAME, err)

        # Preparing patches alone (without last_build) must not bless an older binary on disk.
        stamp = copy.deepcopy(env["valid_stamp"])
        stamp.pop("last_build")
        prepare_sdk.write_stamp(env["sdk"], stamp)
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]), "--require-slice", "simulator")
        self.assertEqual(rc, 1)
        self.assertIn("verified build is missing", err)

        # Valid prepared + built SDK passes verify for present slice and rejects missing slice.
        prepare_sdk.write_stamp(env["sdk"], env["valid_stamp"])
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]), "--require-slice", "simulator")
        self.assertEqual(rc, 0, err)
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]), "--require-slice", "device")
        self.assertEqual(rc, 1)
        self.assertIn("missing required slice `device`", err)

        # Changing inputs or artifacts after build must fail verify_built_inputs.
        cargo_toml = env["sdk"] / "Cargo.toml"
        original = cargo_toml.read_text(encoding="utf-8")
        cargo_toml.write_text(original + "\n# changed after build\n", encoding="utf-8")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "sources or patch inputs changed"):
            prepare_sdk.verify_built_inputs(env["sdk"], env["manifest"], env["valid_stamp"])
        cargo_toml.write_text(original, encoding="utf-8")

        artifact = env["sdk"] / "bindings/apple/generated/swift/matrix_sdk_ffi.swift"
        artifact.write_text("// replaced by a different SDK build\n", encoding="utf-8")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "build artifacts changed"):
            prepare_sdk.verify_built_inputs(env["sdk"], env["manifest"], env["valid_stamp"])

    def test_build_skip_prepare_rejects_unprepared_checkout(self) -> None:
        env = make_synthetic_workspace(self.tmp / "skip-unprepared")
        stock_sdk = make_fake_sdk(env["repo"] / ".sdk-build/stock-sdk")
        write_fake_xcframework(
            stock_sdk,
            [{"identifier": "ios-arm64-simulator", "platform": "ios", "variant": "simulator"}],
        )

        xtask_calls: list[list[str]] = []
        git_mock_run = make_git_mock_runner(env, xtask_calls=xtask_calls)

        with (
            mock.patch.object(prepare_sdk, "check_rust_toolchain"),
            mock.patch.object(prepare_sdk, "is_git_repo", side_effect=lambda p: p.resolve() == stock_sdk.resolve()),
            mock.patch.object(prepare_sdk, "run_cmd", side_effect=git_mock_run),
        ):
            rc, err = run_workspace_cli(
                env,
                "build",
                "--sdk-dir",
                str(stock_sdk),
                "--cache-dir",
                str(env["cache_dir"]),
                "--skip-prepare",
                "--simulator",
            )

        self.assertEqual(rc, 1)
        self.assertIn(prepare_sdk.STAMP_FILENAME, err)
        self.assertEqual(xtask_calls, [])
        self.assertIsNone(prepare_sdk.read_stamp(stock_sdk))
        self.assertFalse((env["repo"] / prepare_sdk.SYMLINK_NAME).exists())

    def test_build_skip_prepare_and_verify_reject_reverted_or_drifted_sdk_patches(self) -> None:
        env = make_synthetic_workspace(self.tmp / "reverted-patch", include_optional_patch=True)
        sdk = env["sdk"]
        prepare_sdk.write_stamp(sdk, env["valid_stamp"])

        # Start state: fully prepared + built SDK passes verification.
        prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        xtask_calls: list[list[str]] = []
        git_mock_run = make_git_mock_runner(env, xtask_calls=xtask_calls)

        def run_skip_prepare_build() -> tuple[int, str]:
            with (
                mock.patch.object(prepare_sdk, "check_rust_toolchain"),
                mock.patch.object(prepare_sdk, "is_git_repo", side_effect=lambda p: p.resolve() == sdk.resolve()),
                mock.patch.object(prepare_sdk, "run_cmd", side_effect=git_mock_run),
            ):
                return run_workspace_cli(
                    env,
                    "build",
                    "--sdk-dir",
                    str(sdk),
                    "--cache-dir",
                    str(env["cache_dir"]),
                    "--skip-prepare",
                    "--simulator",
                )

        # 1. Revert required matrix-sdk-crypto patch while keeping stale stamp.
        crypto_file = sdk / "crates/matrix-sdk-crypto/src/attachments.rs"
        patched_crypto_text = crypto_file.read_text(encoding="utf-8")
        crypto_file.write_text(env["head_files"]["crates/matrix-sdk-crypto/src/attachments.rs"], encoding="utf-8")

        with self.assertRaisesRegex(prepare_sdk.HelperError, "git apply --reverse --check"):
            prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        rc, err = run_skip_prepare_build()
        self.assertEqual(rc, 1)
        self.assertIn("git apply --reverse --check", err)
        self.assertEqual(xtask_calls, [])

        # 2. Restore required patch, revert recorded optional patch.
        crypto_file.write_text(patched_crypto_text, encoding="utf-8")
        opt_file = sdk / "crates/matrix-sdk/tests/media.rs"
        patched_opt_text = opt_file.read_text(encoding="utf-8")
        opt_file.write_text(env["head_files"]["crates/matrix-sdk/tests/media.rs"], encoding="utf-8")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "git apply --reverse --check"):
            prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        # 3. Restore optional patch, add extra edit far from patch hunks in allowlisted file.
        opt_file.write_text(patched_opt_text, encoding="utf-8")
        crypto_file.write_text("// extra unauthorized edit\n" + patched_crypto_text, encoding="utf-8")
        rc, err = run_skip_prepare_build()
        self.assertEqual(rc, 1)
        self.assertIn("drifted from HEAD + tracked patches", err)
        self.assertEqual(xtask_calls, [])

        # 4. Modified Cargo.toml under allowlisted paths must also fail build --skip-prepare.
        crypto_file.write_text(patched_crypto_text, encoding="utf-8")
        cargo_toml_path = sdk / "Cargo.toml"
        patched_cargo_toml = cargo_toml_path.read_text(encoding="utf-8")
        cargo_toml_path.write_text(patched_cargo_toml + "\n# unauthorized edit\n", encoding="utf-8")
        rc, err = run_skip_prepare_build()
        self.assertEqual(rc, 1)
        self.assertIn("Cargo.toml", err)
        self.assertEqual(xtask_calls, [])

        # 5. Restore exact Cargo.toml and patched files: build --skip-prepare succeeds and verifies cleanly.
        cargo_toml_path.write_text(patched_cargo_toml, encoding="utf-8")
        rc, err = run_skip_prepare_build()
        self.assertEqual(rc, 0, err)
        self.assertEqual(len(xtask_calls), 1)
        self.assertTrue((env["repo"] / prepare_sdk.SYMLINK_NAME).is_symlink())

    def test_vendored_crate_rejects_drift_without_destroying_edits_and_migrates_existing_stamp(self) -> None:
        env = make_synthetic_workspace(self.tmp / "vendor-drift", include_optional_patch=True)
        sdk = env["sdk"]
        crate_spec = env["manifest"]["vendored_crates"][0]
        vendor_dir = sdk / crate_spec["vendor_relpath"]

        # Start with a legacy stamp (no tree_sha256) and existing verified last_build fingerprints.
        legacy_stamp = copy.deepcopy(env["valid_stamp"])
        legacy_stamp["vendored_crates"]["ruma-events"].pop("tree_sha256")
        prepare_sdk.write_stamp(sdk, legacy_stamp)

        # Unmigrated stamp must be rejected by verify with migration guidance.
        with self.assertRaisesRegex(prepare_sdk.HelperError, "missing a verified `tree_sha256`"):
            prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        # Safe migration via `prepare` verifies against archive+patch, adds tree_sha256,
        # leaves files untouched, and preserves existing last_build so verify succeeds without rebuilding.
        prepare_mock_run = make_git_mock_runner(env)
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", side_effect=lambda p: p.resolve() == sdk.resolve()),
            mock.patch.object(prepare_sdk, "run_cmd", side_effect=prepare_mock_run),
        ):
            rc, err = run_workspace_cli(
                env, "prepare", "--sdk-dir", str(sdk), "--cache-dir", str(env["cache_dir"]), "--offline"
            )
        self.assertEqual(rc, 0, err)
        migrated_stamp = prepare_sdk.read_stamp(sdk)
        assert migrated_stamp is not None
        self.assertEqual(migrated_stamp["vendored_crates"]["ruma-events"]["tree_sha256"], env["expected_tree_sha"])
        self.assertEqual(migrated_stamp["last_build"], legacy_stamp["last_build"])

        prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        # Introduce local drift inside vendored source: prepare must fail clearly WITHOUT destroying edits.
        drifted_file = vendor_dir / "src/lib.rs"
        local_edit = "// user local edit that must not be destroyed\n"
        drifted_file.write_text(local_edit, encoding="utf-8")

        with self.assertRaisesRegex(prepare_sdk.HelperError, "drifted"):
            prepare_sdk.prepare_vendored_crate(
                sdk,
                crate_spec,
                migrated_stamp,
                patch_dir=env["patch_dir"],
                explicit_archive=None,
                cache_dir=env["cache_dir"],
                offline=True,
            )
        self.assertEqual(drifted_file.read_text(encoding="utf-8"), local_edit)

        # Verify must also reject drifted vendor source.
        with self.assertRaisesRegex(prepare_sdk.HelperError, "drifted from verified tree_sha256"):
            prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

        # Even if someone forges tree_sha256 in the stamp to match stock/drifted vendor source,
        # verify must still reject it via archive cross-check and vendored reverse-patch check.
        forged_stamp = copy.deepcopy(migrated_stamp)
        forged_stamp["vendored_crates"]["ruma-events"]["tree_sha256"] = prepare_sdk.directory_tree_sha256(vendor_dir)
        forged_stamp["last_build"]["inputs_sha256"] = prepare_sdk.build_inputs_fingerprint(sdk, env["manifest"])
        prepare_sdk.write_stamp(sdk, forged_stamp)
        with self.assertRaisesRegex(prepare_sdk.HelperError, "git apply --reverse --check"):
            prepare_sdk.verify_sdk_build(sdk, env["manifest"], patch_dir=env["patch_dir"], cache_dir=env["cache_dir"])

    def test_only_ruma_events_validates_preserved_sdk_patches(self) -> None:
        env = make_synthetic_workspace(self.tmp / "only-ruma")
        sdk = env["sdk"]
        existing_stamp = copy.deepcopy(env["valid_stamp"])

        # When recorded patch is genuinely applied, --only ruma-events validates and preserves it.
        preserved = prepare_sdk.apply_sdk_patches(
            sdk,
            env["manifest"],
            existing_stamp,
            patch_dir=env["patch_dir"],
            only_ruma=True,
            allow_missing_crypto_patch=False,
            skip_integration_tests_patch=False,
            require_pinned_checksums=True,
        )
        self.assertIn("matrix-sdk-crypto", preserved)
        self.assertEqual(preserved["matrix-sdk-crypto"]["sha256"], env["manifest"]["sdk_patches"][0]["sha256"])

        # Revert the patched file while stamp still claims applied: --only ruma-events must reject stale record.
        crypto_file = sdk / "crates/matrix-sdk-crypto/src/attachments.rs"
        crypto_file.write_text(env["head_files"]["crates/matrix-sdk-crypto/src/attachments.rs"], encoding="utf-8")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "Preserved SDK patch.*git apply --reverse --check"):
            prepare_sdk.apply_sdk_patches(
                sdk,
                env["manifest"],
                existing_stamp,
                patch_dir=env["patch_dir"],
                only_ruma=True,
                allow_missing_crypto_patch=False,
                skip_integration_tests_patch=False,
                require_pinned_checksums=True,
            )

        # Unrecognized patch recorded in stamp must also be rejected.
        bad_stamp = copy.deepcopy(existing_stamp)
        bad_stamp["sdk_patches"]["unknown-patch"] = {"path": "unknown.patch", "sha256": "0" * 64, "touched_paths": []}
        with self.assertRaisesRegex(prepare_sdk.HelperError, "unrecognized SDK patch"):
            prepare_sdk.apply_sdk_patches(
                sdk,
                env["manifest"],
                bad_stamp,
                patch_dir=env["patch_dir"],
                only_ruma=True,
                allow_missing_crypto_patch=False,
                skip_integration_tests_patch=False,
                require_pinned_checksums=True,
            )

    def test_verify_rejects_stale_uncaptured_or_unverified_cargo_lock(self) -> None:
        env = make_synthetic_workspace(self.tmp / "lock-verify")
        sdk = env["sdk"]
        link_path = env["repo"] / prepare_sdk.SYMLINK_NAME
        link_path.symlink_to(".sdk-build/matrix-rust-sdk")
        prepare_sdk.write_stamp(sdk, env["valid_stamp"])

        # Start state: pinned + verified lock passes.
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 0, err)

        # 1. --no-verify-lock (locked_verified=False) must be rejected.
        unverified_stamp = copy.deepcopy(env["valid_stamp"])
        unverified_stamp["lockfile"]["locked_verified"] = False
        prepare_sdk.write_stamp(sdk, unverified_stamp)
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertIn("--no-verify-lock", err)

        # 2. --lock-mode preserve with custom lockfile (even if locked_verified=True) must be rejected.
        (sdk / "Cargo.lock").write_text("# custom preserved lockfile\n", encoding="utf-8")
        preserved_stamp = copy.deepcopy(env["valid_stamp"])
        preserved_stamp["lockfile"]["applied_sha256"] = prepare_sdk.sha256_file(sdk / "Cargo.lock")
        preserved_stamp["lockfile"]["locked_verified"] = True
        preserved_stamp["last_build"]["inputs_sha256"] = prepare_sdk.build_inputs_fingerprint(sdk, env["manifest"])
        prepare_sdk.write_stamp(sdk, preserved_stamp)
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertIn("--lock-mode preserve", err)

        # 3. Uncaptured --allow-lock-refresh result (applied != pinned, locked_verified=False) must be rejected.
        refreshed_stamp = copy.deepcopy(preserved_stamp)
        refreshed_stamp["lockfile"]["locked_verified"] = False
        prepare_sdk.write_stamp(sdk, refreshed_stamp)
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertIn("--allow-lock-refresh", err)

        # 4. Tracked Cargo.lock modified without updating manifest must be rejected.
        shutil.copy2(env["patch_dir"] / "Cargo.lock", sdk / "Cargo.lock")
        prepare_sdk.write_stamp(sdk, env["valid_stamp"])
        (env["patch_dir"] / "Cargo.lock").write_text("# modified tracked lock\n", encoding="utf-8")
        rc, err = run_workspace_cli(env, "verify", "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertIn("Tracked Cargo.lock checksum mismatch", err)

    def test_link_verifies_sdk_before_replacing_symlink_and_refuses_stock(self) -> None:
        env = make_synthetic_workspace(self.tmp / "link-safety")
        good_sdk = env["sdk"]
        prepare_sdk.write_stamp(good_sdk, env["valid_stamp"])

        stock_sdk = make_fake_sdk(env["repo"] / ".sdk-build/stock-sdk")
        write_fake_xcframework(
            stock_sdk,
            [{"identifier": "ios-arm64-simulator", "platform": "ios", "variant": "simulator"}],
        )

        symlink_path = env["repo"] / prepare_sdk.SYMLINK_NAME
        self.assertFalse(symlink_path.exists())

        # Refuses linking stock SDK when no symlink exists yet.
        rc, err = run_workspace_cli(env, "link", "--sdk-dir", str(stock_sdk), "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertIn(prepare_sdk.STAMP_FILENAME, err)
        self.assertFalse(symlink_path.exists())
        self.assertFalse(symlink_path.is_symlink())

        # Links verified SDK without requiring it to be linked first.
        rc, err = run_workspace_cli(env, "link", "--sdk-dir", str(good_sdk), "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 0, err)
        self.assertTrue(symlink_path.is_symlink())
        self.assertEqual(os.readlink(symlink_path), ".sdk-build/matrix-rust-sdk")

        # Refuses replacing existing valid symlink with stock SDK; original symlink stays intact.
        rc, err = run_workspace_cli(env, "link", "--sdk-dir", str(stock_sdk), "--cache-dir", str(env["cache_dir"]))
        self.assertEqual(rc, 1)
        self.assertEqual(os.readlink(symlink_path), ".sdk-build/matrix-rust-sdk")

    def test_toolchain_hint_and_stable_cargo_commands(self) -> None:
        # Missing target hint must include `--toolchain stable`.
        with mock.patch.object(
            prepare_sdk,
            "run_cmd",
            side_effect=[
                mock.Mock(returncode=0, stdout="rustc 1.96.0 (abc)\n", stderr=""),
                mock.Mock(returncode=0, stdout="aarch64-apple-darwin\n", stderr=""),
            ],
        ):
            with self.assertRaises(prepare_sdk.HelperError) as ctx:
                prepare_sdk.check_rust_toolchain("1.96", ["aarch64-apple-ios-sim"])
        self.assertIn("rustup target add --toolchain stable aarch64-apple-ios-sim", str(ctx.exception))

        # sync_cargo_lock and refresh-lock must both use `rustup run stable cargo`.
        env = make_synthetic_workspace(self.tmp / "stable-cargo")
        recorded_cmds: list[list[str]] = []

        def fake_cargo_metadata(cmd: list[str], **kwargs: object) -> mock.Mock:
            recorded_cmds.append(cmd)
            if "--locked" in cmd:
                return mock.Mock(returncode=1, stdout="", stderr="lockfile needs update")
            return mock.Mock(returncode=0, stdout="{}", stderr="")

        with mock.patch.object(prepare_sdk, "run_cmd", side_effect=fake_cargo_metadata):
            lock_rec = prepare_sdk.sync_cargo_lock(
                env["sdk"],
                env["manifest"],
                patch_dir=env["patch_dir"],
                lock_mode="apply",
                offline=True,
                verify_lock=True,
                allow_lock_refresh=True,
            )
        self.assertFalse(lock_rec["locked_verified"])
        self.assertEqual(len(recorded_cmds), 2)
        self.assertEqual(recorded_cmds[0][:5], ["rustup", "run", "stable", "cargo", "metadata"])
        self.assertIn("--locked", recorded_cmds[0])
        self.assertEqual(recorded_cmds[1][:5], ["rustup", "run", "stable", "cargo", "metadata"])
        self.assertNotIn("--locked", recorded_cmds[1])

        refresh_cmds: list[list[str]] = []

        def fake_refresh_run(cmd: list[str], **kwargs: object) -> mock.Mock:
            refresh_cmds.append(cmd)
            return mock.Mock(returncode=0, stdout="{}", stderr="")

        with (
            mock.patch.object(prepare_sdk, "verify_sdk_checkout_state"),
            mock.patch.object(prepare_sdk, "run_cmd", side_effect=fake_refresh_run),
        ):
            rc, err = run_main(
                [
                    "--manifest",
                    str(env["manifest_path"]),
                    "refresh-lock",
                    "--sdk-dir",
                    str(env["sdk"]),
                    "--offline",
                ]
            )
        self.assertEqual(rc, 0, err)
        self.assertEqual(len(refresh_cmds), 1)
        self.assertEqual(refresh_cmds[0][:5], ["rustup", "run", "stable", "cargo", "metadata"])
        self.assertIn("--offline", refresh_cmds[0])

    def test_test_ruma_offline_always_seeds_pinned_lock_and_uses_stable_cargo(self) -> None:
        env = make_synthetic_workspace(self.tmp / "ruma-offline")
        pinned_lock_text = (env["patch_dir"] / "Cargo.lock").read_text(encoding="utf-8")

        def run_test_ruma_and_inspect(*, cached_dev_deps: bool) -> tuple[list[list[str]], str, str, str]:
            cache_idx = self.cargo_home / "registry/cache/index.crates.io-synthetic"
            shutil.rmtree(cache_idx, ignore_errors=True)
            if cached_dev_deps:
                cache_idx.mkdir(parents=True, exist_ok=True)
                (cache_idx / "trybuild-1.0.99.crate").write_bytes(b"synthetic")
                (cache_idx / "criterion-0.8.1.crate").write_bytes(b"synthetic")

            captured_cmds: list[list[str]] = []
            seen_lock = ""
            seen_cargo_toml = ""
            seen_main_rs = ""
            real_run_cmd = prepare_sdk.run_cmd

            def intercept_run(cmd: list[str], **kwargs: object) -> object:
                nonlocal seen_lock, seen_cargo_toml, seen_main_rs
                if cmd[:4] == ["rustup", "run", "stable", "cargo"]:
                    captured_cmds.append(cmd)
                    crate_dir = pathlib.Path(str(kwargs["cwd"]))
                    seen_lock = (crate_dir / "Cargo.lock").read_text(encoding="utf-8")
                    seen_cargo_toml = (crate_dir / "Cargo.toml").read_text(encoding="utf-8")
                    seen_main_rs = (crate_dir / "tests/it/main.rs").read_text(encoding="utf-8")
                    return mock.Mock(returncode=0, stdout="", stderr="")
                return real_run_cmd(cmd, **kwargs)

            with mock.patch.object(prepare_sdk, "run_cmd", side_effect=intercept_run):
                rc, err = run_main(
                    [
                        "--manifest",
                        str(env["manifest_path"]),
                        "test-ruma",
                        "--cache-dir",
                        str(env["cache_dir"]),
                        "--offline",
                    ]
                )
            self.assertEqual(rc, 0, err)
            return captured_cmds, seen_lock, seen_cargo_toml, seen_main_rs

        # Case 1: trybuild/criterion NOT cached -> pinned lock seeded AND bench/ui deps stripped.
        cmds_uncached, lock_uncached, toml_uncached, main_uncached = run_test_ruma_and_inspect(cached_dev_deps=False)
        self.assertEqual(len(cmds_uncached), 2)
        self.assertEqual(cmds_uncached[0][:5], ["rustup", "run", "stable", "cargo", "test"])
        self.assertIn("--offline", cmds_uncached[0])
        self.assertEqual(lock_uncached, pinned_lock_text)
        self.assertNotIn("[dev-dependencies.trybuild]", toml_uncached)
        self.assertNotIn("mod event;", main_uncached)

        # Case 2: trybuild/criterion ARE cached -> pinned lock STILL seeded, bench/ui deps preserved.
        cmds_cached, lock_cached, toml_cached, main_cached = run_test_ruma_and_inspect(cached_dev_deps=True)
        self.assertEqual(len(cmds_cached), 2)
        self.assertEqual(cmds_cached[0][:5], ["rustup", "run", "stable", "cargo", "test"])
        self.assertIn("--offline", cmds_cached[0])
        self.assertEqual(lock_cached, pinned_lock_text)
        self.assertIn("[dev-dependencies.trybuild]", toml_cached)
        self.assertIn("mod event;", main_cached)

    def test_build_rejects_prebuilt_and_omits_it_from_help(self) -> None:
        parser = prepare_sdk.build_parser()
        subparsers_action = next(
            action for action in parser._actions if isinstance(action, prepare_sdk.argparse._SubParsersAction)
        )
        build_help = subparsers_action.choices["build"].format_help()
        self.assertNotIn("--prebuilt", build_help)

        rc, err = run_main(["build", "--prebuilt"])
        self.assertEqual(rc, 1)
        self.assertIn("omit --prebuilt", err)

    def test_optional_sdk_integration_tests_patch_behavior(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        patch_dir = self.tmp / "patches"
        patch_dir.mkdir()
        (patch_dir / "matrix-sdk-crypto.patch").write_text("--- a/a.rs\n+++ b/a.rs\n", encoding="utf-8")
        (patch_dir / "sdk-integration-tests.patch").write_text("--- a/t.rs\n+++ b/t.rs\n", encoding="utf-8")
        test_manifest = json.loads(json.dumps(self.manifest))
        for spec in test_manifest["sdk_patches"]:
            spec["sha256"] = prepare_sdk.sha256_file(patch_dir / spec["path"])

        def fake_run(cmd: list[str], **kwargs: object) -> mock.Mock:
            if "--reverse" in cmd:
                return mock.Mock(returncode=1, stdout="", stderr="")
            return mock.Mock(returncode=0, stdout="", stderr="")

        with mock.patch.object(prepare_sdk, "run_cmd", side_effect=fake_run):
            records = prepare_sdk.apply_sdk_patches(
                sdk,
                test_manifest,
                None,
                patch_dir=patch_dir,
                only_ruma=False,
                allow_missing_crypto_patch=False,
                skip_integration_tests_patch=False,
                require_pinned_checksums=False,
            )

        self.assertIn("matrix-sdk-crypto", records)
        self.assertIn("sdk-integration-tests", records)
        self.assertEqual(records["sdk-integration-tests"]["touched_paths"], ["t.rs"])

    def test_verify_rejects_remote_stock_sdk_fallback_in_project_yml(self) -> None:
        repo = self.tmp / "stock-repo"
        repo.mkdir()
        (repo / "project.yml").write_text(
            "packages:\n  MatrixRustSDK:\n    url: https://github.com/element-hq/matrix-rust-components-swift\n    exactVersion: 26.12.02\n",
            encoding="utf-8",
        )
        with self.assertRaises(prepare_sdk.HelperError) as ctx:
            prepare_sdk.verify_project_yml_local_package(repo)
        self.assertIn("Refusing silent stock SDK fallback", str(ctx.exception))

    def test_updated_patch_requires_matching_applied_source(self) -> None:
        sdk = make_fake_sdk(self.tmp / "sdk")
        patch_dir = self.tmp / "updated-patches"
        patch_dir.mkdir()
        manifest = json.loads(json.dumps(self.manifest))
        for spec in manifest["sdk_patches"]:
            path = patch_dir / spec["path"]
            path.write_text("--- a/example.rs\n+++ b/example.rs\n", encoding="utf-8")
            spec["sha256"] = prepare_sdk.sha256_file(path)
        previous = {"sdk_patches": {"matrix-sdk-crypto": {"sha256": "previous-patch"}}}

        with mock.patch.object(prepare_sdk, "run_cmd", return_value=mock.Mock(returncode=0)):
            records = prepare_sdk.apply_sdk_patches(
                sdk,
                manifest,
                previous,
                patch_dir=patch_dir,
                only_ruma=False,
                allow_missing_crypto_patch=False,
                skip_integration_tests_patch=False,
                require_pinned_checksums=True,
            )
        self.assertEqual(records["matrix-sdk-crypto"]["sha256"], manifest["sdk_patches"][0]["sha256"])

        with mock.patch.object(prepare_sdk, "run_cmd", return_value=mock.Mock(returncode=1)):
            with self.assertRaisesRegex(prepare_sdk.HelperError, "not applied"):
                prepare_sdk.apply_sdk_patches(
                    sdk,
                    manifest,
                    previous,
                    patch_dir=patch_dir,
                    only_ruma=False,
                    allow_missing_crypto_patch=False,
                    skip_integration_tests_patch=False,
                    require_pinned_checksums=True,
                )


# --- Synthetic fixture helpers ---


def run_main(argv: list[str]) -> tuple[int, str]:
    stdout_buf = io.StringIO()
    stderr_buf = io.StringIO()
    with redirect_stdout(stdout_buf), redirect_stderr(stderr_buf):
        rc = prepare_sdk.main(argv)
    return rc, stderr_buf.getvalue()


def run_workspace_cli(env: dict[str, object], *cmd_args: str) -> tuple[int, str]:
    return run_main(["--manifest", str(env["manifest_path"]), "--repo-root", str(env["repo"]), *cmd_args])


def make_git_mock_runner(
    env: dict[str, object],
    *,
    xtask_calls: list[list[str]] | None = None,
):
    real_run_cmd = prepare_sdk.run_cmd
    head_files: dict[str, str] = env["head_files"]  # type: ignore[assignment]
    commit = env["manifest"]["sdk"]["commit"]  # type: ignore[index]

    def runner(cmd: list[str], **kwargs: object) -> object:
        if "xtask" in cmd:
            if xtask_calls is not None:
                xtask_calls.append(cmd)
            return mock.Mock(returncode=0, stdout="", stderr="")
        if cmd[:3] == ["git", "rev-parse", "HEAD"]:
            return mock.Mock(returncode=0, stdout=commit + "\n", stderr="")
        if cmd[:2] == ["git", "status"]:
            return mock.Mock(
                returncode=0,
                stdout=(
                    " M Cargo.toml\n"
                    " M Cargo.lock\n"
                    " M crates/matrix-sdk-crypto/src/attachments.rs\n"
                    " M crates/matrix-sdk/tests/media.rs\n"
                    f"?? {prepare_sdk.STAMP_FILENAME}\n"
                ),
                stderr="",
            )
        if cmd[:2] == ["git", "show"] and cmd[2].startswith("HEAD:"):
            rel = cmd[2][len("HEAD:") :]
            content = head_files[rel]
            out = content.encode("utf-8") if kwargs.get("text") is False else content
            return mock.Mock(returncode=0, stdout=out, stderr=b"" if kwargs.get("text") is False else "")
        if cmd[:3] == ["git", "cat-file", "-e"] and cmd[3].startswith("HEAD:"):
            rel = cmd[3][len("HEAD:") :]
            return mock.Mock(returncode=0 if rel in head_files else 1, stdout="", stderr="")
        if cmd[:2] == ["git", "diff"]:
            return mock.Mock(returncode=0, stdout="synthetic-diff\n", stderr="")
        if cmd[:5] == ["rustup", "run", "stable", "cargo", "metadata"]:
            return mock.Mock(returncode=0, stdout="{}", stderr="")
        return real_run_cmd(cmd, **kwargs)

    return runner


def make_fake_sdk(sdk: pathlib.Path, *, cargo_toml: str | None = None) -> pathlib.Path:
    sdk.mkdir(parents=True, exist_ok=True)
    (sdk / "Cargo.toml").write_text(
        cargo_toml
        or (
            '[workspace]\nexclude = ["testing/data"]\n\n'
            "[patch.crates-io]\n"
            'async-compat = { git = "https://example.com/async-compat", rev = "abc" }\n'
        ),
        encoding="utf-8",
    )
    (sdk / "Cargo.lock").write_text("seed\n", encoding="utf-8")
    return sdk


def write_fake_xcframework(sdk_dir: pathlib.Path, slices: list[dict[str, str]]) -> None:
    xcf = sdk_dir / "bindings/apple/generated/MatrixSDKFFI.xcframework"
    xcf.mkdir(parents=True, exist_ok=True)
    plist = {
        "AvailableLibraries": [
            {
                "LibraryIdentifier": item["identifier"],
                "SupportedPlatform": item["platform"],
                **({"SupportedPlatformVariant": item["variant"]} if item.get("variant") else {}),
            }
            for item in slices
        ]
    }
    with (xcf / "Info.plist").open("wb") as handle:
        plistlib.dump(plist, handle)
    swift_dir = sdk_dir / "bindings/apple/generated/swift"
    swift_dir.mkdir(parents=True, exist_ok=True)
    (swift_dir / "matrix_sdk_ffi.swift").write_text("// synthetic\n", encoding="utf-8")
    (sdk_dir / "Package.swift").write_text("// synthetic\n", encoding="utf-8")


def write_synthetic_crate_archive(archive_path: pathlib.Path, prefix: str, files: dict[str, str]) -> str:
    archive_path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive_path, "w:gz") as tf:
        for rel, content in sorted(files.items()):
            raw = content.encode("utf-8")
            info = tarfile.TarInfo(name=f"{prefix}/{rel}")
            info.size = len(raw)
            info.mtime = 0
            tf.addfile(info, io.BytesIO(raw))
    return prepare_sdk.sha256_file(archive_path)


def make_synthetic_workspace(root: pathlib.Path, *, include_optional_patch: bool = False) -> dict[str, object]:
    """Create a self-contained synthetic repo, crate archive, real unified diffs, and valid SDK build."""
    repo = root / "repo"
    repo.mkdir(parents=True)
    (repo / "project.yml").write_text(
        "packages:\n  MatrixRustSDK:\n    path: matrix-rust-components-swift\n  Compound:\n    path: compound-ios\n",
        encoding="utf-8",
    )

    patch_dir = root / "patches"
    patch_dir.mkdir()
    cache_dir = root / "cache"
    cache_dir.mkdir()

    crate_prefix = "ruma-events-0.36.0"
    crate_files = {
        "Cargo.toml": (
            '[package]\nname = "ruma-events"\nversion = "0.36.0"\n\n'
            "[features]\n__criterion = []\n\n"
            "[[bench]]\nname = \"event_deserialize\"\nharness = false\n\n"
            "[dependencies.criterion]\nversion = \"0.8\"\noptional = true\n\n"
            "[dev-dependencies.trybuild]\nversion = \"1.0\"\n"
        ),
        "Cargo.lock": "# upstream-unpinned-lock\n",
        "src/lib.rs": "pub fn version() -> &'static str {\n    \"stock\"\n}\n",
        "tests/it/main.rs": "mod event;\nmod floe;\n",
    }
    archive_path = cache_dir / f"{crate_prefix}.crate"
    crate_sha = write_synthetic_crate_archive(archive_path, crate_prefix, crate_files)

    ruma_patch = (
        "diff --git a/src/lib.rs b/src/lib.rs\n"
        "--- a/src/lib.rs\n"
        "+++ b/src/lib.rs\n"
        "@@ -1,3 +1,3 @@\n"
        " pub fn version() -> &'static str {\n"
        '-    "stock"\n'
        '+    "floe-patched"\n'
        " }\n"
    )
    (patch_dir / "ruma-events.patch").write_text(ruma_patch, encoding="utf-8")
    ruma_patch_sha = prepare_sdk.sha256_file(patch_dir / "ruma-events.patch")

    head_cargo_toml = (
        '[workspace]\nexclude = ["testing/data"]\n\n'
        "[patch.crates-io]\n"
        'async-compat = { git = "https://example.com/async-compat", rev = "abc" }\n'
    )
    head_crypto_rs = (
        "// header line 1\n"
        "// header line 2\n"
        "// header line 3\n"
        "// header line 4\n"
        "// header line 5\n"
        "pub fn decrypt() -> &'static str {\n"
        '    "stock-v2"\n'
        "}\n"
    )
    patched_crypto_rs = head_crypto_rs.replace('"stock-v2"', '"floe-v1"')
    crypto_patch = (
        "diff --git a/crates/matrix-sdk-crypto/src/attachments.rs b/crates/matrix-sdk-crypto/src/attachments.rs\n"
        "--- a/crates/matrix-sdk-crypto/src/attachments.rs\n"
        "+++ b/crates/matrix-sdk-crypto/src/attachments.rs\n"
        "@@ -6,3 +6,3 @@\n"
        " pub fn decrypt() -> &'static str {\n"
        '-    "stock-v2"\n'
        '+    "floe-v1"\n'
        " }\n"
    )
    (patch_dir / "matrix-sdk-crypto.patch").write_text(crypto_patch, encoding="utf-8")
    crypto_patch_sha = prepare_sdk.sha256_file(patch_dir / "matrix-sdk-crypto.patch")

    head_opt_rs = "pub fn test_media() -> bool {\n    false\n}\n"
    patched_opt_rs = "pub fn test_media() -> bool {\n    true\n}\n"
    opt_patch = (
        "diff --git a/crates/matrix-sdk/tests/media.rs b/crates/matrix-sdk/tests/media.rs\n"
        "--- a/crates/matrix-sdk/tests/media.rs\n"
        "+++ b/crates/matrix-sdk/tests/media.rs\n"
        "@@ -1,3 +1,3 @@\n"
        " pub fn test_media() -> bool {\n"
        "-    false\n"
        "+    true\n"
        " }\n"
    )
    (patch_dir / "sdk-integration-tests.patch").write_text(opt_patch, encoding="utf-8")
    opt_patch_sha = prepare_sdk.sha256_file(patch_dir / "sdk-integration-tests.patch")

    pinned_lock = "# pinned-beeper-floe-lock\nversion = 4\n"
    (patch_dir / "Cargo.lock").write_text(pinned_lock, encoding="utf-8")
    pinned_lock_sha = prepare_sdk.sha256_file(patch_dir / "Cargo.lock")

    commit = "058d6ce64b4cfa815fc7e4074392243108f5e5a3"
    manifest = {
        "schema_version": 1,
        "components_version": "26.12.02",
        "sdk": {
            "repo_url": "https://example.com/matrix-rust-sdk.git",
            "commit": commit,
            "rust_version": "1.96",
            "upstream_cargo_lock_sha256": "a" * 64,
            "seed_cargo_lock_sha256": "b" * 64,
        },
        "lockfile": {
            "path": "Cargo.lock",
            "sha256": pinned_lock_sha,
        },
        "vendored_crates": [
            {
                "name": "ruma-events",
                "version": "0.36.0",
                "url": "https://example.com/ruma-events-0.36.0.crate",
                "crate_sha256": crate_sha,
                "vendor_relpath": f"vendor/{crate_prefix}",
                "patch": "ruma-events.patch",
                "patch_sha256": ruma_patch_sha,
            }
        ],
        "sdk_patches": [
            {
                "name": "matrix-sdk-crypto",
                "path": "matrix-sdk-crypto.patch",
                "required": True,
                "sha256": crypto_patch_sha,
            },
            {
                "name": "sdk-integration-tests",
                "path": "sdk-integration-tests.patch",
                "required": False,
                "sha256": opt_patch_sha,
            },
        ],
    }
    manifest_path = patch_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    sdk = make_fake_sdk(repo / ".sdk-build/matrix-rust-sdk", cargo_toml=head_cargo_toml)
    (sdk / "Cargo.lock").write_text(pinned_lock, encoding="utf-8")
    crypto_path = sdk / "crates/matrix-sdk-crypto/src/attachments.rs"
    crypto_path.parent.mkdir(parents=True, exist_ok=True)
    crypto_path.write_text(patched_crypto_rs, encoding="utf-8")
    opt_path = sdk / "crates/matrix-sdk/tests/media.rs"
    opt_path.parent.mkdir(parents=True, exist_ok=True)
    opt_path.write_text(patched_opt_rs if include_optional_patch else head_opt_rs, encoding="utf-8")

    vendor_record = prepare_sdk.prepare_vendored_crate(
        sdk,
        manifest["vendored_crates"][0],
        None,
        patch_dir=patch_dir,
        explicit_archive=None,
        cache_dir=cache_dir,
        offline=True,
    )
    write_fake_xcframework(
        sdk,
        [{"identifier": "ios-arm64-simulator", "platform": "ios", "variant": "simulator"}],
    )

    sdk_patches: dict[str, object] = {
        "matrix-sdk-crypto": {
            "path": "matrix-sdk-crypto.patch",
            "sha256": crypto_patch_sha,
            "required": True,
            "touched_paths": ["crates/matrix-sdk-crypto/src/attachments.rs"],
        }
    }
    if include_optional_patch:
        sdk_patches["sdk-integration-tests"] = {
            "path": "sdk-integration-tests.patch",
            "sha256": opt_patch_sha,
            "required": False,
            "touched_paths": ["crates/matrix-sdk/tests/media.rs"],
        }

    valid_stamp: dict[str, object] = {
        "schema_version": 1,
        "components_version": "26.12.02",
        "sdk_commit": commit,
        "vendored_crates": {"ruma-events": vendor_record},
        "sdk_patches": sdk_patches,
        "lockfile": {
            "tracked_sha256": pinned_lock_sha,
            "applied_sha256": pinned_lock_sha,
            "locked_verified": True,
        },
    }
    prepare_sdk.write_stamp(sdk, valid_stamp)
    valid_stamp["last_build"] = {
        "profile": "reldbg",
        "targets": ["aarch64-apple-ios-sim"],
        "slices": [{"identifier": "ios-arm64-simulator", "platform": "ios", "variant": "simulator"}],
        "inputs_sha256": prepare_sdk.build_inputs_fingerprint(sdk, manifest),
        "artifacts_sha256": prepare_sdk.build_artifacts_fingerprint(sdk),
    }
    (sdk / prepare_sdk.STAMP_FILENAME).unlink()

    return {
        "repo": repo,
        "sdk": sdk,
        "patch_dir": patch_dir,
        "cache_dir": cache_dir,
        "manifest": manifest,
        "manifest_path": manifest_path,
        "valid_stamp": valid_stamp,
        "expected_tree_sha": vendor_record["tree_sha256"],
        "head_files": {
            "Cargo.toml": head_cargo_toml,
            "crates/matrix-sdk-crypto/src/attachments.rs": head_crypto_rs,
            "crates/matrix-sdk/tests/media.rs": head_opt_rs,
        },
    }


if __name__ == "__main__":
    unittest.main()
