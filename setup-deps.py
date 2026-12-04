import os
import sys
import platform
import urllib.request
import zipfile
import shutil

ORGANIZATION = "moonlight-stream"
PREBUILT_REPO = "moonlight-qt-deps"
TAG = "v22"

def get_platform_config():
    system = platform.system()
    if system == "Darwin":
        return "mac", "macos-universal.zip"
    if system == "Linux":
        return "steamlink", "steamlink.zip"

    print(f"Error: Unsupported platform ({system})")
    sys.exit(1)

def download_and_extract():
    subfolder, asset_name = get_platform_config()
    
    target_dir = os.path.join(os.getcwd(), "libs", subfolder)
    url = f"https://github.com/{ORGANIZATION}/{PREBUILT_REPO}/releases/download/{TAG}/{asset_name}"
    marker = os.path.join(target_dir, f".deps-{TAG}")
    # Local source packages bundle the same pinned archive under deps/ so a
    # build needs no download. Reuse an already extracted copy of this tag.
    bundled = os.path.join(os.path.dirname(os.path.abspath(__file__)), "deps", TAG, asset_name)

    if os.path.exists(marker):
        print(f"Dependencies {TAG} already present")
        return

    if os.path.exists(target_dir):
        print("Cleaning target directory...")
        shutil.rmtree(target_dir)

    os.makedirs(target_dir, exist_ok=True)

    archive_path = os.path.join(target_dir, asset_name)

    if os.path.exists(bundled):
        print(f"Using bundled {asset_name}...")
        shutil.copyfile(bundled, archive_path)
    else:
        print(f"Downloading {asset_name}...")
        try:
            urllib.request.urlretrieve(url, archive_path)
        except Exception as e:
            print(f"Download failed: {e}")
            sys.exit(1)

    print(f"Extracting {asset_name}...")
    with zipfile.ZipFile(archive_path, 'r') as zip_ref:
        zip_ref.extractall(target_dir)

    os.remove(archive_path)
    with open(marker, "w") as stamp:
        stamp.write(TAG + "\n")
    print(f"Dependencies successfully deployed")

if __name__ == "__main__":
    download_and_extract()