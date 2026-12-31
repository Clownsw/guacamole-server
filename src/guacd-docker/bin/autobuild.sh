#!/bin/sh -e
#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#

##
## @fn autobuild.sh
##
## Builds guacamole-server or one of its core protocol library dependencies
## from either a local directory or a git repository URL. Parallelism can be
## controlled with BUILD_JOBS (defaults to the number of available CPUs).
##

VAR_BASE="$1"
LOCATION="$2"

# Pre-populate build control variables such that the custom build prefix is
# used for C headers, locating libraries, etc.
export CFLAGS="-I${PREFIX_DIR}/include"
export LDFLAGS="-L${PREFIX_DIR}/lib"
export PKG_CONFIG_PATH="${PREFIX_DIR}/lib/pkgconfig"

# Ensure thread stack size will be 8 MB (glibc's default on Linux) rather than
# 128 KB (musl's default)
export LDFLAGS="$LDFLAGS -Wl,-z,stack-size=8388608"

PATTERN_VAR="WITH_${VAR_BASE}"
PATTERN="$(printenv "${PATTERN_VAR}" || true)"

if echo "$LOCATION" | grep -q '://'; then

    if [ "$PATTERN" = "NO" ]; then
        echo "NOT building $LOCATION (explicitly skipped)"
        exit 0
    fi

    # Clone repository and change to top-level directory of source
    cd /tmp
    git clone "$LOCATION"
    SRC_DIR="$(basename "$LOCATION" .git)"

else
    SRC_DIR="$LOCATION"
fi

# Determine architecture that we're building on
if [ -z "$BUILD_ARCHITECTURE" ]; then
    case "$(uname -m)" in
        arm|armv6l|armv7l|armv8l|aarch64)
            BUILD_ARCHITECTURE="ARM"
            ;;
        i386|i686|x86_64)
            BUILD_ARCHITECTURE="X86"
            ;;
        *)
            BUILD_ARCHITECTURE="UNKNOWN"
            ;;
    esac
fi

# Determine how many processes we can run at once for the build
if [ -z "$BUILD_JOBS" ]; then
    BUILD_JOBS="$(nproc)"
fi

echo "Build architecture: $BUILD_ARCHITECTURE"
echo "Build parallelism: $BUILD_JOBS job(s)"
cd "$SRC_DIR/"

OPTION_VAR="${VAR_BASE}_OPTS"
ARCH_OPTION_VAR="${VAR_BASE}_${BUILD_ARCHITECTURE}_OPTS"
BUILD_OPTS="$(printenv "${OPTION_VAR}" || true) $(printenv "${ARCH_OPTION_VAR}" || true)"

# Download (if necessary) and log location of source
if [ -e .git ] && [ -n "$PATTERN" ]; then

    # Locate tag/commit based on provided pattern
    VERSION="$(git tag -l --sort=-v:refname | grep -Px -m1 "$PATTERN" \
        || echo "$PATTERN")"

    # Switch to desired version of source
    echo "Building $SRC_DIR @ $VERSION ..."
    git -c advice.detachedHead=false checkout "$VERSION"

else
    echo "Building $SRC_DIR ..."
fi

# Configure build using CMake or GNU Autotools, whichever happens to be used by
# the library being built
if [ -e CMakeLists.txt ]; then
    cmake \
        -B "${SRC_DIR}-build" -S . \
        -DCMAKE_INSTALL_PREFIX:PATH="$PREFIX_DIR" \
        $BUILD_OPTS

    # Build and install in parallel
    cmake --build "${SRC_DIR}-build" --parallel "$BUILD_JOBS"
    cmake --install "${SRC_DIR}-build"
else
    [ -e configure ] || autoreconf -fi
    ./configure --prefix="$PREFIX_DIR" $BUILD_OPTS

    # Build and install in parallel
    make -j"$BUILD_JOBS" && make install
fi
