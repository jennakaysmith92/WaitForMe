# package.py - build the Wait For Me release zip
from pathlib import Path
import shutil

name = "WaitForMe"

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