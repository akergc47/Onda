#!/usr/bin/env python3
"""Genera altstore-source.json para instalar y actualizar Onda desde AltStore / SideStore."""
import datetime, json, os, sys

repo, branch, version, build, ipa, notes = sys.argv[1:7]
source = {
    "name": "Onda",
    "identifier": f"io.github.{repo.replace('/', '.').lower()}.onda",
    "subtitle": "Tu música, guardada en tu iPhone",
    "website": f"https://github.com/{repo}",
    "apps": [{
        "name": "Onda",
        "bundleIdentifier": "com.onda.musica",
        "developerName": repo.split("/")[0],
        "subtitle": "Reproductor de música sin conexión",
        "localizedDescription": "Agrega tu música desde Archivos, enlaces directos o la app Música y escúchala sin internet.",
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
            "entitlements": [],
            "privacy": {
                "NSAppleMusicUsageDescription": "Muestra las canciones de tu app Música.",
                "NSLocalNetworkUsageDescription": "Descarga canciones de tu servidor en casa.",
            },
        },
    }],
    "news": [],
}
with open("altstore-source.json", "w") as f:
    json.dump(source, f, indent=2, ensure_ascii=False)
