#!/bin/bash
set -eu
exec /bin/bash "$(dirname "$0")/scripts/run-dev.sh" "$@"
