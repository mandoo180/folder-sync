# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

A minimal, cross-platform background service that continuously watches a local folder and syncs changes to a remote server using rsync. The daemon uses `fswatch` for real-time file monitoring and `rsync` for efficient file transfer.

## Architecture

### Core Components

- **folder-sync.sh**: Main daemon script (bash) that:
  - Validates configuration and dependencies
  - Performs initial sync on startup
  - Uses `fswatch` in a loop to monitor file changes
  - Triggers `sync_files()` function when changes detected
  - Implements rate limiting (default 3s delay) to prevent sync storms
  - Handles graceful shutdown via signal traps (SIGTERM/SIGINT/SIGHUP)
  - Auto-restarts the watcher if it dies unexpectedly

- **Service Configurations**:
  - `com.foldersync.plist`: macOS launchd service definition
  - `folder-sync.service`: Linux systemd user service definition
  - Both configure environment variables and auto-restart behavior

### Key Configuration Variables

All configured via environment variables (no config files):
- `WATCH_DIR`: Local directory to monitor (default: current directory)
- `REMOTE_HOST`: SSH remote in format `user@server`
- `REMOTE_PATH`: Destination path on remote server
- `PIDFILE`: PID file location (default: `/tmp/folder-sync.pid`)
- `LOGFILE`: Log file location (default: `/tmp/folder-sync.log`)
- `SYNC_DELAY`: Minimum seconds between syncs (default: 3)

### Sync Behavior

The `sync_files()` function (folder-sync.sh:149-179):
- Uses `rsync -az --delete` for incremental syncs
- Default excludes: `.git/`, `*.swp`, `*~`, `.DS_Store`, `node_modules/`
- Custom excludes: Reads patterns from `.syncignore` file in WATCH_DIR (if exists)
- Compression level 6 optimized for slow networks
- SSH options: `-T -c aes128-gcm@openssh.com -o Compression=no -x`
- Trailing slash on source ensures directory contents are synced (not the directory itself)

### Ignore File (.syncignore)

The daemon supports a `.syncignore` file in the WATCH_DIR to define custom exclusion patterns:
- **Format**: One pattern per line (glob-style patterns like rsync --exclude)
- **Comments**: Lines starting with `#` are ignored
- **Empty lines**: Ignored
- **Applied to both**:
  - `rsync` sync operations (as-is glob patterns)
  - `fswatch` monitoring (converted to regex: `*` → `.*`, `?` → `.`)

Example `.syncignore`:
```
# Build artifacts
*.o
*.pyc
__pycache__/
build/
dist/

# Temporary files
*.tmp
*.log

# Large media files
*.mp4
*.mov
```

The `build_exclude_args()` function (folder-sync.sh:78-108) reads this file and merges custom patterns with defaults.
The `build_fswatch_exclude_args()` function (folder-sync.sh:110-147) does the same for fswatch with pattern conversion.

## Testing and Development

### Manual Testing

Run the script directly with environment variables:
```bash
WATCH_DIR=/path/to/watch \
REMOTE_HOST=user@server \
REMOTE_PATH=/remote/path \
./folder-sync.sh
```

Press Ctrl+C to stop. This shows real-time output for debugging.

### Testing .syncignore

1. Create a `.syncignore` file in your WATCH_DIR:
   ```bash
   cat > /path/to/watch/.syncignore << 'EOF'
   # Test patterns
   *.test
   temp/
   EOF
   ```

2. Run the script manually and watch the logs to verify exclusions are applied:
   ```bash
   tail -f /tmp/folder-sync.log
   ```

3. Create test files to verify they're excluded:
   ```bash
   touch /path/to/watch/file.test
   mkdir -p /path/to/watch/temp
   ```

4. These files should not trigger syncs (check logs for "Change detected" messages)

### macOS Service Management

```bash
# After modifying com.foldersync.plist:
cp com.foldersync.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/com.foldersync.plist

# Control:
launchctl start com.foldersync
launchctl stop com.foldersync

# View logs:
tail -f /tmp/folder-sync.log
tail -f /tmp/folder-sync-stdout.log
tail -f /tmp/folder-sync-stderr.log

# Check status:
launchctl list | grep foldersync
ps aux | grep folder-sync
cat /tmp/folder-sync.pid
```

### Linux Service Management

```bash
# After modifying folder-sync.service:
mkdir -p ~/.config/systemd/user/
cp folder-sync.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable folder-sync
systemctl --user start folder-sync

# Control:
systemctl --user start folder-sync
systemctl --user stop folder-sync
systemctl --user restart folder-sync

# View logs:
journalctl --user -u folder-sync -f
# Or:
tail -f /tmp/folder-sync.log
```

## Important Implementation Details

### Signal Handling

The `cleanup()` function (folder-sync.sh:109-134) ensures graceful shutdown:
1. Sets `SHUTDOWN=true` to break the main loop
2. Terminates child processes (fswatch and background sync jobs)
3. Waits up to 30 seconds for clean termination
4. Force kills remaining processes with SIGKILL
5. Removes PID file

### Race Conditions and State

- `LAST_SYNC` global tracks the last sync timestamp for rate limiting
- PID file prevents multiple instances from running
- Background sync jobs (`sync_files &`) allow non-blocking execution
- `fswatch` runs in background with `wait $!` to maintain control

### Platform Differences

The script detects platform via `uname -s` for dependency installation messages. Both macOS and Linux use the same core script but different service managers.

## Configuration File Patterns

When modifying service configurations:

**For .plist files:**
- **CRITICAL**: Must include `PATH` in `EnvironmentVariables` to find fswatch/rsync
  - Apple Silicon: `/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`
  - Intel Mac: `/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`
  - Without PATH, launchd cannot find Homebrew-installed binaries
- Update `ProgramArguments` array if script path changes
- Environment variables are in `EnvironmentVariables` dict
- Use absolute paths for all file references
- `WorkingDirectory` should match the script location

**For .service files:**
- Use `%h` for user home directory (systemd specifier)
- Use `%u` for username (systemd specifier)
- Environment variables use `Environment="KEY=value"` format
- `ExecStart` must be absolute path or use `%h`
- PATH is typically inherited from user environment on systemd

## SSH Requirements

Passwordless authentication required. The daemon does not handle interactive password prompts. Set up with:
```bash
ssh-keygen -t ed25519
ssh-copy-id user@server
```

Test connection manually before running the service.
