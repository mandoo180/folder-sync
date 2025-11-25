# Folder Sync Daemon

A minimal, cross-platform background service that continuously watches a local folder and syncs changes to a remote server using rsync.

## Features

- Cross-platform: Works on macOS and Linux
- Real-time sync: Uses `fswatch` to detect changes instantly
- Custom ignore patterns: `.syncignore` file support (like `.gitignore`)
- Custom SSH port: Configurable SSH port for remote connections
- Optimized rsync: Compression enabled for slow networks
- Rate limiting: Prevents excessive syncs (3-second delay)
- Signal handling: Graceful shutdown on SIGTERM/SIGINT
- Auto-restart: System service with automatic restart on failure
- Logging: Detailed logs with timestamps

## Prerequisites

### macOS

```bash
brew install fswatch
```

### Linux

```bash
# Debian/Ubuntu
sudo apt-get install fswatch

# RHEL/CentOS/Fedora
sudo yum install fswatch
```

Note: `rsync` is usually pre-installed. If not, install it using the same package manager.

## Configuration

Before installing the service, you must configure the sync parameters:

### For macOS (launchd)

1. Copy the example configuration:
   ```bash
   cp com.foldersync.plist.example com.foldersync.plist
   ```

2. Edit `com.foldersync.plist` and update these values:
   ```xml
   <key>PATH</key>
   <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
   <key>WATCH_DIR</key>
   <string>/path/to/your/local/folder</string>
   <key>REMOTE_HOST</key>
   <string>user@server</string>
   <key>REMOTE_PATH</key>
   <string>/absolute/path/on/remote/server</string>
   <key>SSH_PORT</key>
   <string>22</string>
   ```

3. Update the script path:
   ```xml
   <key>ProgramArguments</key>
   <array>
       <string>/absolute/path/to/folder-sync.sh</string>
   </array>
   ```

**Important Notes:**
- PATH must include `/opt/homebrew/bin` (Apple Silicon) or `/usr/local/bin` (Intel) so launchd can find fswatch and rsync
- REMOTE_PATH must be an absolute path (e.g., `/home/user/folder` not `~/folder`)
- SSH_PORT defaults to 22; change if your server uses a different port

### For Linux (systemd)

1. Copy the example configuration:
   ```bash
   cp folder-sync.service.example folder-sync.service
   ```

2. Edit `folder-sync.service` and update:
   ```ini
   Environment="WATCH_DIR=/path/to/your/local/folder"
   Environment="REMOTE_HOST=user@server"
   Environment="REMOTE_PATH=/absolute/path/on/remote/server"
   Environment="SSH_PORT=22"
   ```

3. Update the `WorkingDirectory` and `ExecStart` paths to match your script location.

## Installation

### macOS (launchd)

1. Copy the plist file to LaunchAgents:
   ```bash
   cp com.foldersync.plist ~/Library/LaunchAgents/
   ```

2. Load the service:
   ```bash
   launchctl load ~/Library/LaunchAgents/com.foldersync.plist
   ```

3. Verify it's running:
   ```bash
   launchctl list | grep foldersync
   ```

### Linux (systemd)

1. Copy the service file:
   ```bash
   mkdir -p ~/.config/systemd/user/
   cp folder-sync.service ~/.config/systemd/user/
   ```

2. Reload systemd and enable the service:
   ```bash
   systemctl --user daemon-reload
   systemctl --user enable folder-sync
   systemctl --user start folder-sync
   ```

3. Verify it's running:
   ```bash
   systemctl --user status folder-sync
   ```

## Usage

### macOS Commands

```bash
# Start
launchctl start com.foldersync

# Stop
launchctl stop com.foldersync

# Restart
launchctl stop com.foldersync && launchctl start com.foldersync

# Unload (disable auto-start)
launchctl unload ~/Library/LaunchAgents/com.foldersync.plist

# View logs
tail -f /tmp/folder-sync.log
```

### Linux Commands

