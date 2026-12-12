#!/usr/bin/env bash
# Source from a local test shell so subprocesses use the same tools as CI.
if [[ "$(uname)" == Darwin ]]; then
  prefix="$(brew --prefix)"
  export PATH="$prefix/bin:$prefix/opt/coreutils/libexec/gnubin:$prefix/opt/gawk/libexec/gnubin:$prefix/opt/gnu-sed/libexec/gnubin:$prefix/opt/gpatch/libexec/gnubin:$PATH"
fi
