#!/bin/sh
set -eu

export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

exec /usr/bin/swift test \
  --enable-swift-testing \
  --disable-xctest \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
