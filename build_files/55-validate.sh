#!/bin/bash
set -euxo pipefail

# Validate the assembled rootfs after finalize has stripped build tooling.
/ctx/scripts/validate-rootfs.sh /
