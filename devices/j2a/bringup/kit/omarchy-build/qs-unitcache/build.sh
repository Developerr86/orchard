#!/bin/zsh
# Builds libqs-unitcache.so for armv7h in the omarchy-a builder image, against the iPad's own Qt headers and
# libraries (qt-sysroot/, copied from the running image: usr/include/qt6/{QtCore,QtQml} and the two .so files).
set -euo pipefail
HERE=${0:A:h}
docker run --rm --platform linux/arm/v7 -v "$HERE:/src" localhost/omarchy-a-arch-builder:armv7h bash -c '
  set -e; cd /src; R=/src/qt-sysroot
  g++ -O2 -fPIC -shared -std=c++17 -o libqs-unitcache.so qs-unitcache.cpp \
    -I$R/usr/include/qt6 -I$R/usr/include/qt6/QtCore -I$R/usr/include/qt6/QtQml \
    -L$R/usr/lib -l:libQt6Qml.so.6 -l:libQt6Core.so.6 -Wl,--allow-shlib-undefined -Wl,-z,now
  strip libqs-unitcache.so; ls -la libqs-unitcache.so'
