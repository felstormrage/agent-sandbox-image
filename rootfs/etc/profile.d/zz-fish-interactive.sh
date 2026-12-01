# shellcheck shell=sh

# Hand interactive bash sessions over to fish while keeping /bin/bash as the
# account shell. This file is sourced by /etc/profile for login shells and by
# /etc/bashrc for interactive non-login shells.

# Only bash, and not an explicit POSIX/sh-mode session.
[ -n "${BASH_VERSION:-}" ] || return 0
[ -z "${POSIXLY_CORRECT:-}" ] || return 0

# Interactive shells only.
case $- in
    *i*) ;;
    *) return 0 ;;
esac

# An explicit `bash` started from fish should stay bash.
if [ "$(/usr/bin/ps -o comm= -p "$PPID" 2>/dev/null)" = "fish" ]; then
    return 0
fi

if [ -x /usr/bin/fish ]; then
    exec /usr/bin/fish
fi
