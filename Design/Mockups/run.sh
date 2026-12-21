#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p ../../.build
xcrun swiftc -parse-as-library -swift-version 6 Elements.swift Garage.swift QuickEntry.swift Render.swift -o ../../.build/Concepts
exec ../../.build/Concepts "$@"
