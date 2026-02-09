# VS Code Remote-SSH on LSF Compute Nodes

Shareable setup for stable VS Code remote sessions on scheduler-managed clusters.

This uses:

- `VS Code Remote-SSH` (not VS Code Tunnel)
- a long-running `sshd` process inside an LSF job on a compute node
- a local SSH `ProxyCommand` that discovers `host:port` from `bjobs`

All values below are placeholders so this can be shared publicly.

## 1) Replace Placeholders

- `<USER>`
- `<LOGIN_HOST_FQDN>` (for example `login1.example.org`)
- `<LSF_PROFILE>` (for example `/misc/lsf/conf/profile.lsf`)
- `<JOB_NAME>` (for example `vscode_sshd`)
- `<WALL_TIME>` (for example `48:00`)
- `<NCORES>` (for example `1`)

## 2) Cluster Script: `~/.vscode_tunnel/run_sshd.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail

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
```

Prepare it:

```bash
mkdir -p ~/.vscode_tunnel
chmod 700 ~/.vscode_tunnel
chmod +x ~/.vscode_tunnel/run_sshd.sh
```

## 3) Start the LSF Job (Login Node)

```bash
bsub -J <JOB_NAME> -W <WALL_TIME> -n <NCORES> "bash ~/.vscode_tunnel/run_sshd.sh"
bjobs -J <JOB_NAME> -o "jobid stat exec_host description"
```

Wait until `STAT=RUN` and `description` is a numeric port.

## 4) Local Proxy Script: `~/.ssh/scripts/lsf-vscode-sshd-proxy`

```bash
#!/usr/bin/env bash
set -euo pipefail

LOGIN="<USER>@<LOGIN_HOST_FQDN>"
JOB="<JOB_NAME>"

# -n is important: prevents this SSH call from consuming proxy stdin.
line="$(
  ssh -n -F /dev/null -T -o BatchMode=yes -o LogLevel=ERROR "$LOGIN" \
    "bash -lc 'source <LSF_PROFILE> >/dev/null 2>&1 || true; bjobs -J \"$JOB\" -noheader -o \"stat exec_host description\" 2>/dev/null'" \
  | awk '$1=="RUN"{h=$2; p=$3; sub(/:.*/,"",h); sub(/^[0-9]+\*/,"",h); if(p~/^[0-9]+$/){print h" "p; exit}}'
)"

host="${line% *}"
port="${line#* }"

if [[ -z "${host:-}" || ! "${port:-}" =~ ^[0-9]+$ ]]; then
  echo "No RUN job '$JOB' with valid host/port" >&2
  exit 1
fi

exec ssh -F /dev/null -T -o BatchMode=yes -o LogLevel=ERROR -W "${host}:${port}" "$LOGIN"
```

Prepare it:

```bash
mkdir -p ~/.ssh/scripts
chmod 700 ~/.ssh/scripts
chmod 700 ~/.ssh/scripts/lsf-vscode-sshd-proxy
```

## 5) Local SSH Config

Add to `~/.ssh/config`:

```sshconfig
Host lsf-vscode
  HostName dummy
  User <USER>
  ProxyCommand ~/.ssh/scripts/lsf-vscode-sshd-proxy %p
  HostKeyAlias lsf-vscode-tunnel
  CheckHostIP no
  StrictHostKeyChecking accept-new
  ServerAliveInterval 30
  ServerAliveCountMax 10
```

## 6) Test

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bjobs -J <JOB_NAME> -o 'jobid stat exec_host description'"
ssh lsf-vscode "hostname -f"
```

Expected: compute-node FQDN from the second command.

## 7) Connect from VS Code

1. Open command palette.
2. Run `Remote-SSH: Connect to Host...`.
3. Select `lsf-vscode`.

## 8) Stop the Job

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bkill -J <JOB_NAME>"
```

## Troubleshooting

- `Bad packet length 1231976033`:
  - usually proxy stream corruption (`Inva` from `Invalid...` text)
  - ensure query uses `ssh -n` and proxy script prints no extra stdout
- `No RUN job ...`:
  - job is pending/not started
  - check: `bjobs -J <JOB_NAME> -o "jobid stat exec_host description pend_reason"`
- Frequent disconnects:
  - increase `ServerAliveCountMax`
  - use longer `-W`
