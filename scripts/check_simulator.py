"""Verify the installed app imports multiple offline shares exactly once across launches."""
import json
from pathlib import Path
import subprocess
import sys
import time
import uuid

APP = "com.piotrlaczkowski.NotesApp"


def sim(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, text=True, capture_output=True).stdout.strip()


def check(device, bundle):
    sim("install", device, str(bundle))
    groups = dict(line.split("\t", 1) for line in sim("get_app_container", device, APP, "groups").splitlines())
    group = Path(groups["group." + APP])
    data = Path(sim("get_app_container", device, APP, "data")) / "Documents/Notes/notes.json"
    inbox = group / "CaptureInbox"
    inbox.mkdir(parents=True, exist_ok=True)
    records = [{"id": str(uuid.uuid4()).upper(), "date": 800000000, "text": "Offline research capture " + str(i)} for i in range(3)]

    def launch_and_verify():
        sim("terminate", device, APP, check=False)
        sim("launch", device, APP, "-autoSyncEnabled", "NO", "-useGemini", "NO")
        for _ in range(100):
            notes = json.loads(data.read_bytes()) if data.exists() else []
            ids = [n["id"] for n in notes]
            if all(ids.count(r["id"]) == 1 for r in records) and not any(inbox.glob("*.notesappcapture")):
                assert all(n["syncStatus"] == "pending" for n in notes if n["id"] in {r["id"] for r in records})
                return
            time.sleep(.2)
        raise AssertionError("The app did not finish importing all offline captures")

    for _ in range(2):
        for record in records:
            (inbox / (record["id"] + ".notesappcapture")).write_text(json.dumps(record))
        launch_and_verify()
    print("Three offline shares survived a cold launch and a replay without duplication.")


if __name__ == "__main__":
    check(sys.argv[1], Path(sys.argv[2]))
