#!/usr/bin/env python3
"""Generate a SideStore source from the IPA selected by the release workflow."""

import json
import os
import plistlib
import re
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZipFile

repo = "hugo2006alm/classsync"
tag = os.environ["GITHUB_REF_NAME"]
if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
    raise SystemExit("Expected a stable ClassSync release tag")

release = Path("release")
ipa = release / "ClassSync-iOS.ipa"
size = ipa.stat().st_size
app_path = "Payload/Runner.app"
widget_path = f"{app_path}/PlugIns/ClassSyncWidget.appex"
with ZipFile(ipa) as archive:
    app = plistlib.loads(archive.read(f"{app_path}/Info.plist"))
    try:
        widget = plistlib.loads(archive.read(f"{widget_path}/Info.plist"))
        archive.getinfo(f"{widget_path}/ClassSyncWidget")
    except KeyError:
        raise SystemExit("ClassSync IPA is missing the timetable widget") from None

if (
    app["CFBundleIdentifier"] != "app.classsync.classsync"
    or widget["CFBundleIdentifier"] != "app.classsync.classsync.widgets"
    or app["CFBundleShortVersionString"] != tag[1:]
    or widget["CFBundleShortVersionString"] != tag[1:]
    or widget["CFBundleVersion"] != app["CFBundleVersion"]
    or widget["NSExtension"]["NSExtensionPointIdentifier"] != "com.apple.widgetkit-extension"
):
    raise SystemExit("ClassSync IPA must contain the WidgetKit build for this release")

privacy = {
    key: description
    for bundle in (app, widget)
    for key, description in bundle.items()
    if "UsageDescription" in key
}

website = f"https://github.com/{repo}"
icon = f"https://raw.githubusercontent.com/{repo}/{tag}/apps/client/assets/classsync_icon.png"
description = "Local-first university manager and lecture automation."
source = {
    "name": "ClassSync",
    "subtitle": description,
    "iconURL": icon,
    "website": website,
    "apps": [
        {
            "name": "ClassSync",
            "bundleIdentifier": "app.classsync.classsync",
            "developerName": "ClassSync",
            "localizedDescription": description,
            "iconURL": icon,
            "versions": [
                {
                    "version": tag[1:],
                    "date": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                    "localizedDescription": f"Release notes: {website}/releases/tag/{tag}",
                    "downloadURL": f"{website}/releases/download/{tag}/{ipa.name}",
                    "size": size,
                    "minOSVersion": app["MinimumOSVersion"],
                }
            ],
            "appPermissions": {
                "entitlements": ["com.apple.security.application-groups"],
                "privacy": privacy,
            },
        }
    ],
    "news": [],
}
(release / "sidestore-source.json").write_text(
    json.dumps(source, indent=2) + "\n", encoding="utf-8"
)
