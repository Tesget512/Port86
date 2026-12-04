#!/bin/sh
set -eu

export PATH=/usr/bin:/bin:/usr/sbin:/sbin

if ! /usr/bin/xcrun --find xctest >/dev/null 2>&1; then
  printf '%s\n' 'XCTest requires a full Xcode installation.' >&2
  exit 2
fi

exec /usr/bin/xcrun swift test \
  --enable-xctest \
  --disable-swift-testing
