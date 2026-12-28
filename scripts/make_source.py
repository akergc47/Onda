#!/usr/bin/env python3
"""Genera altstore-source.json para instalar y actualizar Onda desde AltStore / SideStore."""
import datetime, json, os, sys

repo, branch, version, build, ipa, notes = sys.argv[1:7]
source = {
    "name": "Onda",
    "identifier": f"io.github.{repo.replace('/', '.').lower()}.onda",
    "subtitle": "Tu música de Telegram",
    "website": f"https://github.com/{repo}",
    "apps": [{
        "name": "Onda",
        "bundleIdentifier": "com.onda.musica",
        "developerName": repo.split("/")[0],
        "subtitle": "Reproductor de música sin conexión",
        "localizedDescription": "Tu música de Telegram en el iPhone.",
        "iconURL": f"https://raw.githubusercontent.com/{repo}/{branch}/Onda/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
        "tintColor": "FA2D48",
        "category": "entertainment",
        "versions": [{
            "version": version,
            "buildVersion": build,
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": notes or f"Compilación {build}",
            "downloadURL": f"https://github.com/{repo}/releases/download/build-{build}/Onda.ipa",
            "size": os.path.getsize(ipa),
            "minOSVersion": "17.0",
        }],
        "appPermissions": {
            "entitlements": ["com.apple.security.application-groups"],
            "privacy": {
                "NSLocalNetworkUsageDescription": "Se conecta a tu computadora en tu red Wi-Fi para vincularla.",
                "NSCameraUsageDescription": "Lee el código QR para vincular tu computadora o Android.",
            },
        },
    }],
    "news": [],
}
with open("altstore-source.json", "w") as f:
    json.dump(source, f, indent=2, ensure_ascii=False)
