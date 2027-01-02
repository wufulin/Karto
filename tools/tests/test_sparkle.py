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


class RehearsalTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "Requires Apple clang and lipo")
    def test_gu3_macho_architecture_gate(self):
        import gu3_rehearsal as gu3
        # Exercise the real Xcode toolchain without executing either test binary.
        source = (f'const char feed[] = "{gu3.ORIGIN}stable.json";\n'
                  f'const char releases[] = "{gu3.ORIGIN}v";\n')
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "GU3 test.o"
            for arch in ("arm64", "x86_64"):
                subprocess.run(["xcrun", "clang", "-arch", arch, "-x", "c", "-c", "-", "-o", binary],
                               input=source, text=True, check=True, timeout=30)
                if arch == "arm64":
                    gu3.check_binary(binary)
                else:
                    with self.assertRaises(subprocess.CalledProcessError):
                        gu3.check_binary(binary)

    def test_isolated_pair_feed_and_replacement(self):
        import gu3_rehearsal as gu3
        roots, secrets = gu3.disposable_keys()
        self.assertEqual(len({group["gu3"] for group in roots.values()}), 4)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "site/v0.0.2/Karto-0.0.2-macos-arm64.dmg"
            path.parent.mkdir(parents=True)
            path.write_bytes(b"synthetic GU3 B")
            meta = dict(version=gu3.B, buildNumber=10002, artifact=path.name, sha256=update_release.digest(path),
                        size_bytes=path.stat().st_size, signed=True, notarized=True, notary_submission_id="fixture")
            for changes in (dict(version=gu3.A), dict(signed=False), dict(notarized=False),
                            dict(notary_submission_id=""), dict(sha256="0" * 64)):
                with self.assertRaisesRegex(ValueError, "final, notarized"):
                    gu3.write_feed(root, meta | changes, roots, secrets, "a" * 40)
            # Linux has no Sparkle binary. The macOS test and signing job use the pinned tool.
            if sys.platform == "darwin" and gu3.SIGN_UPDATE.is_file():
                gu3.write_feed(root, meta, roots, secrets, "a" * 40)
            else:
                with patch.object(gu3, "verify_sparkle"):
                    gu3.write_feed(root, meta, roots, secrets, "a" * 40)
            manifest = path.with_name("update-manifest.json")
            artifact = json.loads(manifest.read_bytes())["artifacts"][gu3.SLOT]
            self.assertEqual(artifact["url"], gu3.ORIGIN + "v0.0.2/" + path.name)
            self.assertEqual(artifact["sparkle"]["appcastSha256"], update_release.digest(path.with_name("appcast.xml")))
            self.assertNotEqual(artifact["signature"]["value"], artifact["sparkle"]["edSignature"])
            for revision, snapshot in enumerate(("site/stable", "withdrawals/paused", "withdrawals/revoked"), 1):
                envelope = json.loads((root / (snapshot + ".json")).read_bytes())
                index = json.loads(base64.b64decode(envelope["payload"]))
                self.assertEqual(index["revision"], revision)
                self.assertEqual(index["revokedSha256"], [meta["sha256"]] if revision == 3 else [])
                self.assertEqual(index["targets"][gu3.SLOT]["state"], "paused" if revision == 2 else "active")
            for file in root.rglob("*"):
                if file.is_file():
                    self.assertNotIn(b"PRIVATE KEY", file.read_bytes())
                    self.assertNotIn(b"github.com", file.read_bytes())
            path.write_bytes(b"synthetic GU3 X")
            with self.assertRaisesRegex(ValueError, "final, notarized"):
                gu3.write_feed(root, meta, roots, secrets, "a" * 40)

    def test_gu3_requires_protected_manual_signing(self):
        import gu3_rehearsal as gu3
        for ref, event, flags in [
            ("refs/heads/main", "push", ["--require-notarize"]),
            ("refs/heads/test", "workflow_dispatch", ["--require-notarize"]),
            ("refs/heads/main", "workflow_dispatch", ["--require-notarize", "--skip-verify-mount"]),
            ("refs/heads/main", "workflow_dispatch", ["--unsigned"]),
        ]:
            with patch.dict(os.environ, GITHUB_REF=ref, GITHUB_EVENT_NAME=event), \
                    patch.object(sys, "argv", ["gu3_rehearsal.py", "build", *flags]), \
                    self.assertRaisesRegex(ValueError, "manual main signing"):
                gu3.main()
