#!/bin/bash
# check-privacy — fail when a tracked file contains details of someone's environment.
#
# This repo is public and its tools print addresses, network names and device ids.
# None of that belongs in the repo. Examples use RFC 5737 addresses
# (192.0.2.x, 198.51.100.x, 203.0.113.x), the all-zero UUID and placeholder queue names.
#
# Checked, and only these:
#   1. a full IPv4 address in a private range (10/8, 172.16/12, 192.168/16, 169.254/16)
#   2. an absolute home path (/Users/<name>/ or /home/<name>/)
#   3. a UUID other than 00000000-0000-0000-0000-000000000000
#   4. an email address, except at the three example domains (example.com, example.org,
#      example.net and their subdomains, in any letter case). The local part is RFC 5322
#      atext and dots; the domain is taken as whole labels, so a top-level label that runs
#      into digits is not an address and is not cut short. Spectra writes `created_by`
#      and `archived_by` as "name <email>" from git config into
#      docs/spectra/changes/**/.openspec.yaml; keep the name and remove the address.
#
# The rules apply to the contents and to the names of tracked files. Outside a git work
# tree, or when git cannot search it, the script exits 2 instead of passing. The rules and
# their reasons come from MacHelpdesk/mac-dropbox (its issues 12 and 15).
#
# Known boundaries, not fixed: binary files are skipped (-I), including text files
# that .gitattributes marks binary; nothing runs this before a commit (to do so, write a
# .git/hooks/pre-commit that runs scripts/check-privacy.sh: git runs hooks from the top
# of the work tree; it checks the working tree, not only what is staged); an @2x image name, an SSH remote such as git@ and RFC
# 2606 .test/.invalid addresses are flagged, and so are a file named like a@example.com.txt
# (the extension reads as part of the domain) and a top-level folder named home/ or Users/; a quoted local part, two @ in a row, a non-ASCII domain, a
# host without a dot, a file name with a line break, and this script itself are not.
#
# Usage: scripts/check-privacy.sh        (from the repo root)

set -u

cd "$(dirname "$0")/.." || exit 2

# Search bytes, not characters: in a UTF-8 locale a byte that is not valid UTF-8 (a Big5 or
# Latin-1 file) matches nothing, and a value next to it would pass.
export LC_ALL=C

PRIVATE_IP='(^|[^0-9.])(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|169\.254\.[0-9]{1,3}\.[0-9]{1,3})([^0-9]|$)'
HOME_PATH='/(Users|home)/[A-Za-z0-9._-]+/'
UUID='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
ZERO_UUID='00000000-0000-0000-0000-000000000000'
# the match takes what follows the top-level label: any run of dots and hyphens, then one
# character that cannot continue a label (or the end of the line). So a label is never cut
# short, and a dot or a hyphen counts as an end only when no label follows it
# (u@host.ab.test123 is not an address, u@host.ab--> holds one). That trailing punctuation
# is removed before the example check.
EMAIL="[A-Za-z0-9.!#\$%&'*+/=?^_\`{|}~-]+@([A-Za-z0-9-]+\\.)+[A-Za-z]{2,}([.-]*([^A-Za-z0-9.-]|\$))"
EXAMPLE_EMAIL='@([A-Za-z0-9-]+\.)*example\.(com|org|net)$'

# Without a work tree, or when git cannot search it, every rule below would read nothing
# and the check would pass: stop instead.
if [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
  echo "not inside a git work tree: nothing was checked" >&2
  exit 2
fi
if ! names="$(git -c core.quotepath=off ls-files -- . ':(exclude)scripts/check-privacy.sh')"; then
  echo "git ls-files could not list the tracked files: nothing was checked" >&2
  exit 2
fi

cannot_search() {
  echo "git grep could not search the tracked files: nothing was checked" >&2
  exit 2
}
# Each pattern is tried once on its own, so a failed search is caught before its output is
# filtered by a pipeline.
for pat in "$PRIVATE_IP" "$HOME_PATH" "$UUID" "$EMAIL"; do
  git grep -q -I -E "$pat" -- . ':(exclude)scripts/check-privacy.sh' >/dev/null 2>&1
  [ "$?" -le 1 ] || cannot_search
done

found=0
report() { # label pattern
  local hits
  hits="$(git grep -n -I -E "$2" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null)"
  [ "$?" -le 1 ] || cannot_search
  if [ -n "$hits" ]; then
    printf '%s:\n%s\n\n' "$1" "$hits"
    found=1
  fi
}

report "private IPv4 address" "$PRIVATE_IP"
report "absolute home path" "$HOME_PATH"

uuids="$(git grep -n -I -E "$UUID" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null | sed "s/$ZERO_UUID//g" | grep -E "$UUID")"
if [ -n "$uuids" ]; then
  printf 'UUID:\n%s\n\n' "$uuids"
  found=1
fi

# each address on a line is checked on its own, so an example address cannot hide a real one;
# the example pattern is anchored at the end of each `path:line:address` output line, so an
# example domain in a file's path cannot hide a real address inside that file
emails="$(git grep --no-color -n -I -o -E "$EMAIL" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null \
  | sed -E 's/[^A-Za-z]+$//' | grep -viE "$EXAMPLE_EMAIL")"
if [ -n "$emails" ]; then
  printf 'email address:\n%s\n\n' "$emails"
  found=1
fi

# The same four rules on the tracked file names.
name_report() { # label hits
  if [ -n "$2" ]; then
    printf '%s (file name):\n%s\n\n' "$1" "$2"
    found=1
  fi
}
name_report "private IPv4 address" "$(printf '%s\n' "$names" | grep -E "$PRIVATE_IP")"
name_report "absolute home path" "$(printf '%s\n' "$names" | sed 's|^|/|' | grep -E "$HOME_PATH" | sed 's|^/||')"
name_report "UUID" "$(printf '%s\n' "$names" | sed "s/$ZERO_UUID//g" | grep -E "$UUID")"
email_names=""
while IFS= read -r n; do
  [ -n "$n" ] || continue
  real="$(printf '%s\n' "$n" | grep -oE "$EMAIL" | sed -E 's/[^A-Za-z]+$//' | grep -viE "$EXAMPLE_EMAIL")"
  [ -z "$real" ] || email_names="$email_names$n
"
done <<EOF
$names
EOF
name_report "email address" "${email_names%
}"

if [ "$found" -eq 0 ]; then
  echo "privacy check passed"
else
  echo "privacy check failed: replace the values above with RFC 5737 addresses, the all-zero UUID or placeholders" >&2
fi
exit "$found"
