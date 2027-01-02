"""Exercise signed apps on a disposable hosted Mac only. Never replace an application."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

import gu3_rehearsal as gu3
import package_macos_app as pkg


def launch(app, data):
    # Only an empty bootstrap directory inside this job's synthetic root is removed.
    marker = data / "ios-shell" / "images"
    if marker.exists():
        marker.rmdir()
    with subprocess.Popen([app / "Contents/MacOS/KartoApp"], cwd=data,
                          env={**os.environ, "KARTO_DATA_DIR": str(data)}) as process:
        try:
            deadline = time.monotonic() + 30
            while not marker.is_dir():
                if process.poll() is not None or time.monotonic() > deadline:
                    raise RuntimeError("GU3 app did not bootstrap")
                time.sleep(0.2)
            time.sleep(1)
            if process.poll() is not None:
                raise RuntimeError("GU3 app exited during bootstrap")
        finally:
            if process.poll() is None:
                process.terminate()  # simulate interruption, not a user-approved quit
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    raise


def main():
    if (os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or os.environ.get("RUNNER_OS") != "macOS"
            or os.environ.get("GITHUB_EVENT_NAME") != "workflow_dispatch" or os.environ.get("GITHUB_REF") != "refs/heads/main"):
        raise RuntimeError("Requires a disposable hosted Mac")
    root = Path("dist/gu3")
    pair = json.loads((root / "pair.json").read_bytes())
    if pair["commit"] != os.environ["GITHUB_SHA"]:
        raise ValueError("Different signing commit")
    with tempfile.TemporaryDirectory() as tmp:
        data = Path(tmp).resolve() / "data"
        fixtures = {"config/preferences.json": b'{"automaticArtworkMatching":false}',
                    "updates/preferences.json": b'{"autoCheck":false}',
                    "saves/gu3.bin": os.urandom(64), "exports/mac/gu3.bin": os.urandom(64)}
        for name, value in fixtures.items():
            (data / name).parent.mkdir(parents=True, exist_ok=True)
            (data / name).write_bytes(value)
        for version in (gu3.A, gu3.B):
            info = pair["versions"][version]
            folder = root / "baseline" if version == gu3.A else root / "site" / ("v" + version)
            dmg = folder / info["artifact"]
            if pkg.sha256_file(dmg) != info["sha256"]:
                raise ValueError("Downloaded GU3 artifact changed")
            destination = Path(tmp) / "apps" / version / "Karto.app"
            destination.parent.mkdir(parents=True)
            result = pkg.verify_dmg_artifact(dmg, expect_notarized=True, inspect_app=lambda app: subprocess.run(
                ["ditto", app, destination], check=True, timeout=60))
            for kind in ("app", "dmg"):
                if "Notarized Developer ID" not in result[f"{kind}_gatekeeper_detail"]:
                    raise ValueError(f"Gatekeeper did not confirm Notarized Developer ID for {kind}")
            gu3.inspect_app(destination, pair["keys"], version, info["buildNumber"], signed=True)
            for attempt in range(2):
                launch(destination, data)
                for name, value in fixtures.items():
                    if (data / name).read_bytes() != value:
                        raise ValueError(f"Changed synthetic data: {name}")
                print(f"GU3 {version} bootstrap {attempt+1}, interruption and fixture check passed")


if __name__ == "__main__":
    main()
