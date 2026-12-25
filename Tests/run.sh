#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -O Pikasort/Photos.swift Pikasort/Batch.swift Tests/Checks.swift -o build/checks
build/checks "$@"
xcrun swiftc Pikasort/Photos.swift Pikasort/Batch.swift Pikasort/Library.swift Pikasort/Gallery.swift Tests/LibraryChecks.swift -o build/library-checks
build/library-checks
