#!/usr/bin/env python3
"""
Syncs the shared LaundryExpress POS UI bundle (jblaundry.html), version numbers,
and Apple App Store / Home Screen PNG AppIcon asset catalog into ios_app/.
"""

from __future__ import annotations
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "local_cloud_server"))
import server  # noqa: E402


def main() -> None:
    ios_root = ROOT / "ios_app" / "LaundryExpressPOS"
    res_dir = ios_root / "Resources"
    res_dir.mkdir(parents=True, exist_ok=True)

    # 1. Sync latest POS UI HTML into iOS bundle Resources
    src_html = ROOT / "android_apk_build" / "assets" / "jblaundry.html"
    dst_html = res_dir / "jblaundry.html"
    shutil.copyfile(src_html, dst_html)

    # 2. Sync versionCode & versionName from app_release.json into Info.plist & project.yml
    rel_file = ROOT / "app_release.json"
    v_code = 16
    v_name = "1.0.16"
    if rel_file.exists():
        rel = json.loads(rel_file.read_text(encoding="utf-8"))
        v_code = int(rel.get("version_code") or 16)
        v_name = str(rel.get("version_name") or f"1.0.{v_code}")

    plist_path = ios_root / "Info.plist"
    if plist_path.exists():
        plist_txt = plist_path.read_text(encoding="utf-8")
        plist_txt = re.sub(
            r"(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)",
            rf"\g<1>{v_name}\2",
            plist_txt,
        )
        plist_txt = re.sub(
            r"(<key>CFBundleVersion</key>\s*<string>)[^<]*(</string>)",
            rf"\g<1>{v_code}\2",
            plist_txt,
        )
        plist_path.write_text(plist_txt, encoding="utf-8")

    proj_yml = ROOT / "ios_app" / "project.yml"
    if proj_yml.exists():
        yml_txt = proj_yml.read_text(encoding="utf-8")
        yml_txt = re.sub(r'MARKETING_VERSION:\s*"[^"]*"', f'MARKETING_VERSION: "{v_name}"', yml_txt)
        yml_txt = re.sub(r'CURRENT_PROJECT_VERSION:\s*"[^"]*"', f'CURRENT_PROJECT_VERSION: "{v_code}"', yml_txt)
        proj_yml.write_text(yml_txt, encoding="utf-8")

    pbxproj = ROOT / "ios_app" / "LaundryExpressPOS.xcodeproj" / "project.pbxproj"
    if pbxproj.exists():
        pbx_txt = pbxproj.read_text(encoding="utf-8")
        pbx_txt = re.sub(r"MARKETING_VERSION\s*=\s*[^;]+;", f"MARKETING_VERSION = {v_name};", pbx_txt)
        pbx_txt = re.sub(r"CURRENT_PROJECT_VERSION\s*=\s*[^;]+;", f"CURRENT_PROJECT_VERSION = {v_code};", pbx_txt)
        pbxproj.write_text(pbx_txt, encoding="utf-8")

    # 3. Generate Apple Assets.xcassets/AppIcon.appiconset PNGs (opaque 24-bit RGB)
    xcassets = ios_root / "Assets.xcassets"
    xcassets.mkdir(parents=True, exist_ok=True)
    (xcassets / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2),
        encoding="utf-8",
    )

    appicon = xcassets / "AppIcon.appiconset"
    appicon.mkdir(parents=True, exist_ok=True)

    icon_specs = [
        ("icon-120.png", 120, "iphone", "2x", "60x60"),
        ("icon-180.png", 180, "iphone", "3x", "60x60"),
        ("icon-152.png", 152, "ipad", "2x", "76x76"),
        ("icon-167.png", 167, "ipad", "2x", "83.5x83.5"),
        ("icon-1024.png", 1024, "ios-marketing", "1x", "1024x1024"),
    ]
    images_meta = []
    for fname, px, idiom, scale, pt_size in icon_specs:
        png_data = server.generate_app_icon_png(px)
        (appicon / fname).write_bytes(png_data)
        images_meta.append({
            "filename": fname,
            "idiom": idiom,
            "scale": scale,
            "size": pt_size,
        })

    (appicon / "Contents.json").write_text(
        json.dumps({"images": images_meta, "info": {"author": "xcode", "version": 1}}, indent=2),
        encoding="utf-8",
    )
    print(f"[OK] Synced iOS app bundle (v{v_name} / build {v_code}) & generated {len(icon_specs)} AppIcon PNGs.")


if __name__ == "__main__":
    main()
