#!/bin/sh
set -eu
cd "$(dirname "$0")"

mkdir -p build/test-cache build/test-bin
for test in Tests/*.swift; do
    name=$(basename "$test" .swift)
    set --
    for source in Sources/*.swift; do
        if [ "$(basename "$source")" != "main.swift" ]; then
            set -- "$@" "$source"
        fi
    done
    /usr/bin/swiftc -module-cache-path "$PWD/build/test-cache" "$@" "$test" -o "build/test-bin/$name"
    "build/test-bin/$name"
done
