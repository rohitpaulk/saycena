#!/bin/sh
set -eu
# No SDK or package dependencies outside Apple's command-line tools.
xcrun clang -Os -fobjc-arc -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 \
    -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -Wl,-sectcreate,__TEXT,__sting,media/sting.mp4 \
    saycena.m -o saycena
codesign --force --sign - saycena
