#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

sources=()
for path in "$root"/Sources/*.swift; do
    if [[ $(basename "$path") != App.swift ]]; then
        sources+=("$path")
    fi
done

xcrun swiftc -parse-as-library -module-cache-path "${HUAYI_TEST_MODULE_CACHE:-$scratch/modules}" \
    "${sources[@]}" "$root/Tests/Smoke.swift" -o "$scratch/smoke"
cp "$root/Tests/fake-codex.sh" "$scratch/codex"
chmod +x "$scratch/codex"
OPENAI_API_KEY=fixture CODEX_API_KEY=fixture CODEX_ACCESS_TOKEN=fixture OPENAI_BASE_URL=fixture \
    "$scratch/smoke" "$scratch/codex"
