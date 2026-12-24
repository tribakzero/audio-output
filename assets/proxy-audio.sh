#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -x .build/proxy-audio || main.swift -nt .build/proxy-audio ]]; then
  mkdir -p .build
  xcrun swiftc main.swift -framework Foundation -framework CoreAudio -o .build/proxy-audio
fi

if [[ "${1:-}" == "set" && "${2:-}" == "device" ]]; then
  set -- set output-device "${@:3}"
fi

exec .build/proxy-audio "$@"