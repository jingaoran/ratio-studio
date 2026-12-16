#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
build="$(mktemp -d "${TMPDIR:-/private/tmp}/ratio-tests.XXXXXXXX")"
swiftc -O -swift-version 5 -module-cache-path "${TMPDIR:-/private/tmp}/studio-swift-cache-$UID" \
    Source/{Decoder,Face,Grading,Meter,Rendering}.swift Tests/Measurement.swift -o "$build/Measurement"
"$build/Measurement"
