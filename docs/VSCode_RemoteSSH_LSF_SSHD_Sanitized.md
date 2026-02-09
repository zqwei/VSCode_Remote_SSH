# VS Code Remote-SSH on LSF (Share-Safe, Sanitized)

This guide uses `Remote-SSH` (not VS Code Tunnel) with a long-running `sshd` process on an LSF compute node.

It is written with placeholders so you can share it safely.

## 0) Replace These Placeholders

- `<USER>`: your cluster username
- `<LOGIN_HOST_FQDN>`: login node FQDN (example: `login1.example.org`)
- `<LSF_PROFILE>`: LSF profile script path (example: `/misc/lsf/conf/profile.lsf`)
- `<JOB_NAME>`: LSF job name for the tunnel (example: `vscode_sshd`)
- `<WALL_TIME>`: LSF wall time (example: `48:00`)
- `<NCORES>`: LSF cores (example: `1`)

## 1) Cluster-Side: Create Runner Script

Create `~/.vscode_tunnel/run_sshd.sh` on the cluster home (shared by login/compute nodes):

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

# Publish port in job description for lookup from local proxy script.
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

Make executable:

```bash
mkdir -p ~/.vscode_tunnel
chmod 700 ~/.vscode_tunnel
chmod +x ~/.vscode_tunnel/run_sshd.sh
```

## 2) Start the LSF Job (From Login Node)

```bash
bsub -J <JOB_NAME> -W <WALL_TIME> -n <NCORES> "bash ~/.vscode_tunnel/run_sshd.sh"
bjobs -J <JOB_NAME> -o "jobid stat exec_host description"
```

Wait for `STAT=RUN`, with:

- `exec_host` = compute node
- `description` = TCP port

## 3) Local Machine: Proxy Script

Create local `~/.ssh/scripts/lsf-vscode-sshd-proxy`:

```bash
#!/usr/bin/env bash
set -euo pipefail

LOGIN="<USER>@<LOGIN_HOST_FQDN>"
JOB="<JOB_NAME>"

# Important: -n prevents this query ssh from reading proxy stdin.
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

Make executable:

```bash
mkdir -p ~/.ssh/scripts
chmod 700 ~/.ssh/scripts
chmod 700 ~/.ssh/scripts/lsf-vscode-sshd-proxy
```

## 4) Local `~/.ssh/config`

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

## 5) Test Before VS Code

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bjobs -J <JOB_NAME> -o 'jobid stat exec_host description'"
ssh lsf-vscode "hostname -f"
```

Expected: compute-node FQDN from the second command.

Note: `LSB_JOBID` can be empty in this shell and that is normal for this method.

## 6) Connect from VS Code

1. Open command palette.
2. Run `Remote-SSH: Connect to Host...`.
3. Choose `lsf-vscode`.

## 7) Stop the Tunnel Job

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bkill -J <JOB_NAME>"
```

## Troubleshooting

- `Bad packet length 1231976033`:
  - Usually means proxy stream corruption (`"Inva"` from `Invalid...` text).
  - Ensure proxy query uses `ssh -n ...` and script prints no extra stdout.
- `No RUN job ...`:
  - Job not running yet, or still pending.
  - Check: `bjobs -J <JOB_NAME> -o "jobid stat exec_host description pend_reason"`.
- Frequent disconnects:
  - Increase `ServerAliveCountMax`, or submit a longer `-W`.
