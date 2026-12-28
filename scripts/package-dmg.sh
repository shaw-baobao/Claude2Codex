#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:?Missing application path}"
dmg="${2:?Missing output path}"
env_dir=.build/dmg-env
if [[ ! -x "$env_dir/bin/python" ]]; then
  python3 -m venv "$env_dir"
fi
"$env_dir/bin/python" -m pip --disable-pip-version-check install \
  --only-binary=:all: --require-hashes -r scripts/dmg-requirements.txt
"$env_dir/bin/dmgbuild" -s scripts/dmg-settings.py -D "app=$app" Claude2Codex "$dmg"
scripts/verify-dmg.sh "$dmg" "$app"
