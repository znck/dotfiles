#!/usr/bin/env bash

# Three launchd agents: `storage link` whenever /Volumes changes (and at login),
# `storage prune` daily, and `storage prune --if-low` every 10 minutes, which
# only reads free space unless it is low. A build can fill the disk well
# within an hour, so the check is frequent enough to act before critical.
setup_storage() {
  local agents="$HOME/Library/LaunchAgents" log="$HOME/Library/Logs/storage.log"
  local path="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

  info "Storage agents"
  mkdir -p "$agents" "$HOME/Library/Logs"

  install_storage_agent "$agents/com.znck.storage-link.plist" "com.znck.storage-link" "$path" "$log" \
    "<string>link</string><string>--quiet</string>" \
    "<key>RunAtLoad</key><true/><key>WatchPaths</key><array><string>/Volumes</string></array><key>ThrottleInterval</key><integer>5</integer>"

  install_storage_agent "$agents/com.znck.storage-prune.plist" "com.znck.storage-prune" "$path" "$log" \
    "<string>prune</string><string>--quiet</string>" \
    "<key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>17</integer></dict>"

  install_storage_agent "$agents/com.znck.storage-prune-low.plist" "com.znck.storage-prune-low" "$path" "$log" \
    "<string>prune</string><string>--if-low</string><string>--quiet</string>" \
    "<key>StartInterval</key><integer>600</integer>"

  setup_runner_storage "$path"
}

# On a Mac that hosts GitHub Actions runners, each runner is a system daemon
# with an account of its own, whose temporary files no other account can read.
# Give each one an hourly `storage prune runner` under that same account.
# Jobs leave gigabytes there and never return to them, so a day idle is enough.
# Writing to /Library/LaunchDaemons needs sudo, asked for only on a change.
setup_runner_storage() {
  local path="$1" daemon user dir home label file content tmp
  for daemon in /Library/LaunchDaemons/actions.runner.*.plist; do
    [ -f "$daemon" ] || continue
    user="$(/usr/libexec/PlistBuddy -c 'Print :UserName' "$daemon" 2>/dev/null)" || continue
    dir="$(/usr/libexec/PlistBuddy -c 'Print :WorkingDirectory' "$daemon" 2>/dev/null)" || continue
    # This account's own agents already cover it, and root must never prune.
    case "$user" in root | "$(id -un)") continue ;; esac
    home="$(dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | awk '{ print $2 }')"
    [ -n "$home" ] || continue

    label="com.znck.storage-runner.$user"
    file="/Library/LaunchDaemons/$label.plist"
    content="$(storage_plist "$label" "$path" "$home/Library/Logs/storage.log" \
      "<string>prune</string><string>runner</string><string>--quiet</string>" \
      "<key>UserName</key><string>$user</string><key>StartInterval</key><integer>3600</integer>" \
      "<key>HOME</key><string>$home</string><key>STORAGE_RUNNER_ROOT</key><string>$dir</string><key>STORAGE_TMP_AGE_DAYS</key><string>1</string>")"
    if [ -f "$file" ] && [ "$(cat "$file")" = "$content" ] && launchctl print "system/$label" >/dev/null 2>&1; then
      skip "$label"
      continue
    fi

    step "$label"
    tmp="$(mktemp)"
    printf '%s\n' "$content" >"$tmp"
    sudo install -o root -g wheel -m 644 "$tmp" "$file"
    rm -f "$tmp"
    sudo launchctl bootout "system/$label" >/dev/null 2>&1 || true
    sudo launchctl bootstrap system "$file"
  done
}

# storage_plist <label> <path> <log> <args> <trigger> [<extra environment>]
storage_plist() {
  local label="$1" path="$2" log="$3" args="$4" trigger="$5" env="${6:-}"
  echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$ROOT/bin/storage</string>$args</array>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>$path</string>$env</dict>
<key>StandardOutPath</key><string>$log</string>
<key>StandardErrorPath</key><string>$log</string>
<key>LowPriorityIO</key><true/>
$trigger
</dict></plist>"
}

install_storage_agent() {
  local file="$1" label="$2" path="$3" log="$4" args="$5" trigger="$6" content domain
  domain="gui/$(id -u)"
  content="$(storage_plist "$label" "$path" "$log" "$args" "$trigger")"

  if [ -f "$file" ] && [ "$(cat "$file")" = "$content" ] && launchctl print "$domain/$label" >/dev/null 2>&1; then
    skip "$label"
    return
  fi

  step "$label"
  printf '%s\n' "$content" >"$file"
  launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
  launchctl bootstrap "$domain" "$file"
}
