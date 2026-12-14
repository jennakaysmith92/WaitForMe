# package.py - build the Wait For Me release zip
from pathlib import Path
import shutil
import os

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