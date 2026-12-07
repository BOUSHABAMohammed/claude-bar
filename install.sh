#!/usr/bin/env bash
set -euo pipefail

# ============================================================
#  claude-bar installer
# ============================================================
GITHUB_OWNER="BOUSHABAMohammed"
GITHUB_REPO="claude-bar"
# ============================================================

VERSION="${1:-latest}"
INSTALL_DIR="$HOME/.local/share/claude-bar"
APP_NAME="Claude Bar"
APP_PATH="$HOME/Applications/${APP_NAME}.app"
# Set CLAUDE_BAR_SRC=/path/to/checkout to install from local source (for testing)
LOCAL_SRC="${CLAUDE_BAR_SRC:-}"
LAUNCHAGENT_PLIST="$HOME/Library/LaunchAgents/com.user.claude-bar.plist"

# --- Terminal colours ---
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
NC='\033[0m'

step() { echo -e "\n${GREEN}==>${NC} ${BOLD}$*${NC}"; }
warn() { echo -e "${YELLOW}Warning:${NC} $*"; }
die()  { echo -e "\n${RED}Error:${NC} $*" >&2; exit 1; }

# ============================================================
# 1. Resolve version
# ============================================================
if [[ -n "$LOCAL_SRC" ]]; then
    VERSION="local"
elif [[ "$VERSION" == "latest" ]]; then
    step "Resolving latest release..."
    VERSION=$(
        curl -fsSL \
            "https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/releases/latest" \
        2>/dev/null \
        | grep '"tag_name"' \
        | sed -E 's/.*"([^"]+)".*/\1/'
    ) || true
    [[ -z "$VERSION" ]] && die \
        "No releases found for ${GITHUB_OWNER}/${GITHUB_REPO}.\n\n"   
    echo "   Latest version: ${VERSION}"
fi

# ============================================================
# 2. curl is guaranteed on macOS — sanity-check only
# ============================================================
command -v curl &>/dev/null || die "curl not found. This should never happen on macOS."

# ============================================================
# 3. Ensure uv is available
# ============================================================
if ! command -v uv &>/dev/null; then
    step "Installing uv (Python package manager)..."
    curl -LsSf https://astral.sh/uv/install.sh | sh
    # Add the default uv install location to PATH for the rest of this script
    export PATH="$HOME/.local/bin:$PATH"
    command -v uv &>/dev/null \
        || die "uv installation failed. Install manually: https://docs.astral.sh/uv/getting-started/installation/"
else
    echo "   uv already installed: $(uv --version)"
fi

# ============================================================
# 4. Get the source: download release tarball, or copy a local checkout
# ============================================================
step "Installing claude-bar ${VERSION} to ${INSTALL_DIR}..."
mkdir -p "$INSTALL_DIR"

if [[ -n "$LOCAL_SRC" ]]; then
    echo "   Copying local source from ${LOCAL_SRC}..."
    rsync -a --delete --exclude .git --exclude .venv --exclude build --exclude dist \
        --exclude claude-bar.log "${LOCAL_SRC}/" "$INSTALL_DIR/"
else
TARBALL_URL="https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/archive/refs/tags/${VERSION}.tar.gz"
TMP_TARBALL=$(mktemp /tmp/claude-bar-XXXXXX.tar.gz)
trap 'rm -f "$TMP_TARBALL"' EXIT

echo "   Downloading ${TARBALL_URL}..."
curl -fsSL "$TARBALL_URL" -o "$TMP_TARBALL" \
    || die "Download failed. Verify that version ${VERSION} exists at:\n   https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/releases"

# ============================================================
# 5. Extract (strip GitHub's REPO-VERSION/ prefix)
# ============================================================
echo "   Extracting..."
tar -xzf "$TMP_TARBALL" -C "$INSTALL_DIR" --strip-components=1
fi

# ============================================================
# 6. Strip Gatekeeper quarantine (prevents "unidentified developer" block)
# ============================================================
xattr -r -d com.apple.quarantine "$INSTALL_DIR" 2>/dev/null || true

# ============================================================
# 7. Install Python dependencies
#    uv will download Python 3.12 automatically if needed.
# ============================================================
step "Installing Python dependencies..."
(cd "$INSTALL_DIR" && uv sync --frozen --no-dev)

