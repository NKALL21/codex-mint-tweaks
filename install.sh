#!/usr/bin/env bash
# Codex Desktop Linux — Mint performance & Computer Use installer.
#
# Run on a fresh Linux Mint box AFTER you've installed codex-desktop
# (https://github.com/ilysenko/codex-desktop-linux). This script applies:
#
#   1. ydotool + ydotoold (Computer Use input synthesis)
#   2. systemd unit for ydotoold (Ubuntu 24.04 / Mint 22.x ships it without one)
#   3. Adds current user to the `input` group
#   4. Enables GNOME accessibility for AT-SPI tree extraction
#   5. Disables the codex-update-manager.service background daemon
#   6. Webview JS/CSS patches that mitigate known OpenAI upstream CPU bugs
#      (issues #17394, #16857, #11877, #16849)
#   7. Installs ~/.local/bin/codex-desktop-capped that runs Codex inside a
#      systemd cgroup with a 200% CPU cap + nice -n 5 + IOWeight=10 + 4G memHigh
#   8. User-local desktop entry override so the application menu uses the cap
#   9. Sets ~/.config/codex-desktop/settings.json to enable the Computer Use UI
#  10. Optionally wipes the Electron profile and Codex CLI history (--wipe-profile)
#
# Usage:
#   ./install.sh                 # install + patch
#   ./install.sh --wipe-profile  # also wipe profile (preserves auth/config/AGENTS.md/memories)
#   ./install.sh --reapply       # re-run patches after a codex-desktop package upgrade
#   ./install.sh --uninstall     # remove everything we added (best-effort)
#
# Re-run anytime. Idempotent.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="/opt/codex-desktop"
WEBVIEW_DIR="${APP_ROOT}/content/webview"
ASSETS_DIR="${WEBVIEW_DIR}/assets"
USER_BIN="${HOME}/.local/bin"
USER_APPS="${HOME}/.local/share/applications"
USER_CFG="${HOME}/.config/codex-desktop"
BACKUP_DIR="${HOME}/codex-profile-backup-$(date +%Y%m%d)"

WIPE_PROFILE=0
REAPPLY=0
UNINSTALL=0
for arg in "$@"; do
    case "$arg" in
        --wipe-profile) WIPE_PROFILE=1 ;;
        --reapply)      REAPPLY=1 ;;
        --uninstall)    UNINSTALL=1 ;;
        -h|--help)
            sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's|^# \{0,1\}||'
            exit 0
            ;;
        *) echo "Unknown arg: $arg" >&2; exit 2 ;;
    esac
done

