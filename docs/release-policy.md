# Release channels and integrity

The roadmap ([#118](https://github.com/hugo2006alm/classsync/issues/118),
[#129](https://github.com/hugo2006alm/classsync/issues/129),
[#132](https://github.com/hugo2006alm/classsync/issues/132)) distinguishes
personal/preview distribution from formal stable publication.

| Ref | Channel | Publication |
| --- | --- | --- |
| A branch (manual workflow run) | Validation | Build artifacts only; never publish from a branch |
| Numeric `v0.x.y` matching pubspec | Preview | Existing GitHub Release/SideStore update channel remains available |
| Numeric `v1.x.y` or later | Stable | **Held** pending the reviewed v1.0 acceptance and release-promotion change |

Only canonical three-component numeric versions with a positive app build number are
supported by the current updater/SideStore source generator. Pre-release suffixes
are not silently published into the current update channel. GitHub's existing
`latest` behavior for pre-v1 numeric releases is preserved. The stable publishing
hold is explicit in the repository policy: an environment variable or successful
unit test cannot clear it.

The legacy Windows-only `tool/release-local.ps1 -Publish` path uses the same
product gate, deriving its prospective tag from the actual checked-out app
version before any signing/build/tag work. It remains a pre-v1 preview path
for Android/Windows artifacts, not a way to claim stable or full iOS
acceptance. Python 3 is required for its publication preflight.

## Build and signature checks

- **Windows:** preview or branch validation may be unsigned when both
  `WINDOWS_CERTIFICATE_BASE64` and `WINDOWS_CERTIFICATE_PASSWORD` are absent.
  Partial configuration always fails. A stable-tag build requires both. If
  configured, the application and installer must each pass signing and
  [SignTool Authenticode verification](https://learn.microsoft.com/en-us/windows/win32/seccrypto/using-signtool-to-verify-a-file-signature);
  any nonzero exit is a failure, including warnings. Only a version-matching,
  nonempty installer is accepted. A signed installer does not by itself prove
  upgrade compatibility or a supported hardware trust chain.
- **Android:** the existing release build requires Android keystore configuration
  and produces APK and AAB; both must be nonempty. The existing
  `tool/release-local.ps1` checks the APK certificate against the expected
  upgrade identity. Complete CI certificate compatibility and Android native
  upgrade validation remain separate #129 acceptance, including AAB.
- **iOS:** the existing package script verifies version, bundle identities,
  architecture, widget and ad-hoc signatures. Normal SideStore installation
  requires device provisioning/re-signing; a valid CI IPA is not a real-device
  signing or installation attestation. See [iOS preview setup](ios.md).

Provision required credentials only in the approved GitHub Actions secret store
or local documented secure signing process. Never commit keystores, certificates
containing private keys, passwords, or provisioning credentials. A preview
Windows build without credentials is intentionally unsigned and must be treated
as such.

Before publishing even a preview, the workflow requires the exact Android APK,
AAB, versioned Windows installer and iOS IPA; only the existing optional
`ClassSync-iOS.ipa.sha256` artifact is allowed in addition, and its digest must
match the IPA. Unexpected files (including stale installers and hidden entries),
directories and symlinks are refused. Windows uploads the one validated installer
path, not a directory wildcard. The existing SideStore source generator,
SHA-256 checksum list, and provenance attestation remain required. The allowlist
is rechecked before checksum generation and before attestation/publication;
the final list must contain exactly the expected artifact names with matching
digests. An existing checksum file is refused before checksum generation.
Checksum and artifact provenance validation do not replace signature or upgrade
validation. Preserve the previous working build and local recovery/backup path
when testing upgrades.

## Stable promotion and dry runs

Run the policy unit tests without keys or build infrastructure:

```sh
python3 -m unittest discover -s tool/tests -p test_release_policy.py -v
```

These synthetic tests exercise channel classification, missing/partial signing
configuration, stable refusal, asset completeness, and output redaction. They
are not a native signing or release dry run. Existing CI and branch workflow
runs can produce validation artifacts without publishing; actual platform
signing, checksum/provenance and in-place upgrade checks must be verified
separately on a controlled candidate. A fully signed stable promotion still
requires #132 acceptance, applicable native/platform and public readiness
checks, an agreed supported distribution channel, and maintainer authorization.
Only a reviewed change after those gates may remove the current stable hold.
