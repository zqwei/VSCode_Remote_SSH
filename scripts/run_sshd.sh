#!/usr/bin/env bash
set -euo pipefail

# Optional: load LSF tools when they are not in default PATH.
if [[ -f "<LSF_PROFILE>" ]]; then
  . "<LSF_PROFILE>" >/dev/null 2>&1 || true
fi

KEY="$HOME/.ssh/vscode_tunnel_hostkey"
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -q -t ed25519 -N "" -f "$KEY"
fi
chmod 600 "$KEY"

PORT="$(python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("", 0))
print(s.getsockname()[1])
s.close()
PY
)"

# Publish selected port in LSF job description for local proxy discovery.
if [[ -n "${LSB_JOBID:-}" ]]; then
  bmod -Jd "$PORT" "$LSB_JOBID" >/dev/null 2>&1 || true
fi

SSHD_BIN="$(command -v sshd || echo /usr/sbin/sshd)"
exec "$SSHD_BIN" -D -p "$PORT" -f /dev/null -h "$KEY" \
  -o PidFile=none \
  -o PasswordAuthentication=no \
  -o KbdInteractiveAuthentication=no \
  -o ChallengeResponseAuthentication=no \
  -o PubkeyAuthentication=yes \
  -o PermitRootLogin=no \
  -o AllowUsers="$USER" \
  -o AllowTcpForwarding=yes \
  -o X11Forwarding=no \
  -o ClientAliveInterval=60 \
  -o ClientAliveCountMax=10
