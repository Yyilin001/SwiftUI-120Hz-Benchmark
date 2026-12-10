#!/usr/bin/env bash
set -euo pipefail

echo "Compiling Sources/typetoon_bench.swift in Release (-O) mode..."
xcrun swiftc -O Sources/typetoon_bench.swift -o typetoon_bench
echo "Running 4-way benchmark (approx. 15 seconds)..."
./typetoon_bench
