#!/bin/sh
set -eu
# Copy the image's pinned support tools once; do not silently update the revision.
if [ ! -e tt ]; then
    cp -R /ttsetup/tt-support-tools tt
fi
