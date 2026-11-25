#!/bin/bash
# ==============================================================================
# Node Pailot (formerly RemoteVPS) Safe Server Provisioning Script
# (Non-Destructive) — standalone twin of the in-app Ubuntu setup in
# android/lib/data/services/ssh_service.dart (keep the two in sync).
# - Does NOT kill or touch any existing VNC servers on the host
# - Sets up persistent tmux terminal
# - Allocates an ISOLATED display & port for Node Pailot VNC (localhost only)
# - Needs root or passwordless sudo; fails LOUDLY (SETUP_FAILED) instead of
#   printing success for a half-configured server.
#
# Usage: ./setup-remotevps.sh [vnc-password]   (a random one is generated
#        and printed when omitted)
# ==============================================================================
set -e

VNC_PASS="${1:-}"
if [ -z "$VNC_PASS" ]; then
    VNC_PASS=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 8)
fi

export DEBIAN_FRONTEND=noninteractive

fail() { echo "=================================================================="; echo "SETUP_FAILED: $1"; exit 1; }

# Package installs need root. Fresh Ubuntu VPSs usually log in as a non-root
# user (e.g. "ubuntu") with passwordless sudo — use `sudo -n` there.
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        SUDO="sudo -n"
    else
        fail "Setup needs root. Run as root, or give this user passwordless sudo, then run setup again."
    fi
fi

echo "==> STEP: [1/4] Checking existing environment & dependencies..."

# Detect if any VNC servers are already active
EXISTING_PORTS=$(ss -tulpn 2>/dev/null | grep -iE 'vnc|Xvnc|Xtigervnc' | awk '{print $5}' | grep -oE '[0-9]+$' | sort -u | tr '\n' ',' | sed 's/,$//')
if [ -n "$EXISTING_PORTS" ]; then
    echo "==> Found existing VNC server(s) on port(s): $EXISTING_PORTS (Preserving them safely)"
fi

# Install dependencies if missing
if command -v apt-get >/dev/null 2>&1; then
    NEED_INSTALL=""
    command -v tmux >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL tmux"
    command -v vncserver >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL tigervnc-standalone-server tigervnc-common"
    command -v xfce4-session >/dev/null 2>&1 || command -v openbox >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL xfce4"

    if [ -n "$NEED_INSTALL" ]; then
        echo "==> STEP: [2/4] Installing missing packages:$NEED_INSTALL..."
        $SUDO apt-get update -y -qq < /dev/null || fail "apt-get update failed — check the server's network/DNS and apt sources."
        $SUDO apt-get install -y -qq $NEED_INSTALL curl dbus-x11 < /dev/null || \
        $SUDO apt-get install -y -qq tmux tigervnc-standalone-server tigervnc-common openbox xterm curl dbus-x11 < /dev/null || \
        fail "Could not install:$NEED_INSTALL — see the apt output above."
    else
        echo "==> STEP: [2/4] Core dependencies (tmux, VNC, desktop) already installed."
    fi
elif command -v dnf >/dev/null 2>&1; then
    echo "==> STEP: [2/4] Installing dependencies via dnf..."
    $SUDO dnf install -y -q tmux tigervnc-server xfce4-session < /dev/null || fail "dnf install failed — see the output above."
else
    fail "Unsupported OS: no apt-get (Ubuntu/Debian) or dnf (Fedora/RHEL) found."
fi

# Verify the install actually landed — do not trust the exit code alone.
command -v tmux >/dev/null 2>&1 || fail "tmux is still missing after install."
command -v vncserver >/dev/null 2>&1 || fail "TigerVNC (vncserver) is still missing after install."
command -v vncpasswd >/dev/null 2>&1 || fail "vncpasswd is still missing after install."

echo "==> STEP: [3/4] Configuring persistent tmux..."
cat << 'EOF' > ~/.tmux.conf
# Node Pailot tmux configuration
set -g mouse on
set -g history-limit 20000
set -s escape-time 10
set -g default-terminal "screen-256color"
set -g status-style bg='#0b132b',fg='#64d2ff'
set -g status-left '[Node Pailot] '
set -g status-right ' %H:%M | %d-%b '
EOF

echo "==> STEP: [4/4] Allocating safe, isolated VNC display..."
# Find an unused display starting from :10 to never collide with :1 or existing screens
DISP=10
while [ -e "/tmp/.X11-unix/X$DISP" ] || ss -tuln 2>/dev/null | grep -q ":$((5900 + DISP)) "; do
    DISP=$((DISP + 1))
done
PORT=$((5900 + DISP))

echo "==> Target isolated display: :$DISP (Port: $PORT)"

# Create isolated directory (legacy ~/.remotevps kept for existing installs)
mkdir -p ~/.remotevps/vnc ~/.nodepailot/vnc
chmod 700 ~/.remotevps/vnc ~/.nodepailot/vnc
echo "$VNC_PASS" | vncpasswd -f > ~/.remotevps/vnc/passwd || fail "Could not write the VNC password file."
cp ~/.remotevps/vnc/passwd ~/.nodepailot/vnc/passwd 2>/dev/null
chmod 600 ~/.remotevps/vnc/passwd ~/.nodepailot/vnc/passwd 2>/dev/null

# If ~/.vnc doesn't have passwd, also link/create it safely without overwriting
if [ ! -f ~/.vnc/passwd ]; then
    mkdir -p ~/.vnc
    cp ~/.remotevps/vnc/passwd ~/.vnc/passwd
    chmod 600 ~/.vnc/passwd
fi

# Setup isolated xstartup if ~/.vnc/xstartup is missing
if [ ! -f ~/.vnc/xstartup ]; then
    cat << 'EOF' > ~/.vnc/xstartup
#!/bin/sh
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export XKL_XMODMAP_DISABLE=1
[ -r $HOME/.Xresources ] && xrdb $HOME/.Xresources
if [ -x /usr/bin/dbus-launch ]; then
    eval $(dbus-launch --sh-syntax)
    export DBUS_SESSION_BUS_ADDRESS
fi
# exec (FOREGROUND) is essential: with `startxfce4 &` the xstartup script
# exits instantly, TigerVNC decides the session "cleanly exited too early"
# and KILLS the just-started server — the #1 reason setup appeared to
# succeed but no desktop ever stayed up on a fresh Ubuntu server.
if [ -x /usr/bin/startxfce4 ]; then
    exec startxfce4
elif [ -x /usr/bin/openbox-session ]; then
    exec openbox-session
else
    exec xterm
fi
EOF
    chmod +x ~/.vnc/xstartup
fi

# Start VNC strictly bound to localhost. -PasswordFile points TigerVNC at
# the isolated passwd file so a fresh server starts non-interactively
# instead of prompting for a password and hanging the setup.
vncserver :$DISP -localhost yes -rfbport $PORT -geometry 1280x720 -depth 24 -PasswordFile ~/.remotevps/vnc/passwd < /dev/null || fail "vncserver failed to start display :$DISP — check ~/.vnc/*.log on the server."
sleep 2
ss -tln 2>/dev/null | grep -q ":$PORT " || fail "VNC server is not listening on port $PORT after start — check ~/.vnc/*.log on the server."

echo ""
echo "=================================================================="
echo "REMOTE_VPS_SETUP_SUCCESS"
echo "SETUP_FINISHED_SUCCESSFULLY:PORT=$PORT:DISP=$DISP"
echo "VNC_PORT:$PORT"
echo "VNC_DISPLAY:$DISP"
echo "VNC_PASS:$VNC_PASS"
echo "TMUX:OK"
echo "=================================================================="
