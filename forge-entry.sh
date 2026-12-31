#!/bin/sh
# Entry point when installed as a githook-forge unit. Each hook type runs the
# script of the same name; a merge is checked by the pre-commit cleaner.
case "$GITHOOK_FORGE_HOOK" in
    pre-merge-commit) hook=pre-commit ;;
    *) hook=$GITHOOK_FORGE_HOOK ;;
esac
exec "$(cd "$(dirname "$0")" && pwd)/$hook" "$@"
