#!/usr/bin/env bash
# Linux/macOS counterpart of dev.ps1. Usage: ./dev.sh [run|build|check]
set -euo pipefail

action="${1:-run}"
case "$action" in
	run | build | check) ;;
	*)
		echo "usage: $0 [run|build|check]" >&2
		exit 2
		;;
esac

cd "$(dirname "$0")"

if ! command -v odin >/dev/null; then
	echo "Install Odin and add it to PATH." >&2
	exit 1
fi

if [[ "$action" == check ]]; then
	odin check .
	exit
fi

mkdir -p build
odin build . -out:build/space-garbo -debug

if [[ "$action" == run ]]; then
	./build/space-garbo
fi
