import hashlib
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

# Import the repository's pure policy without external dependencies.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from release_policy import (  # noqa: E402
    PolicyError,
    app_version,
    assert_publishable,
    release_policy,
    verify_required_assets,
    windows_signing_available,
)


class ReleasePolicyTest(unittest.TestCase):
    def test_numeric_pre_v1_release_preserves_existing_preview_publication(self):
        version = app_version("name: classsync\nversion: 0.4.5+49 # fixture\n")
        policy = release_policy("refs/tags/v0.4.5", version)
        self.assertEqual(policy.channel, "preview")
        assert_publishable(policy)
        self.assertFalse(
            windows_signing_available(
                policy, certificate_present=False, password_present=False
            )
        )

    def test_stable_unsigned_is_rejected(self):
        policy = release_policy("refs/tags/v1.0.0", "1.0.0")
        self.assertEqual(policy.channel, "stable")
        with self.assertRaisesRegex(PolicyError, "require Windows signing"):
            windows_signing_available(
                policy, certificate_present=False, password_present=False
            )
        self.assertTrue(
            windows_signing_available(
                policy, certificate_present=True, password_present=True
            )
        )

    def test_stable_publication_held_even_if_signing_configuration_present(self):
        for version in ("1.0.0", "1.2.3", "2.0.0"):
            policy = release_policy(f"refs/tags/v{version}", version)
            self.assertTrue(
                windows_signing_available(
                    policy, certificate_present=True, password_present=True
                )
            )
            with self.assertRaisesRegex(PolicyError, "#132"):
                assert_publishable(policy)

    def test_partial_signing_is_never_treated_as_unsigned_preview(self):
        for ref, version in (
            ("refs/tags/v0.4.5", "0.4.5"),
            ("refs/tags/v1.0.0", "1.0.0"),
            ("refs/heads/main", "0.4.5"),
        ):
            policy = release_policy(ref, version)
            for certificate, password in ((True, False), (False, True)):
                with self.assertRaisesRegex(PolicyError, "incomplete"):
                    windows_signing_available(
                        policy,
                        certificate_present=certificate,
                        password_present=password,
                    )

    def test_branch_validation_is_never_publishable(self):
        policy = release_policy("refs/heads/main", "1.0.0")
        self.assertEqual(policy.channel, "validation")
        self.assertFalse(
            windows_signing_available(
                policy, certificate_present=False, password_present=False
            )
        )
        with self.assertRaisesRegex(PolicyError, "cannot publish"):
            assert_publishable(policy)

    def test_tag_mismatch_and_unsupported_tags_fail_closed(self):
        for ref in (
            "refs/tags/v0.4.4",
            "refs/tags/v1.0.0",
            "refs/tags/v0.4.5-rc.1",
            "refs/tags/0.4.5",
            "refs/tags/v00.4.5",
            "refs/pull/42/merge",
            "",
        ):
            with self.subTest(ref=ref), self.assertRaises(PolicyError):
                release_policy(ref, "0.4.5")

    def test_pubspec_version_must_be_unambiguous_and_supported(self):
        for text in (
            "",
            "version: 0.4.5\n",
            "version: 0.4.5+0\n",
            "version: 0.4.5-rc.1+49\n",
            "version: 0.4.5+49 stray\n",
            "version:\n0.4.5+49\n",
            "version: 0.4.5+49\nversion: 0.4.6+50\n",
        ):
            with self.subTest(text=text), self.assertRaises(PolicyError):
                app_version(text)

    def test_complete_required_artifacts_and_existing_checksum_guard(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(b"synthetic fixture only")
            verify_required_assets(path, policy)
            (path / "SHA256SUMS.txt").write_text("stale checksum fixture")
            with self.assertRaisesRegex(PolicyError, "existing release checksum"):
                verify_required_assets(path, policy)

    def test_missing_empty_wrong_version_installer_are_refused(self):
        policy = release_policy("refs/tags/v1.0.0", "1.0.0")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-iOS.ipa",
                "ClassSync-Setup-0.4.5.exe",
            ):
                (path / name).write_bytes(b"synthetic fixture only")
            with self.assertRaisesRegex(PolicyError, "Setup-1.0.0.exe"):
                verify_required_assets(path, policy)
            empty = path / "ClassSync-Setup-1.0.0.exe"
            empty.touch()
            with self.assertRaisesRegex(PolicyError, "missing or empty"):
                verify_required_assets(path, policy)
            empty.write_bytes(b"synthetic fixture only")
            with self.assertRaisesRegex(PolicyError, "Unexpected release artifact"):
                verify_required_assets(path, policy)
            (path / "ClassSync-Setup-0.4.5.exe").unlink()
            verify_required_assets(path, policy)

    def test_symlink_artifact_does_not_count_as_a_real_file(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            path = root / "release"
            path.mkdir()
            for name in (
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(b"fixture")
            real = root / "elsewhere"
            real.write_bytes(b"synthetic target")
            try:
                (path / "ClassSync-Android.apk").symlink_to(real)
            except (OSError, NotImplementedError):
                self.skipTest("Fixture environment does not support symlinks.")
            with self.assertRaisesRegex(PolicyError, "ClassSync-Android.apk"):
                verify_required_assets(path, policy)

    def test_cli_writes_only_boolean_no_signing_values(self):
        script = Path(__file__).resolve().parents[1] / "release_policy.py"
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fixture_tool = root / "tool"
            fixture_tool.mkdir()
            fixture = fixture_tool / script.name
            fixture.write_bytes(script.read_bytes())
            client = root / "apps" / "client"
            client.mkdir(parents=True)
            pubspec = client / "pubspec.yaml"
            output = root / "github-output"
            pubspec.write_text("version: 1.0.0+99\n")
            env = {
                "GITHUB_REF": "refs/tags/v1.0.0",
                "GITHUB_OUTPUT": str(output),
                "CERTIFICATE_BASE64": "synthetic-certificate-canary",
                "CERTIFICATE_PASSWORD": "synthetic-password-canary",
            }
            # Only synthetic variables, plus the minimal OS environment
            # required to run Python on Windows. Do not copy secret-bearing env.
            if os.name == "nt":
                env["SystemRoot"] = os.environ["SystemRoot"]
            result = subprocess.run(
                [sys.executable, str(fixture), "windows-signing"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(result.returncode, 0)
            self.assertEqual(output.read_text(), "available=true\n")
            self.assertNotIn("synthetic-", result.stdout + result.stderr)
            # Even fake complete signing configuration cannot promote stable.
            result = subprocess.run(
                [sys.executable, str(fixture), "assert-publishable"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("#132", result.stdout)
            self.assertNotIn("synthetic-", result.stdout + result.stderr)
            # Even a misleading preview Actions ref cannot change the
            # prospective tag of the direct local publication path.
            env["GITHUB_REF"] = "refs/tags/v0.4.5"
            result = subprocess.run(
                [sys.executable, str(fixture), "assert-local-publishable"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("#132", result.stdout)
            self.assertNotIn("synthetic-", result.stdout + result.stderr)
            pubspec.write_text("version: 0.4.5+49\n")
            result = subprocess.run(
                [sys.executable, str(fixture), "assert-local-publishable"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(result.returncode, 0)

    def test_existing_sidestore_preview_source_unchanged(self):
        # A synthetic ZIP structure, not an actual executable or signed IPA.
        generator = (
            Path(__file__).resolve().parents[2]
            / "apps/client/tool/generate_sidestore_source.py"
        )
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            release = root / "release"
            release.mkdir()
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
            ):
                (release / name).write_bytes(b"synthetic fixture only")
            ipa = release / "ClassSync-iOS.ipa"
            app = {
                "CFBundleIdentifier": "app.classsync.classsync",
                "CFBundleShortVersionString": "0.4.5",
                "CFBundleVersion": "49",
                "MinimumOSVersion": "15.0",
            }
            widget = {
                **app,
                "CFBundleIdentifier": "app.classsync.classsync.widgets",
                "NSExtension": {
                    "NSExtensionPointIdentifier": "com.apple.widgetkit-extension"
                },
            }
            app_path = "Payload/Runner.app"
            widget_path = f"{app_path}/PlugIns/ClassSyncWidget.appex"
            with ZipFile(ipa, "w") as archive:
                archive.writestr(f"{app_path}/Info.plist", plistlib.dumps(app))
                archive.writestr(f"{widget_path}/Info.plist", plistlib.dumps(widget))
                archive.writestr(f"{widget_path}/ClassSyncWidget", b"fixture only")
            assert_publishable(policy)
            verify_required_assets(release, policy)
            env = {"GITHUB_REF_NAME": "v0.4.5"}
            if os.name == "nt":
                env["SystemRoot"] = os.environ["SystemRoot"]
            result = subprocess.run(
                [sys.executable, str(generator)],
                cwd=root,
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            source = json.loads((release / "sidestore-source.json").read_text())
            version = source["apps"][0]["versions"][0]
            self.assertEqual(version["version"], "0.4.5")
            self.assertEqual(
                version["downloadURL"],
                "https://github.com/hugo2006alm/classsync/releases/download/v0.4.5/ClassSync-iOS.ipa",
            )
            self.assertEqual(version["size"], ipa.stat().st_size)
            self.assertEqual(
                source["apps"][0]["bundleIdentifier"], "app.classsync.classsync"
            )

    def test_unverified_extra_release_entries_are_refused(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(b"fixture")
            for name in ("UnverifiedExtra.exe", "ClassSync-Setup-0.4.4.exe", ".hidden"):
                extra = path / name
                extra.write_bytes(b"unverified fixture")
                try:
                    with self.subTest(extra=name), self.assertRaises(PolicyError):
                        verify_required_assets(path, policy)
                finally:
                    extra.unlink()
            extra = path / "unverified-directory"
            extra.mkdir()
            try:
                with self.assertRaises(PolicyError):
                    verify_required_assets(path, policy)
            finally:
                extra.rmdir()
            extra = path / "unverified-link"
            try:
                extra.symlink_to(path / "ClassSync-iOS.ipa")
            except (OSError, NotImplementedError):
                return  # Other extra-entry assertions already executed.
            try:
                with self.assertRaises(PolicyError):
                    verify_required_assets(path, policy)
            finally:
                extra.unlink()

    def test_optional_ios_checksum_must_match_expected_ipa(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(b"fixture")
            ipa = path / "ClassSync-iOS.ipa"
            digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
            checksum = path / "ClassSync-iOS.ipa.sha256"
            checksum.write_text(f"{digest}  ClassSync-iOS.ipa\n")
            verify_required_assets(path, policy)
            checksum.write_text(f"{'0' * 64}  ClassSync-iOS.ipa\n")
            with self.assertRaises(PolicyError):
                verify_required_assets(path, policy)

    def test_prepared_and_final_allowlist_and_checksum_stages(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(name.encode())
            ipa = path / "ClassSync-iOS.ipa"
            digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
            (path / "ClassSync-iOS.ipa.sha256").write_text(
                f"{digest}  ClassSync-iOS.ipa\n"
            )
            verify_required_assets(path, policy)
            with self.assertRaisesRegex(PolicyError, "sidestore-source.json"):
                verify_required_assets(path, policy, stage="prepared")
            (path / "sidestore-source.json").write_text('{"fixture":true}')
            with self.assertRaises(PolicyError):
                verify_required_assets(path, policy)
            verify_required_assets(path, policy, stage="prepared")
            extra = path / "side-effect-extra.exe"
            extra.write_bytes(b"unverified")
            with self.assertRaises(PolicyError):
                verify_required_assets(path, policy, stage="prepared")
            extra.unlink()
            sums = path / "SHA256SUMS.txt"
            lines = [
                f"{hashlib.sha256(asset.read_bytes()).hexdigest()}  {asset.name}"
                for asset in sorted(path.iterdir())
            ]
            sums.write_text("\n".join(lines) + "\n")
            verify_required_assets(path, policy, stage="complete")
            with self.assertRaises(PolicyError):
                verify_required_assets(path, policy, stage="prepared")
            # No extra content can pass the final pre-attestation allowlist.
            extra.write_bytes(b"unverified")
            with self.assertRaises(PolicyError):
                verify_required_assets(path, policy, stage="complete")
            extra.unlink()
            original = sums.read_text()
            sums.write_text("\n".join(lines[:-1]) + "\n")
            with self.assertRaisesRegex(PolicyError, "does not match the artifact set"):
                verify_required_assets(path, policy, stage="complete")
            sums.write_text(original + lines[0] + "\n")
            with self.assertRaisesRegex(PolicyError, "duplicated"):
                verify_required_assets(path, policy, stage="complete")
            sums.write_text(original)
            (path / "ClassSync-Android.aab").write_bytes(b"modified fixture")
            with self.assertRaisesRegex(PolicyError, "does not match an artifact"):
                verify_required_assets(path, policy, stage="complete")

    def test_optional_ios_checksum_wrong_filename_or_duplicate_is_refused(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in (
                "ClassSync-Android.apk",
                "ClassSync-Android.aab",
                "ClassSync-Setup-0.4.5.exe",
                "ClassSync-iOS.ipa",
            ):
                (path / name).write_bytes(b"fixture")
            digest = hashlib.sha256((path / "ClassSync-iOS.ipa").read_bytes()).hexdigest()
            checksum = path / "ClassSync-iOS.ipa.sha256"
            for body in (
                f"{digest}  another.ipa\n",
                f"{digest}  ClassSync-iOS.ipa\n{digest}  ClassSync-iOS.ipa\n",
                "A" * 4097,
            ):
                checksum.write_text(body)
                with self.assertRaises(PolicyError):
                    verify_required_assets(path, policy)
            checksum.unlink()
            try:
                checksum.symlink_to(path / "ClassSync-iOS.ipa")
            except (OSError, NotImplementedError):
                return  # Other optional-checksum assertions already executed.
            with self.assertRaisesRegex(PolicyError, "Optional iOS checksum artifact is invalid"):
                verify_required_assets(path, policy)

    def test_each_platform_artifact_is_required(self):
        policy = release_policy("refs/tags/v0.4.5", "0.4.5")
        names = (
            "ClassSync-Android.apk",
            "ClassSync-Android.aab",
            "ClassSync-Setup-0.4.5.exe",
            "ClassSync-iOS.ipa",
        )
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            for name in names:
                (path / name).write_bytes(b"fixture")
            for name in names:
                asset = path / name
                asset.unlink()
                with self.subTest(asset=name), self.assertRaises(PolicyError):
                    verify_required_assets(path, policy)
                asset.write_bytes(b"fixture")
            verify_required_assets(path, policy)


if __name__ == "__main__":
    unittest.main()
