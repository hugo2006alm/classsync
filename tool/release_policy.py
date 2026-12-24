#!/usr/bin/env python3
"""Fail-closed release metadata and artifact policy.

No signing or publishing is performed here. The CI runner still owns actual
build/signature verification and the explicitly gated publishing step.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
from dataclasses import dataclass
from pathlib import Path


_VERSION = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
_REPOSITORY = Path(__file__).resolve().parents[1]


class PolicyError(ValueError):
    """Fixed, non-sensitive release gate failure."""


@dataclass(frozen=True)
class ReleasePolicy:
    channel: str
    version: str


def app_version(pubspec: str) -> str:
    lines = re.findall(r"^version:[ \t]*([^\r\n]*)", pubspec, re.MULTILINE)
    if len(lines) != 1:
        raise PolicyError("Expected one app version in pubspec.yaml.")
    match = re.fullmatch(
        rf"({_VERSION})\+([1-9][0-9]*)(?:[ \t]+#[^\r\n]*)?[ \t]*",
        lines[0],
    )
    if not match:
        raise PolicyError(
            "Expected a supported numeric app version and positive build number."
        )
    return match.group(1)


def release_policy(ref: str, version: str) -> ReleasePolicy:
    if re.fullmatch(_VERSION, version) is None:
        raise PolicyError("Unsupported numeric app release version.")
    if ref.startswith("refs/heads/") and len(ref) > len("refs/heads/"):
        return ReleasePolicy("validation", version)
    tag = re.fullmatch(rf"refs/tags/v({_VERSION})", ref)
    if tag is None:
        raise PolicyError("Expected a supported numeric ClassSync tag or branch.")
    if tag.group(1) != version:
        raise PolicyError("Release tag does not match the app version.")
    major = int(version.split(".", 1)[0])
    return ReleasePolicy("stable" if major >= 1 else "preview", version)


def windows_signing_available(
    policy: ReleasePolicy, *, certificate_present: bool, password_present: bool
) -> bool:
    if policy.channel not in {"validation", "preview", "stable"}:
        raise PolicyError("Unsupported release channel.")
    if certificate_present != password_present:
        raise PolicyError("Windows signing configuration is incomplete.")
    if policy.channel == "stable" and not certificate_present:
        raise PolicyError("Stable releases require Windows signing configuration.")
    return certificate_present


def assert_publishable(policy: ReleasePolicy) -> None:
    if policy.channel == "validation":
        raise PolicyError("A branch validation build cannot publish a release.")
    if policy.channel == "stable":
        # Explicit fail-closed product gate. Removing this hold requires a
        # reviewed promotion change after roadmap #132 acceptance, applicable
        # signature/install/upgrade and physical-device evidence. There is no
        # environment flag or workflow input that bypasses it.
        raise PolicyError(
            "Stable publishing is held until ClassSync #132 product acceptance "
            "and reviewed release promotion."
        )
    if policy.channel != "preview":
        raise PolicyError("Unsupported release channel.")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _read_checksums(path: Path) -> dict[str, str]:
    if path.stat().st_size > 4096:
        raise PolicyError("Release checksum list is too large.")
    try:
        text = path.read_text(encoding="ascii")
    except UnicodeError as error:
        raise PolicyError("Release checksum list is invalid.") from error
    checksums: dict[str, str] = {}
    for line in text.splitlines():
        match = re.fullmatch(r"([0-9a-fA-F]{64})[ 	]+\*?([A-Za-z0-9._-]+)", line)
        if match is None or match.group(2) in checksums:
            raise PolicyError("Release checksum list is invalid or duplicated.")
        checksums[match.group(2)] = match.group(1).lower()
    return checksums


def verify_required_assets(
    directory: Path, policy: ReleasePolicy, *, stage: str = "downloaded"
) -> None:
    if stage not in {"downloaded", "prepared", "complete"}:
        raise PolicyError("Unsupported release artifact verification stage.")
    if directory.is_symlink() or not directory.is_dir():
        raise PolicyError("Release artifact directory is missing or invalid.")
    required = {
        "ClassSync-Android.apk",
        "ClassSync-Android.aab",
        f"ClassSync-Setup-{policy.version}.exe",
        "ClassSync-iOS.ipa",
    }
    optional = {"ClassSync-iOS.ipa.sha256"}
    if stage in {"prepared", "complete"}:
        required.add("sidestore-source.json")
    if stage == "complete":
        required.add("SHA256SUMS.txt")

    # Reject every unexpected entry rather than blessing it in a subsequent
    # glob for checksums, provenance and publication. Enumeration includes
    # hidden entries and symlinks; never echo an untrusted unexpected name.
    entries = {entry.name: entry for entry in directory.iterdir()}
    if stage != "complete" and "SHA256SUMS.txt" in entries:
        raise PolicyError("Refusing to overwrite an existing release checksum list.")
    # Check required artifacts before extras so missing platform filenames
    # remain actionable even if the directory also contains an older version.
    for name in sorted(required):
        asset = entries.get(name)
        if (
            asset is None
            or asset.is_symlink()
            or not asset.is_file()
            or asset.stat().st_size <= 0
        ):
            raise PolicyError(f"Required release artifact is missing or empty: {name}.")
    if entries.keys() - (required | optional):
        raise PolicyError("Unexpected release artifact entry; refusing publication.")
    for name in optional & entries.keys():
        asset = entries[name]
        if asset.is_symlink() or not asset.is_file() or asset.stat().st_size <= 0:
            raise PolicyError("Optional iOS checksum artifact is invalid.")
        checksums = _read_checksums(asset)
        if checksums != {"ClassSync-iOS.ipa": _sha256(entries["ClassSync-iOS.ipa"])}:
            raise PolicyError("Optional iOS checksum does not match the IPA.")

    if stage == "complete":
        checksums = _read_checksums(entries["SHA256SUMS.txt"])
        expected_names = entries.keys() - {"SHA256SUMS.txt"}
        if checksums.keys() != expected_names:
            raise PolicyError("Release checksum list does not match the artifact set.")
        if any(checksums[name] != _sha256(entries[name]) for name in expected_names):
            raise PolicyError("Release checksum does not match an artifact.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=(
            "validate",
            "windows-signing",
            "assert-publishable",
            "assert-local-publishable",
            "verify-assets",
        ),
    )
    parser.add_argument("--directory", type=Path, default=Path("release"))
    parser.add_argument(
        "--stage", choices=("downloaded", "prepared", "complete"), default="downloaded"
    )
    args = parser.parse_args()
    try:
        version = app_version(
            (_REPOSITORY / "apps/client/pubspec.yaml").read_text(encoding="utf-8")
        )
        # The existing local publishing script has no Actions ref. Derive
        # its prospective tag from the actual checked-out app version rather
        # than accepting an override that could label a stable build preview.
        ref = (
            f"refs/tags/v{version}"
            if args.command == "assert-local-publishable"
            else os.environ.get("GITHUB_REF", "")
        )
        policy = release_policy(ref, version)
        if args.command == "windows-signing":
            # Never include secret values in output or error messages.
            available = windows_signing_available(
                policy,
                certificate_present=bool(os.environ.get("CERTIFICATE_BASE64")),
                password_present=bool(os.environ.get("CERTIFICATE_PASSWORD")),
            )
            output_path = os.environ.get("GITHUB_OUTPUT")
            if not output_path:
                raise PolicyError("GitHub output path is required for signing policy.")
            with Path(output_path).open("a", encoding="utf-8") as output:
                output.write(f"available={str(available).lower()}\n")
        elif args.command in {"assert-publishable", "assert-local-publishable"}:
            assert_publishable(policy)
        elif args.command == "verify-assets":
            verify_required_assets(args.directory, policy, stage=args.stage)
        print(f"Release policy: {policy.channel} ({policy.version}).")
        return 0
    except PolicyError as error:
        # PolicyError messages are fixed or contain only expected artifact names.
        print(f"Release policy refused: {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
