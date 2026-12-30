#!/usr/bin/env python3
"""Host-side tests for .github/scripts/set-oci-created.py."""

import hashlib
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / ".github/scripts/set-oci-created.py"


def put(root, data):
    digest = "sha256:" + hashlib.sha256(data).hexdigest()
    path = root / "blobs" / "sha256" / digest.split(":", 1)[1]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return digest, len(data)


class SetOciCreatedTest(unittest.TestCase):
    def layout(self, root):
        layer = put(root, b"layer bytes")
        config = put(root, json.dumps({"created": "1970-01-01T00:00:00Z", "architecture": "arm64",
                                       "config": {"Labels": {"a": "b"}}}).encode())
        manifest = {"schemaVersion": 2, "mediaType": "application/vnd.oci.image.manifest.v1+json",
                    "config": {"mediaType": "application/vnd.oci.image.config.v1+json",
                               "digest": config[0], "size": config[1]},
                    "layers": [{"mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
                                "digest": layer[0], "size": layer[1]}]}
        m = put(root, json.dumps(manifest).encode())
        (root / "index.json").write_text(json.dumps({"schemaVersion": 2, "manifests": [
            {"mediaType": "application/vnd.oci.image.manifest.v1+json", "digest": m[0], "size": m[1]}]}))
        return layer

    def read(self, root, digest):
        return (root / "blobs" / "sha256" / digest.split(":", 1)[1]).read_bytes()

    def test_dates_the_config_and_keeps_layers(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            layer = self.layout(root)
            run = subprocess.run(["python3", str(SCRIPT), tmp, "2026-12-31T10:00:00Z"],
                                 capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            desc = json.loads((root / "index.json").read_text())["manifests"][0]
            data = self.read(root, desc["digest"])
            self.assertEqual(desc["size"], len(data))
            manifest = json.loads(data)
            self.assertEqual(manifest["layers"][0]["digest"], layer[0])
            config_bytes = self.read(root, manifest["config"]["digest"])
            self.assertEqual(manifest["config"]["size"], len(config_bytes))
            config = json.loads(config_bytes)
            self.assertEqual(config["created"], "2026-12-31T10:00:00Z")
            self.assertEqual(config["config"], {"Labels": {"a": "b"}})

    def test_an_empty_layout_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "index.json").write_text('{"schemaVersion":2,"manifests":[]}')
            run = subprocess.run(["python3", str(SCRIPT), tmp, "2026-12-31T10:00:00Z"],
                                 capture_output=True, text=True)
            self.assertEqual(run.returncode, 1)


if __name__ == "__main__":
    unittest.main()
