#!/bin/bash
# Unit tests. With only the command line tools installed, Swift needs help finding its Testing framework.
set -euo pipefail
cd "$(dirname "$0")/.."
D=$(xcode-select -p); F="$D/Library/Developer/Frameworks"; A=()
if [ -d "$F/Testing.framework" ]; then
  A=(-Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$D/Library/Developer/usr/lib")
fi
swift test --scratch-path .build/test ${A[@]+"${A[@]}"}
