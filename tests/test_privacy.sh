#!/bin/bash
# test_privacy — scripts/check-privacy.sh fails on each kind of personal detail it checks
# and passes on the allowed placeholders. Runs the script inside a throwaway git repo.
set -u
cd "$(dirname "$0")/.." || exit 2
SCRIPT="$PWD/scripts/check-privacy.sh"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }

# check TEXT: run check-privacy.sh in a fresh repo whose only file holds TEXT; print its exit status
check() {
  local r="$TMPD/r$RANDOM$RANDOM"
  mkdir -p "$r/scripts" && cp "$SCRIPT" "$r/scripts/"
  printf '%s\n' "$1" > "$r/file.txt"
  (cd "$r" && git init -q && git add -A) || return 99
  /bin/bash "$r/scripts/check-privacy.sh" >/dev/null 2>&1
  echo $?
}

# check_at PATH TEXT: like check, but the only tracked file is at PATH (relative to the repo)
check_at() {
  local r="$TMPD/p$RANDOM$RANDOM"
  mkdir -p "$r/scripts" "$r/$(dirname "$1")" && cp "$SCRIPT" "$r/scripts/"
  printf '%s\n' "$2" > "$r/$1"
  (cd "$r" && git init -q && git add -A) || return 99
  /bin/bash "$r/scripts/check-privacy.sh" >/dev/null 2>&1
  echo $?
}

# check_color TEXT: like check, but the throwaway repo sets color.ui=always in its git config
check_color() {
  local r="$TMPD/c$RANDOM$RANDOM"
  mkdir -p "$r/scripts" && cp "$SCRIPT" "$r/scripts/"
  printf '%s\n' "$1" > "$r/file.txt"
  (cd "$r" && git init -q && git config color.ui always && git add -A) || return 99
  /bin/bash "$r/scripts/check-privacy.sh" >/dev/null 2>&1
  echo $?
}

# output TEXT: like check, but print what the script wrote (stdout and stderr) instead of its exit status
output() {
  local r="$TMPD/o$RANDOM$RANDOM"
  mkdir -p "$r/scripts" && cp "$SCRIPT" "$r/scripts/"
  printf '%s\n' "$1" > "$r/file.txt"
  (cd "$r" && git init -q && git add -A) || return 99
  /bin/bash "$r/scripts/check-privacy.sh" 2>&1
}

# The samples are built from pieces so that this file itself holds no value the check flags.
U="us""er"; AT="@"; IP="192.168"".1.20"; ID="12345678-1234""-1234-1234-123456789abc"
IP10="10.1"".2.3"; IP172="172.16"".0.9"; IP169="169.254"".7.7"

# addresses that are flagged
for text in "created_by: someone <$U${AT}gmail.com>" "mail me at a.b-c${AT}mail.example-isp.tw" \
            "$U${AT}example.com.evil.tw" "$U${AT}example.community" "$U${AT}example.com-foo.tw" "$U${AT}notexample.com"; do
  [ "$(check "$text")" = 1 ] && ok || bad "not flagged: $text"
done
out="$(output "created_by: someone <$U${AT}gmail.com>")"
case "$out" in *"email address:"*"file.txt:1:$U${AT}gmail.com"*) ok ;; *) bad "flagged output lacks the email address: block with file:line:address" ;; esac
# an example domain in the file's path does not hide a real address inside the file
for path in "d/n${AT}example.com" "x${AT}example.org/f.txt"; do
  [ "$(check_at "$path" "$U${AT}gmail.com")" = 1 ] && ok || bad "a path at an example domain hid a real address: $path"
done
case "$(output "contact $U${AT}example.com")" in *"privacy check passed"*) ok ;; *) bad "allowed value did not print privacy check passed" ;; esac

# an example address does not hide a real one on the same line
[ "$(check "a $U${AT}example.com and b $U${AT}gmail.com")" = 1 ] && ok || bad "an example address hid a real one on the same line"
[ "$(check "b $U${AT}gmail.com and a $U${AT}example.com")" = 1 ] && ok || bad "a real address before an example one was not flagged"

# the local part is taken whole
Q="o'ne""il"; BANG="!"
case "$(output "write to $Q${AT}gmail.com")" in *"file.txt:1:$Q${AT}gmail.com"*) ok ;; *) bad "a local part with a single quote was not reported whole" ;; esac
[ "$(check "send $BANG${AT}gmail.com")" = 1 ] && ok || bad "a local part of ! was not flagged"

