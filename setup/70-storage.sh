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
}

install_storage_agent() {
  local file="$1" label="$2" path="$3" log="$4" args="$5" trigger="$6" content domain
  domain="gui/$(id -u)"
  content="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$ROOT/bin/storage</string>$args</array>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>$path</string></dict>
<key>StandardOutPath</key><string>$log</string>
<key>StandardErrorPath</key><string>$log</string>
<key>LowPriorityIO</key><true/>
$trigger
</dict></plist>"

  if [ -f "$file" ] && [ "$(cat "$file")" = "$content" ] && launchctl print "$domain/$label" >/dev/null 2>&1; then
    skip "$label"
    return
  fi

  step "$label"
  printf '%s\n' "$content" >"$file"
  launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
  launchctl bootstrap "$domain" "$file"
}
