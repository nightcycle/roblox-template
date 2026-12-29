#!/usr/bin/env python3
"""Gets the files that come with Roblox Studio (its fonts, pictures, sky + player scripts) for a machine without it.

r-interface reads them from an install of Studio, + draws no text without the fonts. They're the packages that Studio's
own installer downloads, which takes no login. A folder that's filled already is left as it is.

usage: python3 scripts/cloud/studio-content.py <folder>
setup.sh runs it, tools.mjs has r-interface + r-object read <folder>/content.
"""

import hashlib
import io
import json
import os
import sys
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor

CLIENT = "https://clientsettingscdn.roblox.com/v2/client-version/WindowsStudio64"
CDN = "https://setup.rbxcdn.com"
# the packages, + the folder of an install that each is unpacked into
PACKAGES = {
    "content-avatar.zip": "content/avatar",
    "content-configs.zip": "content/configs",
    "content-fonts.zip": "content/fonts",
    "content-models.zip": "content/models",
    "content-sky.zip": "content/sky",
    "content-sounds.zip": "content/sounds",
    "content-textures2.zip": "content/textures",
    "content-textures3.zip": "PlatformContent/pc/textures",
    "content-terrain.zip": "PlatformContent/pc/terrain",
    "content-platform-fonts.zip": "PlatformContent/pc/fonts",
    "extracontent-luapackages.zip": "ExtraContent/LuaPackages",
    "extracontent-models.zip": "ExtraContent/models",
    "extracontent-scripts.zip": "ExtraContent/scripts",
    "extracontent-textures.zip": "ExtraContent/textures",
}


def download(url):
    with urllib.request.urlopen(url, timeout=120) as answer:
        return answer.read()


def unpack(data, folder):
    with zipfile.ZipFile(io.BytesIO(data)) as package:
        for entry in package.infolist():
            # they were zipped on windows: "\heads\head.mesh"
            parts = [part for part in entry.orig_filename.replace("\\", "/").split("/") if part]
            if ".." in parts:
                raise ValueError(f"{entry.orig_filename} leads out of its package")
            if entry.file_size == 0 and entry.orig_filename.endswith(("/", "\\")):
                continue
            path = os.path.join(folder, *parts)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as file:
                file.write(package.read(entry))


def main():
    into = sys.argv[1]
    mark = os.path.join(into, "version.txt")
    if os.path.exists(mark):
        print("studio's files are here already")
        return
    version = json.loads(download(CLIENT))["clientVersionUpload"]
    # a line with the name of a package, one with its md5, then two with its sizes
    manifest = download(f"{CDN}/{version}-rbxPkgManifest.txt").decode("ascii").split()
    print(f"getting the files of studio {version}")

    def get(name):
        data = download(f"{CDN}/{version}-{name}")
        if hashlib.md5(data).hexdigest() != manifest[manifest.index(name) + 1]:
            raise ValueError(f"{name} isn't what the manifest of studio says it is")
        unpack(data, os.path.join(into, PACKAGES[name]))

    with ThreadPoolExecutor(4) as pool:
        # the list is what raises an error of any of them
        list(pool.map(get, PACKAGES))
    with open(mark, "w", encoding="ascii") as file:
        file.write(version)


if __name__ == "__main__":
    main()