# ============================================================
# 8. Build "Claude Bar.app" and install it to ~/Applications
#    A dedicated app bundle lets Full Disk Access be granted to
#    claude-bar alone instead of to the shared Python interpreter.
# ============================================================
step "Building ${APP_NAME}.app..."
(cd "$INSTALL_DIR" && ./build_app.sh >"$INSTALL_DIR/build.log" 2>&1) \
    || die "App build failed. See ${INSTALL_DIR}/build.log"

pkill -f "${APP_NAME}.app/Contents/MacOS/" 2>/dev/null || true
pkill -f ".venv/bin/python claude_bar.py" 2>/dev/null || true  # pre-app installs
mkdir -p "$HOME/Applications"
rm -rf "$APP_PATH"
cp -R "$INSTALL_DIR/dist/${APP_NAME}.app" "$APP_PATH"
rm -rf "$INSTALL_DIR/build" "$INSTALL_DIR/dist"
echo "   Installed ${APP_PATH}"

# run.sh is kept so LaunchAgents from older installs keep working
cat > "$INSTALL_DIR/run.sh" << RUNEOF
#!/usr/bin/env bash
# Launcher for claude-bar — re-run the installer to update.
exec "${APP_PATH}/Contents/MacOS/${APP_NAME}" "\$@"
RUNEOF
chmod +x "$INSTALL_DIR/run.sh"

# ============================================================
# 9. Optional: install LaunchAgent (start at login)
# ============================================================
echo ""
AUTOSTART="n"
# </dev/tty forces read to use the terminal even when the script is piped through bash
read -r -p "Start claude-bar automatically at login? [y/N] " AUTOSTART </dev/tty || true
if [[ "$AUTOSTART" == "y" || "$AUTOSTART" == "Y" ]]; then
    step "Installing LaunchAgent..."
    mkdir -p "$HOME/Library/LaunchAgents"

    cat > "$LAUNCHAGENT_PLIST" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.claude-bar</string>

    <key>ProgramArguments</key>
    <array>
        <string>${APP_PATH}/Contents/MacOS/${APP_NAME}</string>
    </array>

    <!-- Start immediately when launchd loads the agent -->
    <key>RunAtLoad</key>
    <true/>

    <!-- Restart only on crash; a normal quit (Cmd-Q) stays quit -->
    <key>KeepAlive</key>
    <dict>
        <key>Crashed</key>
        <true/>
    </dict>

    <!-- Required for AppKit / menu bar apps under launchd -->
    <key>ProcessType</key>
    <string>Interactive</string>

    <!-- launchd does not inherit your shell PATH or HOME -->
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>HOME</key>
        <string>${HOME}</string>
    </dict>

    <key>StandardOutPath</key>
    <string>${INSTALL_DIR}/claude-bar.log</string>
    <key>StandardErrorPath</key>
    <string>${INSTALL_DIR}/claude-bar.log</string>
</dict>
</plist>
EOF

    launchctl unload "$LAUNCHAGENT_PLIST" 2>/dev/null || true
    launchctl load "$LAUNCHAGENT_PLIST"
    echo "   LaunchAgent installed and loaded — claude-bar will start at login."
fi

# ============================================================
# 10. Done
# ============================================================
echo ""
echo -e "${GREEN}${BOLD}✓ claude-bar ${VERSION} installed successfully!${NC}"
echo ""
echo -e "${BOLD}One-time step:${NC} grant Full Disk Access to ${APP_NAME}.app so it can read"
echo "your browser's claude.ai cookie (only this app gets access, not Python):"
echo "   System Settings → Privacy & Security → Full Disk Access → + → ${APP_PATH}"
echo "   (after each update, toggle it off and on again if the menu shows 🔒)"
echo ""
echo "Run it now:"
echo "   open \"$APP_PATH\""
echo ""
echo "To uninstall:"
echo "   launchctl unload ~/Library/LaunchAgents/com.user.claude-bar.plist 2>/dev/null || true"
echo "   rm -rf ~/.local/share/claude-bar ~/Library/LaunchAgents/com.user.claude-bar.plist \"$APP_PATH\""
echo ""
