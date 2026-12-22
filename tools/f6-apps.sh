#!/bin/bash
set -uo pipefail
out="$PWD/target/f6-apps"
mkdir -p "$out"
for name in sidebar popover mission; do
  echo "::: $name"
  git apply "tools/f6-apps/$name.patch" || { echo "$name does not apply"; continue; }
  git diff --stat | tail -1
  scripts/build-gpui-macos.sh --release --brand release > "$out/$name.txt" 2>&1; echo "$name build exit=$?"
  tail -n 3 "$out/$name.txt"
  app=$(find target "${CARGO_TARGET_DIR:-target}" -maxdepth 5 -name Ardia.app -type d -not -path "*/f6-apps/*" | head -1)
  echo "built: $app"
  if [ -n "$app" ]; then
    tar -C "$(dirname "$app")" -cf - Ardia.app | xz -T0 -1 > "$out/$name.tar.xz"
    (cd "$out" && shasum -a 256 "$name.tar.xz" | tee "$name.sha256")
    rm -rf "$app"
  fi
  git apply -R "tools/f6-apps/$name.patch"
done
ls -l "$out"
[ -s "$out/sidebar.tar.xz" ]
