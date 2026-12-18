#!/usr/bin/env bash
# Splits a unified diff into one file per changed file, DIR/001.diff,
# DIR/002.diff, ..., and prints one line per file: its diff file, status
# (added, deleted, renamed, modified, with "binary" for a binary file),
# lines added and removed, and its path. The diff files are numbered, not
# named after the paths, so no path from the pull request becomes a path on
# disk.
#
# Usage: split-diff.sh DIFF_FILE DIR
set -euo pipefail

awk -v dir="$2" '
function flush() {
  if (!n) return
  close(out)
  name = path
  if (status == "renamed") name = old " -> " path
  printf "%03d.diff  %s%s  +%d -%d  %s\n", n, status, binary, add, del, name
}
/^diff --git / {
  flush()
  n++; out = sprintf("%s/%03d.diff", dir, n)
  head = 1; add = 0; del = 0; status = "modified"; binary = ""; old = ""
  # Fallback for a diff with no ---/+++ lines (binary, pure rename, mode).
  path = $0; while ((i = index(path, " b/")) > 0) path = substr(path, i + 3)
}
n && head {
  if (/^new file mode/) status = "added"
  else if (/^deleted file mode/) status = "deleted"
  else if (/^rename from /) { status = "renamed"; old = substr($0, 13) }
  else if (/^rename to /) path = substr($0, 11)
  else if (/^\+\+\+ b\//) path = substr($0, 7)
  else if (/^Binary files /) binary = " binary"
  else if (/^@@/) head = 0
}
n && !head && /^\+/ { add++ }
n && !head && /^-/ { del++ }
n { print > out }
END { flush() }
' "$1"
