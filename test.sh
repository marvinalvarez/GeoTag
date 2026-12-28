#!/bin/bash
# Unit tests with the Command Line Tools only. With Xcode installed, plain "swift test" also works.
cd "$(dirname "$0")"; F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
exec swift test --scratch-path "${GEOTAG_BUILD:-$PWD/.build}/test" -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib "$@"
