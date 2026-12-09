# ClassSync v0.3.28

- Update Flutter client dependencies (`flutter_riverpod` 3.4.3, `cupertino_icons` 2.0.0, `firebase_messaging` 16.7.1).
- Update relay development dependencies (`vitest` 5.1.2, `vite` 8.4.1, `@types/node` 26.6.11) and override `ws >= 8.23.0` (`GHSA-37g9-w4hg-h9qr`).
- Pin Flutter `3.44.9` in CI and update GitHub Actions (`upload-artifact`, `download-artifact`, `setup-node`, `pnpm/action-setup`, `setup-java`).

Windows artifacts are unsigned because a publisher certificate is not configured. Android uses the existing release signing identity.
