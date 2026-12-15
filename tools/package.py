# package.py - build the Wait For Me release zip
from pathlib import Path
import shutil
import os
import requests
import json

name = "WaitForMe"
version = os.environ.get("VERSION", "dev")

addon_folder = Path(__file__).parent.parent
build_folder = addon_folder / ".release" / name

print(f"packaging {name}")
print(f"Addon folder: {addon_folder}")
print(f"Build folder: {build_folder}")

if build_folder.exists():
    print("Removing the old build...")
    shutil.rmtree(build_folder)

build_folder.mkdir(parents=True)
print("Made a fresh build folder")

skip = [".git", ".github", ".gitignore", ".pkgmeta", ".release", "tools", "PLAN.md", "README.md"]

for item in addon_folder.iterdir():
    if item.name in skip:
        print(f" skip {item.name}")
    elif item.is_dir():
        print(f" copy {item.name} (folder)")
        shutil.copytree(item, build_folder / item.name)
    else:
        print(f" copy {item.name}")
        shutil.copy2(item, build_folder / item.name)

big_icon = build_folder / "Media" / "WaitForMe_icon_preview_large.png"
big_icon.unlink(missing_ok=True)
print(" removed from the large preview icon")

toc_file = build_folder / f"{name}.toc"
text = toc_file.read_text(encoding="utf-8")
text = text.replace("@project-version@", version)
toc_file.write_text(text, encoding="utf-8")
print(f" set the version to {version}")

release_folder = build_folder.parent
zip_name = release_folder / f"{name}-{version}"

zip_file = shutil.make_archive(zip_name, "zip", root_dir=release_folder, base_dir=name)
print(f" made the zip: {zip_file}")

practice = os.environ.get("PRACTICE", "yes") == "yes"

if "alpha" in version:
    release_type = "alpha"
elif "beta" in version:
    release_type = "beta"
else: release_type = "release"
print (f" release type: {release_type}")

project_id = None
for line in text.splitlines():
    if line.startswith("## X-Curse-Project-ID:"):
        project_id = line.split(":")[1].strip()
print(f" project id: {project_id}")

if practice:
    print(" practice mode: nothing will be uploaded")
else:
    print(f" uploading to CurseForge project {project_id}")

game_version = "1.60.1" # WoW Forever
api_key = os.environ.get("CF_API_KEY")

game_version_id = None

if api_key:
    response = requests.get("https://wow.curseforge.com/api/game/versions",
                            headers={"X-Api-Token": api_key},
    )
    response.raise_for_status()
    versions = response.json()
    print(f" CurseForge knows {len(versions)} game versions")

    for v in versions:
        if v["name"] == game_version:
              game_version_id = v["id"]
              print(f" found {game_version}: id {game_version_id}")
    if game_version_id is None:
        raise SystemExit(f" Could not find the game version id {game_version} for WoW Forever on CurseForge")

    metadata = {
            "displayName": f"{name} {version}",
            "releaseType": release_type,
            "gameVersions": [game_version_id],
            "changelog": f"Release {version}",
            "changelogType": "text",
    }
    print(f" metadata: {metadata}")

    if practice: 
        print(" practice mode: skipping the upload")
    else:
        with open(zip_file, "rb") as zip_data:
            response = requests.post(
                f"https://wow.curseforge.com/api/projects/{project_id}/upload-file",
                headers={"X-Api-Token": api_key},
                data={"metadata": json.dumps(metadata)},
                files={"file": zip_data},
            )
        response.raise_for_status()
        print(f" uploaded! CurseForge file id: {response.json()['id']}")
    
else:
    print(" no CF_API_KEY, so skipping the CurseForge lookup")