# case and label boundaries
for text in "$U${AT}EXAMPLE.COM" "x${AT}Sub.Example.Org" "u${AT}host.test123" "u${AT}host.ab.test123" \
            "see u${AT}example.com." "write <u${AT}example.com>, then"; do
  [ "$(check "$text")" = 0 ] && ok || bad "flagged an allowed value: $text"
done
for text in "$U${AT}example.com.evil.tw" "$U${AT}example.community" "see u${AT}gmail.com." "wait u${AT}gmail.com..." "u${AT}gmail.com.. then"; do
  [ "$(check "$text")" = 1 ] && ok || bad "not flagged: $text"
done

# a hyphen right after the address does not hide it, as in the end of an HTML comment
for text in "<!--u${AT}gmail.com-->" "u${AT}gmail.com- then"; do
  [ "$(check "$text")" = 1 ] && ok || bad "not flagged: $text"
done
[ "$(check "<!--u${AT}example.com-->")" = 0 ] && ok || bad "an example address at the end of an HTML comment was flagged"

# bytes that are not valid UTF-8 (Big5, Latin-1) next to a value do not hide it, whatever the locale
UTF8="$(locale -a 2>/dev/null | grep -iE '^(C|en_US)\.utf-?8$' | head -1)"
X=$'\xa4'
for text in "mail u${AT}gmail.com$X" "ip $X$IP" "ip $IP$X" "/home/$U/x$X" "id $X$ID"; do
  [ "$(LC_ALL="${UTF8:-C}" check "$text")" = 1 ] && ok || bad "not flagged next to a byte that is not UTF-8 (locale ${UTF8:-C}): $text"
done

# git colour configuration does not change the result
[ "$(check_color "contact $U${AT}example.com")" = 0 ] && ok || bad "color.ui=always changed the result for an example address"

# allowed values
for text in "contact $U${AT}example.com" "x${AT}sub.example.org" "y${AT}example.net" "Refs #9 @ 3 GB" "user${AT}localhost"; do
  [ "$(check "$text")" = 0 ] && ok || bad "flagged an allowed value: $text"
done

# the address, home path and UUID rules flag and allow
for text in "ip $IP" "ip $IP10" "ip $IP172" "ip $IP169" "/Users/$U/Documents/x" "/home/$U/x" "id $ID"; do
  [ "$(check "$text")" = 1 ] && ok || bad "not flagged: $text"
done
for text in "ip 192.0.2.10" "id 00000000-0000-0000-0000-000000000000"; do
  [ "$(check "$text")" = 0 ] && ok || bad "flagged an allowed value: $text"
done

# not a git work tree
nt="$TMPD/nt$RANDOM"; mkdir -p "$nt/scripts" && cp "$SCRIPT" "$nt/scripts/"
printf 'ip %s\n' "$IP10" > "$nt/file.txt"
ntout="$(cd "$nt" && GIT_CEILING_DIRECTORIES="$TMPD" /bin/bash "$nt/scripts/check-privacy.sh" 2>/dev/null)"; ntrc=$?
[ "$ntrc" = 2 ] && ok || bad "outside a work tree: exit 2 (got $ntrc)"
case "$ntout" in *"privacy check passed"*) bad "outside a work tree: printed passed" ;; *) ok ;; esac

# file names
[ "$(check_at "notes/user${AT}gmail.com.txt" "x")" = 1 ] && ok || bad "a real address in a file name was not flagged"
[ "$(check_at "logs/${IP10}.log" "x")" = 1 ] && ok || bad "a private IPv4 address in a file name was not flagged"
[ "$(check_at "home/$U/x.txt" "x")" = 1 ] && ok || bad "a home path in a file name was not flagged"
[ "$(check_at "$ID.json" "x")" = 1 ] && ok || bad "a UUID in a file name was not flagged"
[ "$(check_at "n${AT}example.com/readme.txt" "x")" = 0 ] && ok || bad "an example address in a file name was flagged"
[ "$(check_at "00000000-0000-0000-0000-000000000000.json" "x")" = 0 ] && ok || bad "the all-zero UUID in a file name was flagged"

echo "test_privacy: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
