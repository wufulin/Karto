"""Sign a reviewed stable snapshot locally. This command never deploys or publishes."""
import argparse
import base64
import hashlib
import json
import subprocess
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

from update_release import KEYS, RELEASE, check_keys, digest, encode, sign
from release_version import normalize_tag


def verify(raw, envelope, role, keys):
    public = base64.b64decode(keys[role][envelope["keyId"]], validate=True)
    with TemporaryDirectory() as directory:
        root = Path(directory)
        (root / "public").write_bytes(bytes.fromhex("302a300506032b6570032100") + public)
        (root / "payload").write_bytes(raw)
        (root / "signature").write_bytes(base64.b64decode(envelope["signature"], validate=True))
        check = subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                                "-inkey", "public", "-in", "payload", "-sigfile", "signature"],
                               cwd=root, capture_output=True, timeout=30)
        if check.returncode:
            raise ValueError(f"Invalid {role} signature")


def read_snapshot(data, keys):
    envelope = json.loads(data)
    raw = base64.b64decode(envelope["payload"], validate=True)
    verify(raw, envelope, "channel", keys)
    record = json.loads(raw)
    if record["schemaVersion"] != 1 or record["channel"] != "stable" or record["revision"] < 1:
        raise ValueError("Invalid stable snapshot")
    return record


def snapshot(previous, changes, now, keys):
    """Build one complete revision. Input records come from release readback and platform acceptance."""
    if previous.get("revision", 0) != changes["baseRevision"]:
        raise ValueError("Stale revision")
    targets = dict(previous.get("targets", {}))
    revoked = set(previous.get("revokedSha256", []))
    for slot, decision in changes["targets"].items():
        if slot not in ("macos-arm64-dmg", "windows-x64-nsis", "windows-x64-msi"):
            raise ValueError("Unknown slot")
        if decision["state"] == "active":
            path = Path(decision["manifest"])
            raw = path.read_bytes()
            verify(raw, json.loads(path.with_suffix(".json.sig").read_bytes()), "manifest", keys)
            m = json.loads(raw)
            tag, version, _, preview = normalize_tag(decision["tag"])
            file = m["artifacts"][slot]
            asset = path.parent / file["url"].split("/")[-1]
            if (m["schemaVersion"] != 1 or asset.stat().st_size != file["size"]
                    or digest(asset) != file["sha256"]
                    or tag != decision["tag"] or version != m["releaseVersion"] or preview or decision["draft"]
                    or decision["prerelease"] or decision["sourceCommit"] != m["sourceCommit"]
                    or decision["verifiedSha256"] != file["sha256"] or not decision["acceptance"]
                    or not file["signature"]["value"] or not file["url"].startswith(f"{RELEASE}{tag}/")
                    or file["sha256"] in revoked):
                raise ValueError("Unverified stable candidate")
            if slot == "macos-arm64-dmg" and "sparkle" in file:
                sparkle = file["sparkle"]
                if (sparkle["appcastUrl"] != f"{RELEASE}{tag}/appcast.xml"
                        or digest(path.parent / "appcast.xml") != sparkle["appcastSha256"]):
                    raise ValueError("Signed appcast readback mismatch")
                verify(asset.read_bytes(), {"keyId": sparkle["keyId"], "signature": sparkle["edSignature"]},
                       "sparkle", keys)
            targets[slot] = {"state": "active", "manifestUrl": f"{RELEASE}{tag}/update-manifest.json",
                             "manifestSha256": hashlib.sha256(raw).hexdigest()}
        elif decision["state"] in ("paused", "revoked"):
            if decision["state"] == "revoked":
                sha = decision["sha256"]
                if len(sha) != 64 or any(c not in "0123456789abcdef" for c in sha):
                    raise ValueError("Invalid revoked digest")
                revoked.add(sha)
            targets[slot] = {"state": "paused"}
        else:
            raise ValueError("Unknown state")

    def stamp(value):
        return value.strftime("%Y-%m-%dT%H:%M:%SZ")
    return dict(schemaVersion=1, channel="stable", revision=changes["baseRevision"] + 1,
                issuedAt=stamp(now), expiresAt=stamp(now + timedelta(days=7)), targets=targets,
                revokedSha256=sorted(revoked), notices=changes.get("notices", previous.get("notices", [])))


def seal(payload, keys):
    with TemporaryDirectory() as directory:
        path = Path(directory) / "payload"
        raw = json.dumps(payload, sort_keys=True, ensure_ascii=False).encode()
        path.write_bytes(raw)
        return dict(sign(path, "channel", keys), payload=encode(raw))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous", type=Path, help="Last approved signed snapshot, or {} for first use")
    parser.add_argument("changes", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    keys = json.loads(KEYS.read_text())
    if not check_keys(keys):
        raise SystemExit("No enrolled update roots")
    data = args.previous.read_bytes()
    previous = {} if json.loads(data) == {} else read_snapshot(data, keys)
    payload = snapshot(previous, json.loads(args.changes.read_text()), datetime.now(timezone.utc), keys)
    envelope = seal(payload, keys)
    with args.out.open("x") as f:
        json.dump(envelope, f)
