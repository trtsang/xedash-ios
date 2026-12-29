#!/bin/bash
# Bien dich + chay bai kiem tra logic chi duong (Linux hoac macOS). SWIFTC=<duong dan swiftc> neu khong co san trong PATH.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT
${SWIFTC:-swiftc} -O TTSDash/Nav3/{Nav3Wire,Nav3Route,TurnText,MVT,CellBuilder,Nav3Link,Nav3Driver,Valhalla}.swift Tests/nav3/main.swift -o "$OUT/t"
"$OUT/t"
