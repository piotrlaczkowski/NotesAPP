"""Install a verified macOS build in Applications and preserve the previous installation."""
import argparse
import json
from datetime import datetime
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def install(bundle, destination):
    bundle = bundle.resolve(strict=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(bundle)], check=True)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".notesapp-install-") as temp:
        stage = Path(temp) / "NotesAppMac.app"
        subprocess.run(["ditto", str(bundle), str(stage)], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(stage)], check=True)
        previous = Path(temp) / "previous.app"
        backups = Path.home() / "Library/Application Support/NotesApp/Backups"
        backups.mkdir(parents=True, exist_ok=True)
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        for name in ("Notes", "Releases"):
            filename = name.lower() + ".json"
            current = backups.parent / name / filename
            legacy = Path.home() / "Documents" / name / filename
            if not current.exists() and legacy.is_file():
                data = legacy.read_bytes()
                if not isinstance(json.loads(data), list):
                    raise ValueError(f"Unexpected format in {legacy}")
                current.parent.mkdir(parents=True, exist_ok=True)
                with tempfile.NamedTemporaryFile(dir=current.parent, delete=False) as copy:
                    copy.write(data)
                os.replace(copy.name, current)
            if current.exists():
                shutil.copy2(current, backups / f"{name.lower()}-{stamp}.json")
        if destination.exists():
            subprocess.run(["ditto", "-ck", "--keepParent", str(destination), str(backups / f"app-{stamp}.zip")], check=True)
            os.rename(destination, previous)
        try:
            os.rename(stage, destination)
        except OSError:
            if previous.exists():
                os.rename(previous, destination)
            raise
        print(f"Installed {destination}. Backups: {backups}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--destination", type=Path, default=Path("/Applications/NotesAppMac.app"))
    args = parser.parse_args()
    install(args.bundle, args.destination)
