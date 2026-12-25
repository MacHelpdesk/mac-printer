#!/bin/bash
# Tests for plugin/scripts/install-autoswitch.sh
#
# HOME points at a temp directory, so nothing in the real home is read or written, and
# launchctl is replaced by a stand-in that only records its arguments: no agent is loaded.
#
# Usage: bash tests/test_install.sh   (from the repo root)

set -u

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO_ROOT/plugin/scripts/install-autoswitch.sh"

pass=0
fail=0

ok()   { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf 'FAIL %s\n     %s\n' "$1" "$2"; }
assert_eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2] got [$3]"; fi; }

setup() {
  T="$(mktemp -d)"
  REAL_HOME="$HOME"
  export HOME="$T/home"
  mkdir -p "$HOME"
  CONF="$HOME/.config/mac-printer/printers.conf"
  OLD_CONF="$HOME/.config/mac-printer-setup/printers.conf"
  APP="$HOME/Library/Application Support/mac-printer"
  OLD_APP="$HOME/Library/Application Support/mac-printer-setup"
  PLIST="$HOME/Library/LaunchAgents/io.github.machelpdesk.printer-autoswitch.plist"
  REAL_PATH="$PATH"
  mkdir -p "$T/bin"
  # `print` answers 1: the agent is not loaded
  printf '#!/bin/bash\necho "$*" >> "%s/launchctl.log"\n[ "$1" != print ]\n' "$T" > "$T/bin/launchctl"
  chmod 755 "$T/bin/launchctl"
  export PATH="$T/bin:$PATH"
}
teardown() { export HOME="$REAL_HOME" PATH="$REAL_PATH"; rm -rf "$T"; }

# what 0.1.0, under the old name, left on a Mac
old_install() {
  mkdir -p "$(dirname "$OLD_CONF")/records" "$OLD_APP" "$(dirname "$PLIST")" "$HOME/Library/Logs"
  printf "$1" > "$OLD_CONF"
  echo note > "$(dirname "$OLD_CONF")/records/a.md"
  echo old > "$OLD_APP/printer-autoswitch.sh"
  echo "old log" > "$HOME/Library/Logs/mac-printer-setup.log"
  printf '<string>%s</string>\n' "$OLD_APP/printer-autoswitch.sh" > "$PLIST"
}
there() { if [ -e "$1" ]; then echo yes; else echo no; fi; }

install_rc() { bash "$SCRIPT" install >/dev/null 2>&1; echo $?; }
agent_file_count() { ls "$HOME/Library/LaunchAgents" 2>/dev/null | wc -l | tr -d ' '; }
write_conf() { mkdir -p "$(dirname "$CONF")"; printf "$1" > "$CONF"; }

# 1. no config -> install refuses with 2 and writes no agent
setup
assert_eq "1 install without a config" 2 "$(install_rc)"
assert_eq "1 no agent file written" 0 "$(agent_file_count)"
teardown

# 2. init-config writes a template that has no usable line -> install still refuses
setup
bash "$SCRIPT" init-config >/dev/null 2>&1
if [ -s "$CONF" ]; then ok "2 init-config writes the template"; else bad "2 init-config writes the template" "missing or empty"; fi
assert_eq "2 install with the untouched template" 2 "$(install_rc)"
teardown

# 3. init-config never overwrites an existing config
setup
write_conf 'Home_Printer 192.0.2.10\n'
bash "$SCRIPT" init-config >/dev/null 2>&1
assert_eq "3 existing config kept" "Home_Printer 192.0.2.10" "$(cat "$CONF")"
teardown

# 4. lines the switch script would not use -> install refuses
#    (a queue with only a comment after it, a queue with no host, comments, blank lines)
setup
write_conf 'Home_Printer # at home\n'
assert_eq "4 queue followed only by a comment" 2 "$(install_rc)"
write_conf 'Home_Printer\n'
assert_eq "4 queue without a host" 2 "$(install_rc)"
write_conf '# Home_Printer 192.0.2.10\n\n   \n'
assert_eq "4 only comments and blank lines" 2 "$(install_rc)"
assert_eq "4 no agent file written" 0 "$(agent_file_count)"
teardown

