#!/usr/bin/env python3
"""set-oci-created.py OCI_DIR RFC3339: set the image config's `created` in an OCI layout.

Chunkah's --source-date-epoch 0 keeps layers reproducible but also dates the image 1970, which is
what bootc reports. Only the config, manifest and index change; every layer stays as it was.
"""

import hashlib
import json
import sys
from pathlib import Path

MANIFEST = "application/vnd.oci.image.manifest.v1+json"


def blob(root: Path, digest: str) -> Path:
    algo, hexdigest = digest.split(":", 1)
    return root / "blobs" / algo / hexdigest


def put(root: Path, data: bytes) -> tuple[str, int]:
    digest = "sha256:" + hashlib.sha256(data).hexdigest()
    path = blob(root, digest)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return digest, len(data)


def dump(obj) -> bytes:
    return json.dumps(obj, separators=(",", ":")).encode()


def set_created(root: Path, created: str) -> int:
    index_path = root / "index.json"
    index = json.loads(index_path.read_text())
    changed = 0
    for desc in index.get("manifests", []):
        if desc.get("mediaType") != MANIFEST:
            continue
        manifest = json.loads(blob(root, desc["digest"]).read_bytes())
        config = json.loads(blob(root, manifest["config"]["digest"]).read_bytes())
        config["created"] = created
        manifest["config"]["digest"], manifest["config"]["size"] = put(root, dump(config))
        desc["digest"], desc["size"] = put(root, dump(manifest))
        changed += 1
    index_path.write_text(json.dumps(index, separators=(",", ":")))
    return changed


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.splitlines()[0], file=sys.stderr)
        return 2
    changed = set_created(Path(sys.argv[1]), sys.argv[2])
    if changed == 0:
        print("set-oci-created: no image manifest in the layout", file=sys.stderr)
        return 1
    print(f"set-oci-created: {changed} manifest(s) dated {sys.argv[2]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
