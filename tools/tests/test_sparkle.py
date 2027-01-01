"""GU3: disposable keys and synthetic bytes. Never access the Keychain."""
import base64
import os
import datetime
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as XML

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import brand_config
import package_macos_app
import update_release
import update_channel


class SparkleTests(unittest.TestCase):
    def test_packaged_policy(self):
        info = plistlib.loads(package_macos_app.build_info_plist(display_version="1.0.1", plist_version="1.0.1"))
        for key in ("SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUAllowsAutomaticUpdates",
                    "SUSendProfileInfo", "SUAllowsPackageUpdates", "SUAllowsKeyRotationBeforeExtraction"):
            self.assertIs(info[key], False)
        for key in ("SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"):
            self.assertIs(info[key], True)
        self.assertEqual(info["SUSignedFeedFailureExpirationInterval"], 0)
        self.assertNotIn("SUFeedURL", info)
        self.assertNotIn("SUPublicEDKey", info)

    def test_single_signed_feed_and_exact_dmg(self):
        with tempfile.TemporaryDirectory() as tmp:
            def run(*args, data=None):
                return subprocess.check_output(args, input=data, timeout=15, stderr=subprocess.PIPE)

            root = Path(tmp)
            pem = run("openssl", "genpkey", "-algorithm", "ED25519")
            pub = run("openssl", "pkey", "-pubout", "-outform", "DER", data=pem)[-32:]
            keys = {"sparkle": {"test": update_release.encode(pub)}}
            path = root / "Karto-1.0.0-macos-arm64.dmg"
            path.write_bytes(b"synthetic final bytes")
            feed = root / "appcast.xml"
            artifact = dict(url=update_release.RELEASE + "v1.0.0/" + path.name, size=path.stat().st_size,
                            sha256=update_release.digest(path), signature={"kind": "ed25519"})
            with patch.dict(os.environ, SPARKLE_KEY_ID="test", SPARKLE_KEY_B64=update_release.encode(pem)):
                update_release.sign_sparkle(path, artifact, keys, "1.0.0", 10001)
            self.assertEqual(artifact["signature"], {"kind": "ed25519"})
            ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
            tree = XML.parse(feed)
            self.assertEqual(tree.findtext("channel/" + ns + "bundleIdentifier"), brand_config.MAC_LAUNCHER_BUNDLE_ID)
            item, = tree.findall("channel/item")
            self.assertEqual(item.findtext(ns + "version"), "1.0.1")
            enclosure, = item.findall("enclosure")
            sig = artifact["sparkle"]["edSignature"]
            self.assertEqual(enclosure.get(ns + "edSignature"), sig)
            self.assertEqual(enclosure.get("kartoSHA256"), update_release.digest(path))
            self.assertEqual(enclosure.get("url"), artifact["url"])
            self.assertEqual(enclosure.get("length"), str(path.stat().st_size))
            self.assertEqual(artifact["sparkle"]["appcastUrl"], update_release.RELEASE + "v1.0.0/appcast.xml")
            # Exercise channel readback with a separate one-use manifest root.
            manifest_pem = run("openssl", "genpkey", "-algorithm", "ED25519")
            other = run("openssl", "pkey", "-pubout", "-outform", "DER", data=manifest_pem)[-32:]
            keys["manifest"] = {"test": update_release.encode(other)}
            manifest = root / "update-manifest.json"
            slot = "macos-arm64-dmg"
            artifact["signature"]["value"] = "manual-signature-fixture"
            manifest.write_text(json.dumps(dict(schemaVersion=1, releaseVersion="1.0.0", sourceCommit="a"*40,
                                                artifacts={slot: artifact})))
            with patch.dict(os.environ, MANIFEST_KEY_ID="test", MANIFEST_KEY_B64=update_release.encode(manifest_pem)):
                seal = update_release.sign(manifest, "manifest", keys)
            (root / "update-manifest.json.sig").write_text(json.dumps(seal))
            active = dict(tag="v1.0.0", manifest=str(manifest), sourceCommit="a"*40, draft=False,
                          prerelease=False, acceptance="isolated", state="active", verifiedSha256=artifact["sha256"])
            args = ({}, dict(baseRevision=0, targets={slot: active}), datetime.datetime.now(datetime.timezone.utc), keys)
            self.assertIn(slot, update_channel.snapshot(*args)["targets"])
            # The pinned upstream verifier accepts a base64 seed on stdin. No implicit keychain lookup.
            tool = ROOT / "frontend/.build/artifacts/frontend/Sparkle/bin/sign_update"
            if sys.platform == "darwin" and tool.is_file():
                seed = base64.b64encode(run("openssl", "pkey", "-outform", "DER", data=pem)[-32:])
                verify = (tool, "--verify", "--ed-key-file", "-")
                run(*verify, path, sig, data=seed)
                run(*verify, feed, data=seed)
                feed.write_bytes(feed.read_bytes().replace(b"1.0.1", b"1.0.2"))
                with self.assertRaises(subprocess.CalledProcessError):
                    run(*verify, feed, data=seed)
            feed.write_bytes(b"replacement")
            with self.assertRaisesRegex(ValueError, "appcast readback"):
                update_channel.snapshot(*args)
            path.write_bytes(b"synthetic other bytes")
            with self.assertRaisesRegex(ValueError, "final versioned"):
                update_release.sign_sparkle(path, artifact, keys, "1.0.0", 10001)