# 5. unknown subcommand -> usage, exit 64
setup
bash "$SCRIPT" nonsense >/dev/null 2>&1
assert_eq "5 unknown subcommand" 64 "$?"
teardown

# 6. installed under the old name (0.1.0): install moves the settings, replaces the copy,
#    and points the agent at it
setup
old_install 'Home_Printer 192.0.2.10\n'
out="$(bash "$SCRIPT" install 2>&1)"
assert_eq "6 install succeeds" 0 "$?"
assert_eq "6 printer list moved" "Home_Printer 192.0.2.10" "$(cat "$CONF" 2>/dev/null)"
assert_eq "6 the rest of the folder moved with it" note "$(cat "$HOME/.config/mac-printer/records/a.md" 2>/dev/null)"
assert_eq "6 old settings folder gone" no "$(there "$HOME/.config/mac-printer-setup")"
assert_eq "6 old log moved" "old log" "$(cat "$HOME/Library/Logs/mac-printer.log" 2>/dev/null)"
assert_eq "6 new copy in place" yes "$(there "$APP/printer-autoswitch.sh")"
assert_eq "6 old copy gone" no "$(there "$OLD_APP")"
assert_eq "6 agent points at the new copy" 1 "$(grep -c "Application Support/mac-printer/printer-autoswitch.sh" "$PLIST")"
assert_eq "6 agent does not name the old folder" 0 "$(grep -c "mac-printer-setup" "$PLIST")"
case "$out" in *"moved"*".config/mac-printer-setup"*) ok "6 says what it moved" ;; *) bad "6 says what it moved" "$out" ;; esac
teardown

# 7. both folders exist: neither is touched, the new one is used, and the user is told
setup
old_install 'Old_Printer 192.0.2.10\n'
write_conf 'New_Printer 198.51.100.20\n'
out="$(bash "$SCRIPT" install 2>&1)"
assert_eq "7 new list kept" "New_Printer 198.51.100.20" "$(cat "$CONF")"
assert_eq "7 old list kept" "Old_Printer 192.0.2.10" "$(cat "$OLD_CONF" 2>/dev/null)"
case "$out" in *"left as it is"*".config/mac-printer-setup"*) ok "7 says the old folder is still there" ;; *) bad "7 says the old folder is still there" "$out" ;; esac
teardown

# 8. the old list has no usable line: install refuses and leaves the old install as it was
setup
old_install '# Home_Printer 192.0.2.10\n'
assert_eq "8 install refuses" 2 "$(install_rc)"
assert_eq "8 old settings untouched" yes "$(there "$OLD_CONF")"
assert_eq "8 old copy untouched" yes "$(there "$OLD_APP/printer-autoswitch.sh")"
assert_eq "8 launchd not touched" no "$(there "$T/launchctl.log")"
teardown

# 9. init-config with only the old folder: no template, or install would find two lists
setup
old_install 'Home_Printer 192.0.2.10\n'
bash "$SCRIPT" init-config >/dev/null 2>&1
assert_eq "9 no template written" no "$(there "$CONF")"
assert_eq "9 old list kept" yes "$(there "$OLD_CONF")"
teardown

# 10. uninstall removes the agent and the copy made under the old name, and keeps the settings
setup
old_install 'Home_Printer 192.0.2.10\n'
bash "$SCRIPT" uninstall >/dev/null 2>&1
assert_eq "10 agent file gone" no "$(there "$PLIST")"
assert_eq "10 old copy gone" no "$(there "$OLD_APP")"
assert_eq "10 old settings kept" yes "$(there "$OLD_CONF")"
teardown

# 11. a fresh install under the new name
setup
write_conf 'Home_Printer 192.0.2.10\n'
assert_eq "11 install succeeds" 0 "$(install_rc)"
assert_eq "11 copy in place" yes "$(there "$APP/printer-autoswitch.sh")"
assert_eq "11 nothing created under the old name" "no no" "$(there "$OLD_APP") $(there "$HOME/.config/mac-printer-setup")"
teardown

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
