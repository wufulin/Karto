"""U4 candidate generation, native policy, and gitless consumer checks."""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import runtime_release as release


def candidate(directory):
    return SimpleNamespace(runtime="1.0.0", launcher="0.1.0", catalog="1.0.0", host=release.WINDOWS,
                           out=directory / "windows", audit=None, state="active", revision=1, revoked=[])


def ephemeral_keys():
    public, env = {}, {}
    for role in ("runtimeChannel", "runtimeArchive", "catalogArchive"):
        key = subprocess.check_output(["openssl", "genpkey", "-algorithm", "ED25519"], timeout=10)
        encoded = subprocess.check_output(["openssl", "pkey", "-pubout", "-outform", "DER"],
                                          input=key, timeout=10)
        public[role] = {"test": release.encode(encoded[-32:])}
        env[role.upper() + "_KEY_ID"] = "test"
        env[role.upper() + "_KEY_B64"] = release.encode(key)
    return public, env


class RuntimeReleaseTests(unittest.TestCase):
    def test_closed_or_shared_roles_and_unaudited_mac_tools_stop_before_signing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            args = candidate(root)
            with self.assertRaisesRegex(ValueError, "disabled"):
                release.create(args, {})
            shared = {r: {"test": release.encode(bytes(32))} for r in ("runtimeChannel", "runtimeArchive", "catalogArchive")}
            with self.assertRaisesRegex(ValueError, "independent"):
                release.create(args, shared)
            packet = base64.b64encode(b"Ed12345678" + bytes(32))
            wrapped = release.encode(b"untrusted comment: test\n" + packet + b"\n")
            self.assertEqual(release.public_bytes("tauri", wrapped), bytes(32))
            args.state = "revoked"
            with self.assertRaisesRegex(ValueError, "revoked digest"):
                release.create(args, shared)
            file = root / release.NATIVE[0]
            file.parent.mkdir(parents=True)
            file.write_bytes(b"test")
            with self.assertRaisesRegex(ValueError, "audit"):
                release.audit_native(root, {})
            self.assertFalse(args.out.exists())

    @unittest.skipUnless(shutil.which("node"), "requires Node for pure offline rendering")
    def test_offline_confirmation_escapes_content_and_hides_actions_while_busy(self):
        subprocess.run(["node", "--input-type=module", "-e", """
            import assert from 'node:assert/strict'
            import {renderModal} from './windows/ui/views.js'
            const html = extra => renderModal({snapshot:{runtimeRollback:true}, modal:{kind:'runtime',...extra}})
            assert.match(html({}), /runtime-check/)
            const offer = {runtimeVersion:'1.0.1',catalogVersion:'1.0.2',engineId:'<test>'}
            assert.match(html({offer}), /runtime-install/)
            assert.match(html({offer}), /runtime-rollback/)
            assert.doesNotMatch(html({offer}), /<test>/)
            assert.doesNotMatch(html({offer,pending:true}), /runtime-(install|check|rollback)/)
            assert.match(html({message:'offline'}), /offline/)
        """], cwd=ROOT, check=True, timeout=20)

    @unittest.skipUnless(os.environ.get("KARTO_TEST_RUNTIME_EXPORT") == "1",
                         "requires a synced engine, Python 3.12+, OpenSSL 3, and Cargo")
    def test_signed_export_to_offline_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            keys, ephemeral = ephemeral_keys()
            release.dump(root / "keys.json", keys)
            with patch.dict(os.environ, ephemeral):
                release.create(candidate(root), keys)
                updated = candidate(root)
                updated.out = root / "catalog-only"
                updated.catalog = "1.0.1"
                updated.revision = 2
                release.create(updated, keys)
            shutil.copyfile(Path(__file__).with_name("runtime_pack_fixture.py"), root / "pack.py")
            feed = json.loads((root / "windows/runtime-windows-x64.json").read_bytes())
            target = json.loads(base64.b64decode(feed["payload"]))["target"]
            self.assertEqual(target["engineId"], release.engine.engine_id(ROOT))
            self.assertEqual(target["stampKey"], release.engine.stamp_key(ROOT))
            for part in ("engine", "resources", "catalog"):
                print(part, target[part]["size"], target[part]["sha256"])
            subprocess.run(["cargo", "test", "--release", "--locked", "--manifest-path", "windows/Cargo.toml",
                            "-p", "karto-core", "--lib", "runtime::tests::exported_tree", "--", "--ignored", "--exact"],
                           cwd=ROOT, check=True, timeout=600,
                           env=dict(os.environ, KARTO_RUNTIME_FIXTURE=tmp, KARTO_RUNTIME_PYTHON=sys.executable))
            # The packaging process never sees the SDK, JDK or Git on PATH.
            verifier = shutil.which("apksigner")
            if verifier:
                certificates = set()
                for name in ("initial", "updated", "rollback"):
                    apk = root / "consumer" / name / "fixture.apk"
                    result = subprocess.check_output([verifier, "verify", "--verbose", "--print-certs", apk],
                                                     timeout=30, text=True)
                    self.assertIn("Verified using v2 scheme (APK Signature Scheme v2): true", result)
                    cert = next(line for line in result.splitlines() if "certificate SHA-256 digest:" in line)
                    certificates.add(cert)
                    print(name, "APK v2 verified", release.digest(apk))
                self.assertEqual(len(certificates), 1)
