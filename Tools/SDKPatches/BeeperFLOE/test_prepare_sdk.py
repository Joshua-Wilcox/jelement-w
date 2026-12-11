#!/usr/bin/env python3
"""Unit tests for Tools/SDKPatches/BeeperFLOE/prepare_sdk.py safety and verification logic."""

from __future__ import annotations

import json
import os
import pathlib
import plistlib
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import prepare_sdk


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


class PrepareSDKTests(unittest.TestCase):
    def setUp(self) -> None:
        prepare_sdk.DEFAULT_BUILD_DIR.mkdir(parents=True, exist_ok=True)
        self.tmp = pathlib.Path(tempfile.mkdtemp(prefix="prepare-sdk-test-", dir=prepare_sdk.DEFAULT_BUILD_DIR))
        self.manifest = prepare_sdk.load_manifest()

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def make_fake_sdk(self, *, cargo_toml: str | None = None) -> pathlib.Path:
        sdk = self.tmp / "sdk"
        sdk.mkdir(parents=True, exist_ok=True)
        (sdk / "Cargo.toml").write_text(
            cargo_toml
            or (
                '[workspace]\nexclude = ["testing/data"]\n\n'
                '[patch.crates-io]\n'
                'async-compat = { git = "https://example.com/async-compat", rev = "abc" }\n'
            ),
            encoding="utf-8",
        )
        (sdk / "Cargo.lock").write_text("seed\n", encoding="utf-8")
        return sdk

    def test_refuses_wrong_commit(self) -> None:
        sdk = self.make_fake_sdk()
        wrong_head = mock.Mock(returncode=0, stdout="deadbeef" * 5 + "\n", stderr="")
        with (
            mock.patch.object(prepare_sdk, "is_git_repo", return_value=True),
            mock.patch.object(prepare_sdk, "run_cmd", return_value=wrong_head),
        ):
            with self.assertRaises(prepare_sdk.HelperError) as ctx:
                prepare_sdk.verify_sdk_checkout_state(sdk, self.manifest, allow_updated_cargo_lock=False)
        self.assertIn("wrong commit", str(ctx.exception))

    def test_refuses_dirty_unprepared_checkout(self) -> None:
        sdk = self.make_fake_sdk()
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
        sdk = self.make_fake_sdk()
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
        sdk = self.make_fake_sdk()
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
        sdk = self.make_fake_sdk()
        crate_spec = self.manifest["vendored_crates"][0]

        prepare_sdk.ensure_cargo_toml_patch(sdk, crate_spec)
        first = (sdk / "Cargo.toml").read_text(encoding="utf-8")
        self.assertIn('exclude = ["testing/data", "vendor/ruma-events-0.36.0"]', first)
        self.assertIn('ruma-events = { path = "vendor/ruma-events-0.36.0" }', first)

        prepare_sdk.ensure_cargo_toml_patch(sdk, crate_spec)
        second = (sdk / "Cargo.toml").read_text(encoding="utf-8")
        self.assertEqual(first, second)

        conflict_sdk = self.make_fake_sdk(
            cargo_toml='[workspace]\nexclude = ["testing/data"]\n[patch.crates-io]\nruma-events = { path = "other" }\n'
        )
        with self.assertRaises(prepare_sdk.HelperError) as ctx:
            prepare_sdk.ensure_cargo_toml_patch(conflict_sdk, crate_spec)
        self.assertIn("Conflicting [patch.crates-io] entry", str(ctx.exception))

    def test_link_and_verify_fail_clearly_on_missing_or_unpatched_artifacts(self) -> None:
        repo = self.tmp / "repo"
        repo.mkdir()
        (repo / "project.yml").write_text(
            "packages:\n  MatrixRustSDK:\n    path: matrix-rust-components-swift\n  Compound:\n    path: compound-ios\n",
            encoding="utf-8",
        )
        patch_dir = repo / "patches"
        patch_dir.mkdir()
        shutil.copy2(prepare_sdk.PATCH_DIR / "ruma-events.patch", patch_dir / "ruma-events.patch")
        shutil.copy2(prepare_sdk.PATCH_DIR / "Cargo.lock", patch_dir / "Cargo.lock")
        (patch_dir / "matrix-sdk-crypto.patch").write_text("synthetic crypto patch\n", encoding="utf-8")
        crypto_sha = prepare_sdk.sha256_file(patch_dir / "matrix-sdk-crypto.patch")

        test_manifest = json.loads(json.dumps(self.manifest))
        test_manifest["sdk_patches"][0]["sha256"] = crypto_sha
        manifest_path = patch_dir / "manifest.json"
        manifest_path.write_text(json.dumps(test_manifest, indent=2), encoding="utf-8")

        # Missing symlink must fail clearly.
        rc = prepare_sdk.main(["--manifest", str(manifest_path), "--repo-root", str(repo), "verify"])
        self.assertEqual(rc, 1)

        # Create built SDK inside repo and link it using a relative symlink.
        sdk = repo / ".sdk-build/matrix-rust-sdk"
        sdk.mkdir(parents=True)
        (sdk / "Cargo.toml").write_text(
            '[workspace]\nexclude = ["testing/data", "vendor/ruma-events-0.36.0"]\n'
            '[patch.crates-io]\nruma-events = { path = "vendor/ruma-events-0.36.0" }\n',
            encoding="utf-8",
        )
        (sdk / "vendor/ruma-events-0.36.0").mkdir(parents=True)
        (sdk / "vendor/ruma-events-0.36.0/Cargo.toml").write_text('[package]\nname = "ruma-events"\n', encoding="utf-8")
        write_fake_xcframework(
            sdk,
            [{"identifier": "ios-arm64-simulator", "platform": "ios", "variant": "simulator"}],
        )

        link_path = prepare_sdk.link_sdk_package(repo, sdk)
        self.assertTrue(link_path.is_symlink())
        self.assertEqual(os.readlink(link_path), ".sdk-build/matrix-rust-sdk")

        # Missing stamp must still fail verify.
        rc = prepare_sdk.main(["--manifest", str(manifest_path), "--repo-root", str(repo), "verify"])
        self.assertEqual(rc, 1)

        # Preparing patches alone must not bless an older binary that is still on disk.
        ruma_spec = test_manifest["vendored_crates"][0]
        prepare_sdk.write_stamp(
            sdk,
            {
                "schema_version": 1,
                "components_version": "26.12.02",
                "sdk_commit": test_manifest["sdk"]["commit"],
                "vendored_crates": {
                    "ruma-events": {
                        "name": "ruma-events",
                        "version": ruma_spec["version"],
                        "crate_sha256": ruma_spec["crate_sha256"],
                        "vendor_relpath": ruma_spec["vendor_relpath"],
                        "patch": ruma_spec["patch"],
                        "patch_sha256": ruma_spec["patch_sha256"],
                    }
                },
                "sdk_patches": {
                    "matrix-sdk-crypto": {
                        "path": "matrix-sdk-crypto.patch",
                        "sha256": crypto_sha,
                        "required": True,
                        "touched_paths": [],
                    }
                },
            },
        )
        rc = prepare_sdk.main(
            ["--manifest", str(manifest_path), "--repo-root", str(repo), "verify", "--require-slice", "simulator"]
        )
        self.assertEqual(rc, 1)

        stamp = prepare_sdk.read_stamp(sdk)
        stamp["last_build"] = {
            "inputs_sha256": prepare_sdk.build_inputs_fingerprint(sdk, test_manifest),
            "artifacts_sha256": prepare_sdk.build_artifacts_fingerprint(sdk),
        }
        prepare_sdk.write_stamp(sdk, stamp)
        rc = prepare_sdk.main(
            ["--manifest", str(manifest_path), "--repo-root", str(repo), "verify", "--require-slice", "simulator"]
        )
        self.assertEqual(rc, 0)
        rc = prepare_sdk.main(
            ["--manifest", str(manifest_path), "--repo-root", str(repo), "verify", "--require-slice", "device"]
        )
        self.assertEqual(rc, 1)

        inputs = sdk / "Cargo.toml"
        original = inputs.read_text()
        inputs.write_text(original + "\n# changed after build\n")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "sources or patch inputs changed"):
            prepare_sdk.verify_built_inputs(sdk, test_manifest, stamp)
        inputs.write_text(original)

        artifact = sdk / "bindings/apple/generated/swift/matrix_sdk_ffi.swift"
        artifact.write_text("// replaced by a different SDK build\n")
        with self.assertRaisesRegex(prepare_sdk.HelperError, "build artifacts changed"):
            prepare_sdk.verify_built_inputs(sdk, test_manifest, stamp)

    def test_optional_sdk_integration_tests_patch_behavior(self) -> None:
        sdk = self.make_fake_sdk()
        patch_dir = self.tmp / "patches"
        patch_dir.mkdir()
        (patch_dir / "matrix-sdk-crypto.patch").write_text("--- a/a.rs\n+++ b/a.rs\n", encoding="utf-8")
        (patch_dir / "sdk-integration-tests.patch").write_text("--- a/t.rs\n+++ b/t.rs\n", encoding="utf-8")
        test_manifest = json.loads(json.dumps(self.manifest))
        for spec in test_manifest["sdk_patches"]:
            spec["sha256"] = prepare_sdk.sha256_file(patch_dir / spec["path"])

        applied_calls: list[list[str]] = []

        def fake_run(cmd: list[str], **kwargs: object) -> mock.Mock:
            applied_calls.append(cmd)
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
        sdk = self.make_fake_sdk()
        patch_dir = self.tmp / "updated-patches"
        patch_dir.mkdir()
        manifest = json.loads(json.dumps(self.manifest))
        for spec in manifest["sdk_patches"]:
            path = patch_dir / spec["path"]
            path.write_text("--- a/example.rs\n+++ b/example.rs\n")
            spec["sha256"] = prepare_sdk.sha256_file(path)
        previous = {"sdk_patches": {"matrix-sdk-crypto": {"sha256": "previous-patch"}}}

        with mock.patch.object(prepare_sdk, "run_cmd", return_value=mock.Mock(returncode=0)):
            records = prepare_sdk.apply_sdk_patches(sdk, manifest, previous, patch_dir=patch_dir,
                                                    only_ruma=False, allow_missing_crypto_patch=False,
                                                    skip_integration_tests_patch=False, require_pinned_checksums=True)
        self.assertEqual(records["matrix-sdk-crypto"]["sha256"], manifest["sdk_patches"][0]["sha256"])

        with mock.patch.object(prepare_sdk, "run_cmd", return_value=mock.Mock(returncode=1)):
            with self.assertRaisesRegex(prepare_sdk.HelperError, "not applied"):
                prepare_sdk.apply_sdk_patches(sdk, manifest, previous, patch_dir=patch_dir,
                                              only_ruma=False, allow_missing_crypto_patch=False,
                                              skip_integration_tests_patch=False, require_pinned_checksums=True)


if __name__ == "__main__":
    unittest.main()