log()  { printf '\033[1;34m[*]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; }

require_app() {
    if [[ ! -d "$APP_ROOT" ]]; then
        fail "$APP_ROOT not found. Install codex-desktop first."
        fail "  https://github.com/ilysenko/codex-desktop-linux"
        exit 1
    fi
}

uninstall_all() {
    log "Uninstalling tweaks..."
    sudo systemctl disable --now ydotoold 2>/dev/null || true
    sudo rm -f /etc/systemd/system/ydotoold.service
    sudo systemctl daemon-reload || true
    rm -f "${USER_BIN}/codex-desktop-capped"
    rm -f "${USER_APPS}/codex-desktop.desktop"
    sudo rm -f "${WEBVIEW_DIR}/codex-anim-fix.css"
    sudo rm -f /usr/local/bin/codex-patch-stable-metadata.sh
    if [[ -f "${WEBVIEW_DIR}/index.html" ]]; then
        sudo sed -i '/codex-anim-fix.css/d' "${WEBVIEW_DIR}/index.html"
    fi
    for f in "${ASSETS_DIR}"/*.bak; do
        [[ -f "$f" ]] || continue
        original="${f%.bak}"
        sudo cp "$f" "$original" || true
        sudo rm -f "$f"
    done
    if [[ -f "${WEBVIEW_DIR}/index.html.bak" ]]; then
        sudo cp "${WEBVIEW_DIR}/index.html.bak" "${WEBVIEW_DIR}/index.html" || true
    fi
    ok "Uninstall complete (auth/config/profile data NOT touched)"
    exit 0
}

[[ "$UNINSTALL" -eq 1 ]] && uninstall_all

require_app

# ---------- 1. apt deps ----------
if [[ "$REAPPLY" -ne 1 ]]; then
    log "Installing apt packages (ydotool, ydotoold, at-spi2-core)..."
    sudo apt-get update -qq
    sudo apt-get install -y -qq ydotool ydotoold at-spi2-core
    ok "apt deps installed"
fi

# ---------- 2. ydotoold systemd unit ----------
if [[ ! -f /etc/systemd/system/ydotoold.service ]]; then
    log "Installing ydotoold systemd unit (Ubuntu/Mint don't ship one)..."
    sudo cp "${REPO_DIR}/patches/ydotoold.service" /etc/systemd/system/ydotoold.service
    sudo systemctl daemon-reload
    sudo systemctl enable --now ydotoold
    ok "ydotoold service active"
else
    sudo systemctl enable --now ydotoold 2>/dev/null || true
    ok "ydotoold already configured"
fi

# ---------- 3. input group ----------
if ! id "$USER" | grep -qE '\binput\b'; then
    log "Adding $USER to input group (log out + back in for it to activate)..."
    sudo usermod -aG input "$USER"
    warn "Re-login required for /dev/uinput access"
else
    ok "$USER is in input group"
fi

# ---------- 4. GNOME accessibility (works on Cinnamon too) ----------
if [[ -x "${APP_ROOT}/resources/plugins/openai-bundled/plugins/computer-use/bin/codex-computer-use-linux" ]]; then
    log "Enabling AT-SPI accessibility tree (Computer Use prerequisite)..."
    "${APP_ROOT}/resources/plugins/openai-bundled/plugins/computer-use/bin/codex-computer-use-linux" setup >/dev/null 2>&1 || \
        warn "AT-SPI setup returned non-zero; check manually with 'codex-computer-use-linux doctor'"
    ok "AT-SPI ready"
else
    warn "Computer Use binary not found; skipping AT-SPI setup"
fi

# ---------- 5. disable update-manager ----------
log "Disabling codex-update-manager.service (background daemon)..."
systemctl --user disable --now codex-update-manager.service 2>/dev/null || true
ok "update-manager disabled (re-disable after every package upgrade)"

# ---------- 6. webview patches ----------
log "Applying webview JS/CSS patches..."
"${REPO_DIR}/patches/apply-webview-patches.sh"

# ---------- 7. cap wrapper ----------
log "Installing CPU-cap launcher wrapper..."
mkdir -p "$USER_BIN"
cp "${REPO_DIR}/bin/codex-desktop-capped" "${USER_BIN}/codex-desktop-capped"
chmod +x "${USER_BIN}/codex-desktop-capped"
ok "wrapper at ${USER_BIN}/codex-desktop-capped"

# ---------- 8. user-local desktop entry override ----------
log "Overriding application-menu launcher to use the cap..."
mkdir -p "$USER_APPS"
if [[ -f /usr/share/applications/codex-desktop.desktop ]]; then
    cp /usr/share/applications/codex-desktop.desktop "${USER_APPS}/codex-desktop.desktop"
    sed -i "s|/usr/bin/codex-desktop %u|${USER_BIN}/codex-desktop-capped %u|" "${USER_APPS}/codex-desktop.desktop"
    ok "${USER_APPS}/codex-desktop.desktop written"
else
    warn "/usr/share/applications/codex-desktop.desktop missing — skipping override"
fi

# ---------- 9. Computer Use UI setting ----------
mkdir -p "$USER_CFG"
if [[ ! -f "${USER_CFG}/settings.json" ]]; then
    log "Writing settings.json with Computer Use UI enabled..."
    printf '{\n  "codex-linux-computer-use-ui-enabled": true\n}\n' > "${USER_CFG}/settings.json"
    ok "settings.json created"
else
    if ! grep -q "codex-linux-computer-use-ui-enabled" "${USER_CFG}/settings.json"; then
        warn "settings.json exists but doesn't enable Computer Use UI; leaving as-is. Edit manually if wanted."
    else
        ok "settings.json already configured"
    fi
fi

# ---------- 10. optional profile wipe ----------
if [[ "$WIPE_PROFILE" -eq 1 ]]; then
    log "Wiping profile (preserving auth/config/AGENTS.md/memories/skills/plugins)..."
    mkdir -p "$BACKUP_DIR"
    [[ -f "${HOME}/.codex/auth.json" ]]   && cp "${HOME}/.codex/auth.json" "$BACKUP_DIR/"
    [[ -f "${HOME}/.codex/config.toml" ]] && cp "${HOME}/.codex/config.toml" "$BACKUP_DIR/"
    [[ -f "${HOME}/.codex/AGENTS.md" ]]   && cp "${HOME}/.codex/AGENTS.md" "$BACKUP_DIR/"
    rm -rf "${HOME}/.config/Codex"
    cd "${HOME}/.codex" 2>/dev/null && rm -rf \
        sessions session_index.jsonl sqlite \
        state_5.sqlite* .codex-global-state.json* \
        history.jsonl logs_2.sqlite* cache \
        shell_snapshots tmp .tmp \
        models_cache.json external_agent_session_imports.json \
        installation_id log pets 2>/dev/null || true
    ok "Profile wiped. Backup of preserved files: $BACKUP_DIR"
fi

echo
ok "All done."
echo
echo "  Launch Codex via the application menu, or:"
echo "    ${USER_BIN}/codex-desktop-capped &"
echo
echo "  After every codex-desktop package upgrade, run:"
echo "    ${REPO_DIR}/install.sh --reapply"
echo
echo "  Verify Computer Use any time:"
echo "    ${APP_ROOT}/resources/plugins/openai-bundled/plugins/computer-use/bin/codex-computer-use-linux doctor"
