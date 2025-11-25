#!/bin/bash
#
# Cross-platform folder sync daemon
# Watches a local folder and syncs to remote server using rsync
#
# Usage:
#   WATCH_DIR=/path/to/watch REMOTE_HOST=user@server REMOTE_PATH=/remote/path ./folder-sync.sh
#

set -euo pipefail

# Configuration (can be overridden by environment variables)
WATCH_DIR="${WATCH_DIR:-$(pwd)}"
REMOTE_HOST="${REMOTE_HOST:-}"
REMOTE_PATH="${REMOTE_PATH:-}"
SSH_PORT="${SSH_PORT:-22}"
PIDFILE="${PIDFILE:-/tmp/folder-sync.pid}"
LOGFILE="${LOGFILE:-/tmp/folder-sync.log}"
SYNC_DELAY="${SYNC_DELAY:-3}"

# Globals
SHUTDOWN=false
LAST_SYNC=0

# Logging
log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $*" | tee -a "$LOGFILE"
}

# Check dependencies
check_dependencies() {
    local missing=()

    if ! command -v rsync >/dev/null 2>&1; then
        missing+=("rsync")
    fi

    if ! command -v fswatch >/dev/null 2>&1; then
        missing+=("fswatch")
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        log "ERROR: Missing required commands: ${missing[*]}"
        log ""
        log "Install with:"

        case "$(uname -s)" in
            Darwin*)
                log "  brew install ${missing[*]}"
                ;;
            Linux*)
                log "  # Debian/Ubuntu:"
                log "  sudo apt-get install ${missing[*]}"
                log ""
                log "  # RHEL/CentOS/Fedora:"
                log "  sudo yum install ${missing[*]}"
                ;;
        esac
        exit 1
    fi
}

# Validate configuration
validate_config() {
    if [ -z "$REMOTE_HOST" ] || [ -z "$REMOTE_PATH" ]; then
        log "ERROR: REMOTE_HOST and REMOTE_PATH must be set"
        log ""
        log "Usage:"
        log "  WATCH_DIR=/path/to/watch REMOTE_HOST=user@server REMOTE_PATH=/remote/path $0"
        exit 1
    fi

    if [ ! -d "$WATCH_DIR" ]; then
        log "ERROR: Watch directory does not exist: $WATCH_DIR"
        exit 1
    fi
}

