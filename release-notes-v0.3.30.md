# ClassSync v0.3.30

- Add iOS SideStore builds (IPA packaging, WidgetKit timetable extension, and AltStore/SideStore source generation) plus timetable and Recordings improvements.
- Upgrade Flutter CI/release toolchain to `stable` (`material_ui` 1.13.0, `go_router` 18.1.1, `tray_manager` 0.9.2, `launch_at_startup` 0.6.0, `file_picker` 13.6.1, `package_info_plus` 10.2.2, Gradle 9.3.1 / AGP 9.1.1).
- Include all dependency and workflow updates from v0.3.28 (`flutter_riverpod` 3.4.3, `cupertino_icons` 2.0.0, `firebase_messaging` 16.7.1, `vitest` 5.1.2, `vite` 8.4.1, `@types/node` 26.6.11, `ws >= 8.23.0`).

Windows artifacts are unsigned because a publisher certificate is not configured. Android uses the existing release signing identity.
