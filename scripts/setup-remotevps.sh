#!/bin/bash
# ==============================================================================
# RemoteVPS Server Provisioning Script
# Sets up:
#  1. Persistent Terminal (tmux + auto-session + mouse support)
#  2. Secure VNC Cloud Desktop (XFCE4/TigerVNC bound strictly to localhost:5901)
# ==============================================================================
set -e

VNC_PASS="${1:-}"
if [ -z "$VNC_PASS" ]; then
    VNC_PASS=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 8)
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> [1/4] Checking & updating package manager..."
if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y -qq
    echo "==> [2/4] Installing tmux & utilities..."
    apt-get install -y -qq tmux curl dbus-x11
    
    echo "==> [3/4] Installing lightweight desktop & TigerVNC..."
    # Install tigervnc-standalone-server and xfce4 minimal
    apt-get install -y -qq tigervnc-standalone-server tigervnc-common xfce4 xfce4-terminal || \
    apt-get install -y -qq tigervnc-standalone-server openbox xterm
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q tmux tigervnc-server xfce4-session
else
    echo "Unsupported package manager. Please install tmux and tigervnc manually."
    exit 1
fi

echo "==> [4/4] Configuring Persistent tmux & Localhost VNC..."

# 1. Setup persistent tmux configuration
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

# 2. Setup VNC Directory & Passwd
mkdir -p ~/.vnc
chmod 700 ~/.vnc
echo "$VNC_PASS" | vncpasswd -f > ~/.vnc/passwd
chmod 600 ~/.vnc/passwd

# 3. Setup xstartup script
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
    xterm -geometry 80x24+10+10 -ls -title "$VNCDESKTOP Desktop" &
    twm &
fi
EOF
chmod +x ~/.vnc/xstartup

# 4. Stop any existing :1 server and start cleanly on localhost ONLY
vncserver -kill :1 >/dev/null 2>&1 || true
sleep 1

# Start bound to localhost only (port 5901)
vncserver :1 -localhost yes -geometry 1280x720 -depth 24

echo ""
echo "=================================================================="
echo "REMOTE_VPS_SETUP_SUCCESS"
echo "VNC_PORT:5901"
echo "VNC_PASS:$VNC_PASS"
echo "TMUX:OK"
echo "=================================================================="