# Build exclude arguments from .syncignore file
build_exclude_args() {
    local exclude_args=()
    local ignore_file="$WATCH_DIR/.syncignore"

    # Default excludes (always applied)
    exclude_args+=(
        "--exclude=.git/"
        "--exclude=*.swp"
        "--exclude=*~"
        "--exclude=.DS_Store"
        "--exclude=node_modules/"
    )

    # Read custom excludes from .syncignore if it exists
    if [ -f "$ignore_file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            # Skip empty lines and comments
            [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue

            # Trim whitespace
            line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

            # Add as exclude argument
            [ -n "$line" ] && exclude_args+=("--exclude=$line")
        done < "$ignore_file"
    fi

    # Return the array
    printf '%s\n' "${exclude_args[@]}"
}

# Build fswatch exclude arguments from .syncignore file
build_fswatch_exclude_args() {
    local exclude_args=()
    local ignore_file="$WATCH_DIR/.syncignore"

    # Default excludes (regex patterns for fswatch)
    exclude_args+=(
        "-e" "\.git/"
        "-e" "\.swp$"
        "-e" "~$"
        "-e" "\.DS_Store"
        "-e" "node_modules/"
    )

    # Read custom excludes from .syncignore if it exists
    if [ -f "$ignore_file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            # Skip empty lines and comments
            [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue

            # Trim whitespace
            line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

            if [ -n "$line" ]; then
                # Convert glob-like patterns to regex for fswatch
                # Simple conversion: * -> .*, ? -> ., etc.
                local regex_pattern="$line"
                regex_pattern="${regex_pattern//\*/.*}"
                regex_pattern="${regex_pattern//\?/.}"

                exclude_args+=("-e" "$regex_pattern")
            fi
        done < "$ignore_file"
    fi

    # Return the array
    printf '%s\n' "${exclude_args[@]}"
}

# Sync function
sync_files() {
    local current_time=$(date +%s)
    local time_since_last=$((current_time - LAST_SYNC))

    # Rate limiting
    if [ $time_since_last -lt $SYNC_DELAY ]; then
        return
    fi

    log "Syncing $WATCH_DIR → $REMOTE_HOST:$REMOTE_PATH"

    # Build exclude arguments dynamically
    local exclude_args=()
    while IFS= read -r arg; do
        exclude_args+=("$arg")
    done < <(build_exclude_args)

    if rsync -az \
        --delete \
        "${exclude_args[@]}" \
        --compress-level=6 \
        -e "ssh -T -c aes128-gcm@openssh.com -o Compression=no -x -p $SSH_PORT" \
        "$WATCH_DIR/" \
        "$REMOTE_HOST:$REMOTE_PATH/"; then
        log "✓ Sync completed"
        LAST_SYNC=$(date +%s)
    else
        log "✗ Sync failed (exit code: $?)"
    fi
}

# Cleanup function
cleanup() {
    log "Received shutdown signal, cleaning up..."
    SHUTDOWN=true

    # Kill child processes
    local pids=$(jobs -p 2>/dev/null)
    if [ -n "$pids" ]; then
        log "Terminating child processes: $pids"
        kill -TERM $pids 2>/dev/null || true

        # Wait up to 30 seconds
        for i in {1..30}; do
            pids=$(jobs -p 2>/dev/null)
            [ -z "$pids" ] && break
            sleep 1
        done

        # Force kill remaining
        pids=$(jobs -p 2>/dev/null)
        [ -n "$pids" ] && kill -9 $pids 2>/dev/null || true
    fi

    [ -f "$PIDFILE" ] && rm -f "$PIDFILE"
    log "Shutdown complete"
    exit 0
}

# Main function
main() {
    log "=== Starting folder sync daemon ==="
    log "Watching: $WATCH_DIR"
    log "Remote: $REMOTE_HOST:$REMOTE_PATH"
    log "PID: $$"

    validate_config
    check_dependencies

    # Check if already running
    if [ -f "$PIDFILE" ]; then
        local old_pid=$(cat "$PIDFILE")
        if ps -p "$old_pid" >/dev/null 2>&1; then
            log "ERROR: Already running with PID $old_pid"
            exit 1
        fi
        rm -f "$PIDFILE"
    fi

    echo $$ > "$PIDFILE"

    # Setup signal handlers
    trap cleanup SIGTERM SIGINT SIGHUP

    # Initial sync
    log "Performing initial sync..."
    sync_files

    # Main watch loop
    log "Starting file watcher..."

    # Start fswatch and write to a file to avoid pipe buffering issues
    local events_file="/tmp/folder-sync-events-$$"
    : > "$events_file"  # Create empty file

    # Start fswatch writing to file (with simple excludes)
    fswatch -e "\.git/" -e "\.swp$" -e "~$" -e "\.DS_Store" -e "node_modules/" \
        "$WATCH_DIR" >> "$events_file" 2>>"$LOGFILE" &
    local fswatch_pid=$!
    log "fswatch started with PID $fswatch_pid"

    # Poll the events file
    local last_line_count=0
    while [ "$SHUTDOWN" = false ]; do
        if [ -f "$events_file" ]; then
            local current_line_count=$(wc -l < "$events_file" 2>/dev/null || echo 0)
            if [ "$current_line_count" -gt "$last_line_count" ]; then
                # New events detected
                tail -n +$((last_line_count + 1)) "$events_file" 2>/dev/null | while IFS= read -r event; do
                    [ -n "$event" ] && log "Change detected: ${event#$WATCH_DIR/}"
                done
                last_line_count=$current_line_count

                # Trigger sync
                sync_files &
            fi
        fi
        sleep "$SYNC_DELAY"
    done

    # Cleanup
    kill $fswatch_pid 2>/dev/null || true
    rm -f "$events_file"
}

main "$@"
