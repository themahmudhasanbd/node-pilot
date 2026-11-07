#!/bin/bash
# ==============================================================================
# RemoteVPS Safe Server Provisioning Script (Non-Destructive)
# - Does NOT kill or touch any existing VNC servers on the host
# - Sets up persistent tmux terminal
# - Allocates an ISOLATED display & port for RemoteVPS VNC (bound to localhost)
# ==============================================================================
set -e

VNC_PASS="${1:-}"
if [ -z "$VNC_PASS" ]; then
    VNC_PASS=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 8)
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> [1/4] Checking existing environment & dependencies..."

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
        echo "==> [2/4] Installing missing packages:$NEED_INSTALL..."
        apt-get update -y -qq
        apt-get install -y -qq $NEED_INSTALL curl dbus-x11 || apt-get install -y -qq tmux tigervnc-standalone-server openbox xterm
    else
        echo "==> [2/4] Core dependencies (tmux, VNC, desktop) already installed."
    fi
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q tmux tigervnc-server xfce4-session || true
fi

echo "==> [3/4] Configuring Persistent tmux..."
cat << 'EOF' > ~/.tmux.conf
# RemoteVPS tmux configuration
set -g mouse on
set -g history-limit 20000
set -s escape-time 10
set -g default-terminal "screen-256color"
set -g status-style bg='#0b132b',fg='#64d2ff'
set -g status-left '[RemoteVPS] '
set -g status-right ' %H:%M | %d-%b '
EOF

echo "==> [4/4] Allocating safe, isolated VNC display..."
# Find an unused display starting from :10 to never collide with :1 or existing screens
DISP=10
while [ -e "/tmp/.X11-unix/X$DISP" ] || ss -tuln 2>/dev/null | grep -q ":$((5900 + DISP)) "; do
    DISP=$((DISP + 1))
done
PORT=$((5900 + DISP))

echo "==> Target isolated display: :$DISP (Port: $PORT)"

# Create isolated directory
mkdir -p ~/.remotevps/vnc
chmod 700 ~/.remotevps/vnc
echo "$VNC_PASS" | vncpasswd -f > ~/.remotevps/vnc/passwd
chmod 600 ~/.remotevps/vnc/passwd

# If ~/.vnc doesn't have passwd, also link/create it safely without overwriting
if [ ! -f ~/.vnc/passwd ]; then
    mkdir -p ~/.vnc
    cp ~/.remotevps/vnc/passwd ~/.vnc/passwd
    chmod 600 ~/.vnc/passwd
fi

# Setup isolated xstartup if ~/.vnc/xstartup is missing
if [ ! -f ~/.vnc/xstartup ]; then
    cat << 'EOF' > ~/.vnc/xstartup
#!/bin/bash
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export XKL_XMODMAP_DISABLE=1
if [ -x /usr/bin/startxfce4 ]; then
    startxfce4 &
elif [ -x /usr/bin/openbox-session ]; then
    openbox-session &
else
    xterm &
    twm &
fi
EOF
    chmod +x ~/.vnc/xstartup
fi

# Start VNC strictly bound to localhost
vncserver :$DISP -localhost yes -rfbport $PORT -geometry 1280x720 -depth 24

echo ""
echo "=================================================================="
echo "REMOTE_VPS_SETUP_SUCCESS"
echo "VNC_PORT:$PORT"
echo "VNC_DISPLAY:$DISP"
echo "VNC_PASS:$VNC_PASS"
echo "TMUX:OK"
echo "=================================================================="
