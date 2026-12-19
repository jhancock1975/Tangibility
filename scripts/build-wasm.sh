#!/bin/sh
# Builds the shared Swift engine as a WebAssembly reactor and copies it into web/public/engine/.
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh
swift build --swift-sdk "$TANGIBILITY_WASM_SDK" -c release --product TangibilityWeb
mkdir -p web/public/engine
cp .build/out/Products/Release-webassembly-wasm32/TangibilityWeb.wasm web/public/engine/tangibility.wasm
cp data/tinyshakespeare.txt web/public/engine/tinyshakespeare.txt
node scripts/smoke-wasm.mjs web/public/engine/tangibility.wasm 2>/dev/null
