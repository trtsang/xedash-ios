#!/bin/bash
# Bien dich + chay bai kiem tra logic chi duong (Linux hoac macOS). SWIFTC=<duong dan swiftc> neu khong co san trong PATH.
# LIVE=<tep>: chay them bai hoi may chu chi duong THAT, ghi ket qua vao tep do (may chu ban khong lam hong bai kiem tra).
set -e
LIVE=${LIVE:+$(cd "$(dirname "$LIVE")" && pwd)/$(basename "$LIVE")}
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT
${SWIFTC:-swiftc} -O TTSDash/Nav3/{Nav3Wire,Nav3Route,TurnText,MVT,CellBuilder,Nav3Link,Nav3Driver,Valhalla,VietMap,MapTileStore}.swift Tests/nav3/main.swift Tests/nav3/live.swift -o "$OUT/t"
if [ -n "$LIVE" ]; then "$OUT/t" --live > "$LIVE" 2>&1 || true; fi
"$OUT/t"
