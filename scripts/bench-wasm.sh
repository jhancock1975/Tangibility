#!/bin/sh
# Builds the benchmark for Wasm and runs it under Node. Usage: scripts/bench-wasm.sh [steps]
set -e
cd "$(dirname "$0")/.."
. scripts/env.sh
swift build -c release --swift-sdk "$TANGIBILITY_WASM_SDK" --product TangibilityBench
node --no-warnings scripts/run-wasm.mjs .build/out/Products/Release-webassembly-wasm32/TangibilityBench.wasm "${1:-30}"