```bash
# Start
systemctl --user start folder-sync

# Stop
systemctl --user stop folder-sync

# Restart
systemctl --user restart folder-sync

# Status
systemctl --user status folder-sync

# Disable auto-start
systemctl --user disable folder-sync

# View logs
journalctl --user -u folder-sync -f
# Or:
tail -f /tmp/folder-sync.log
```

## Manual Testing

You can also run the script manually for testing:

```bash
WATCH_DIR=/path/to/watch \
REMOTE_HOST=user@server \
REMOTE_PATH=/remote/path \
./folder-sync.sh
```

Press `Ctrl+C` to stop.

## SSH Setup

For passwordless sync, set up SSH key authentication:

```bash
# Generate SSH key if you don't have one
ssh-keygen -t ed25519

# Copy to remote server (use -p flag if custom port)
ssh-copy-id -p 10022 user@server

# Test connection
ssh -p 10022 user@server
```

## Custom Exclusions

### Using .syncignore file (Recommended)

Create a `.syncignore` file in your watched directory to define custom exclusion patterns:

```bash
# Example .syncignore
# Build artifacts
*.o
*.pyc
__pycache__/
build/
dist/

# Temporary files
*.tmp
*.log

# Large files
*.mp4
*.iso
```

See `.syncignore.example` for a comprehensive template.

**Notes:**
- One pattern per line (glob-style like `.gitignore`)
- Lines starting with `#` are comments
- Empty lines are ignored
- Default excludes (`.git/`, `*.swp`, `*~`, `.DS_Store`, `node_modules/`) are always applied

## Troubleshooting

### "Missing required commands: fswatch" on macOS

If you see this error in `/tmp/folder-sync.log` even though you installed fswatch with Homebrew:

1. The issue is that launchd can't find fswatch because PATH is not set
2. Edit your plist file and ensure PATH is in EnvironmentVariables:
   ```xml
   <key>PATH</key>
   <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
   ```
3. Reload the service:
   ```bash
   launchctl unload ~/Library/LaunchAgents/com.foldersync.plist
   launchctl load ~/Library/LaunchAgents/com.foldersync.plist
   ```

### Check if the process is running

```bash
ps aux | grep folder-sync
# Or check PID file:
cat /tmp/folder-sync.pid
```

### View logs

```bash
tail -f /tmp/folder-sync.log
```

### Dependency check

The script will automatically check for dependencies and show installation instructions if missing.

### Test rsync connection

```bash
rsync -avz /tmp/ user@server:/tmp/test/
```

### Debug mode

Run the script manually to see real-time output:

```bash
WATCH_DIR=$(pwd) \
REMOTE_HOST=user@server \
REMOTE_PATH=/remote/path \
./folder-sync.sh
```

## Performance Tuning

### For fast networks

Edit `folder-sync.sh` and change:

```bash
--compress-level=6    # Change to 0 or 1
```

### Adjust sync delay

Change `SYNC_DELAY` environment variable (default: 3 seconds):

```bash
Environment="SYNC_DELAY=5"
```

## Uninstall

### macOS

```bash
launchctl unload ~/Library/LaunchAgents/com.foldersync.plist
rm ~/Library/LaunchAgents/com.foldersync.plist
```

### Linux

```bash
systemctl --user stop folder-sync
systemctl --user disable folder-sync
rm ~/.config/systemd/user/folder-sync.service
systemctl --user daemon-reload
```

## File Descriptions

- `folder-sync.sh` - Main sync daemon script
- `fswatch-callback.sh` - Callback script for fswatch events (internal use)
- `folder-sync.service.example` - Linux systemd service configuration template
- `com.foldersync.plist.example` - macOS launchd service configuration template
- `.syncignore.example` - Example ignore patterns file
- `.syncignore` - Your custom ignore patterns (create in WATCH_DIR)
- `README.md` - This file
- `CLAUDE.md` - Developer documentation for Claude Code
