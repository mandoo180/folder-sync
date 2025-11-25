#!/bin/bash
# Callback script for fswatch events
# Arguments: $1 is the file path, $2 is the event flags

EVENT_FILE="$1"
LOGFILE="${LOGFILE:-/tmp/folder-sync.log}"
SYNC_FLAG="/tmp/folder-sync-trigger"

# Log the event
echo "$(date '+%Y-%m-%d %H:%M:%S') - Change detected: ${EVENT_FILE}" >> "$LOGFILE"

# Create a trigger file to signal sync needed
touch "$SYNC_FLAG"
