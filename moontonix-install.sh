#!/usr/bin/env bash
#!/usr/bin/env bash
#
# MooTonix - Automatic Palworld Dedicated Server Installer
# Ubuntu 2026
#

set -Eeuo pipefail

# ================= CONFIGURATION =================

SERVER_NAME="MooTonix"
SERVER_DESCRIPTION="Welcome to MooTonix!"
SERVER_USER="moomoovoid"

INSTALL_DIR="/home/moomoovoid/MooTonix"
STEAM_APP_ID="2394010"

GAME_PORT="8211"
QUERY_PORT="27015"
MAX_PLAYERS="32"

SERVICE="palworld"

# =================================================

GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

info() {
    echo -e "${BLUE}[INFO]${NC} $*"
}

ok() {
    echo -e "${GREEN}[OK]${NC} $*"
}

fail() {
    echo -e "${RED}[ERROR]${NC} $*" >&2
    exit 1
}

# ================= ROOT =================

if [[ $EUID -ne 0 ]]; then
    exec sudo -E bash "$0" "$@"
fi

# ================= CHECKS =================

[[ -f /etc/os-release ]] || fail "Cannot detect Linux distribution."

source /etc/os-release

[[ "$ID" == "ubuntu" ]] || fail "This installer currently targets Ubuntu."

id "$SERVER_USER" >/dev/null 2>&1 || fail "User $SERVER_USER does not exist."

STEAMCMD="$(command -v steamcmd || true)"

if [[ -z "$STEAMCMD" ]]; then
    for path in /usr/games/steamcmd /usr/bin/steamcmd /usr/local/bin/steamcmd; do
        if [[ -x "$path" ]]; then
            STEAMCMD="$path"
            break
        fi
    done
fi

[[ -n "$STEAMCMD" ]] || fail "SteamCMD is not installed or not in PATH."

[[ "$(uname -m)" == "x86_64" ]] || fail "64-bit x86 Linux required."

if grep -qiE 'Microsoft|WSL' /proc/version 2>/dev/null; then
    fail "WSL is unsupported."
fi

# ================= DEPENDENCIES =================

info "Installing dependencies..."

export DEBIAN_FRONTEND=noninteractive

dpkg --add-architecture i386
apt-get update

apt-get install -y \
    curl \
    tar \
    gzip \
    ca-certificates \
    lib32gcc-s1 \
    lib32stdc++6 \
    lib32z1 \
    ufw

ok "Dependencies installed."

# ================= DIRECTORY =================

info "Preparing MooTonix..."

mkdir -p "$INSTALL_DIR"

chown "$SERVER_USER:$SERVER_USER" "$INSTALL_DIR"

# ================= DOWNLOAD =================

info "Downloading Palworld Dedicated Server..."

runuser -u "$SERVER_USER" -- \
    env HOME="/home/$SERVER_USER" \
    "$STEAMCMD" \
    +@sSteamCmdForcePlatformType linux \
    +force_install_dir "$INSTALL_DIR" \
    +login anonymous \
    +app_update "$STEAM_APP_ID" validate \
    +quit

[[ -f "$INSTALL_DIR/PalServer.sh" ]] || fail "PalServer.sh missing after download."

chmod +x "$INSTALL_DIR/PalServer.sh"

chown -R "$SERVER_USER:$SERVER_USER" "$INSTALL_DIR"

ok "Palworld downloaded."

# ================= CONFIGURATION =================

info "Creating server configuration..."

CONFIG_DIR="$INSTALL_DIR/Pal/Saved/Config/LinuxServer"
CONFIG_FILE="$CONFIG_DIR/PalWorldSettings.ini"

mkdir -p "$CONFIG_DIR"

if [[ ! -f "$CONFIG_FILE" ]]; then
    echo '[/Script/Pal.PalGameWorldSettings]
OptionSettings=(' > "$CONFIG_FILE"

    cat >> "$CONFIG_FILE" <<EOF
ServerName="$SERVER_NAME",
ServerDescription="$SERVER_DESCRIPTION",
ServerPlayerMaxNum=$MAX_PLAYERS,
PublicPort=$GAME_PORT,
PublicIP="",
Publiclobby=True,
bUseAuth=True
)
EOF
fi

chown -R "$SERVER_USER:$SERVER_USER" "$INSTALL_DIR"

# ================= FIREWALL =================

info "Configuring UFW..."

# Preserve remote SSH access before enabling UFW.
if command -v sshd >/dev/null 2>&1 || systemctl is-active --quiet ssh; then
    ufw allow OpenSSH || true
fi

ufw allow "$GAME_PORT/udp"
ufw allow "$QUERY_PORT/udp"

if ! ufw status | grep -q "Status: active"; then
    ufw --force enable
fi

ok "Firewall configured."

# ================= SYSTEMD =================

info "Creating systemd service..."

cat > "/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=MooTonix Palworld Dedicated Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVER_USER
Group=$SERVER_USER
WorkingDirectory=$INSTALL_DIR
Environment=HOME=/home/$SERVER_USER
Environment=SteamAppId=$STEAM_APP_ID

ExecStart=/bin/bash $INSTALL_DIR/PalServer.sh

Restart=on-failure
RestartSec=15
KillSignal=SIGINT
TimeoutStopSec=120
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "$SERVICE"

# ================= UPDATE COMMAND =================

info "Installing update command..."

cat > /usr/local/bin/moontonix-update <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

if [[ $EUID -ne 0 ]]; then
    exec sudo -E "$0" "$@"
fi

systemctl stop palworld || true

runuser -u moomoovoid -- \
    env HOME=/home/moomoovoid \
    steamcmd \
    +@sSteamCmdForcePlatformType linux \
    +force_install_dir /home/moomoovoid/MooTonix \
    +login anonymous \
    +app_update 2394010 validate \
    +quit

chown -R moomoovoid:moomoovoid /home/moomoovoid/MooTonix

systemctl start palworld

echo "MooTonix updated!"
EOF

chmod +x /usr/local/bin/moontonix-update

# ================= START =================

info "Starting MooTonix..."

systemctl restart "$SERVICE"

sleep 3

echo
echo "========================================"
ok "MOOTONIX INSTALLATION COMPLETE!"
echo "========================================"
echo
echo "Server: $SERVER_NAME"
echo "Directory: $INSTALL_DIR"
echo "Players: $MAX_PLAYERS"
echo "Game port: $GAME_PORT/UDP"
echo "Query port: $QUERY_PORT/UDP"
echo
echo "Management commands:"
echo "  sudo systemctl status palworld"
echo "  sudo systemctl restart palworld"
echo "  sudo journalctl -u palworld -f"
echo "  sudo moontonix-update"
echo
echo "Remember to forward UDP 8211 on your router."
echo
