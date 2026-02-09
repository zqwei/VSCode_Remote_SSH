# VS Code Remote-SSH on LSF (No VS Code Tunnel)

Stable pattern for connecting VS Code to scheduler-managed compute nodes using:

- `VS Code Remote-SSH`
- a long-running `sshd` process in an LSF job
- a local `ProxyCommand` that discovers the active compute `host:port`

This repository is sanitized and uses placeholders only.

## Placeholders to Replace

- `<USER>`
- `<LOGIN_HOST_FQDN>` (example: `login1.example.org`)
- `<LSF_PROFILE>` (example: `/misc/lsf/conf/profile.lsf`)
- `<JOB_NAME>` (example: `vscode_sshd`)
- `<WALL_TIME>` (example: `48:00`)
- `<NCORES>` (example: `1`)

## 1) Cluster Setup

Copy `scripts/run_sshd.sh` to your cluster home at:

`~/.vscode_tunnel/run_sshd.sh`

Then:

```bash
mkdir -p ~/.vscode_tunnel
chmod 700 ~/.vscode_tunnel
chmod +x ~/.vscode_tunnel/run_sshd.sh
```

## 2) Start Tunnel Job (From Login Node)

```bash
bsub -J <JOB_NAME> -W <WALL_TIME> -n <NCORES> "bash ~/.vscode_tunnel/run_sshd.sh"
bjobs -J <JOB_NAME> -o "jobid stat exec_host description"
```

Wait for `STAT=RUN` and numeric `description` (port).

## 3) Local Setup

Copy `scripts/lsf-vscode-sshd-proxy` to:

`~/.ssh/scripts/lsf-vscode-sshd-proxy`

Then:

```bash
mkdir -p ~/.ssh/scripts
chmod 700 ~/.ssh/scripts
chmod 700 ~/.ssh/scripts/lsf-vscode-sshd-proxy
```

Add this host to local `~/.ssh/config`:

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

## 4) Test

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bjobs -J <JOB_NAME> -o 'jobid stat exec_host description'"
ssh lsf-vscode "hostname -f"
```

Expected: compute-node FQDN from the second command.

## 5) Connect from VS Code

1. `Remote-SSH: Connect to Host...`
2. Choose `lsf-vscode`

## 6) Stop the Job

```bash
ssh <USER>@<LOGIN_HOST_FQDN> "bkill -J <JOB_NAME>"
```

## Troubleshooting

- `Bad packet length 1231976033`: proxy stream corruption; ensure query command uses `ssh -n` and no extra stdout in proxy script.
- `No RUN job ...`: job still pending or not started; check `pend_reason`.
- Frequent disconnects: increase `ServerAliveCountMax` or job wall time.

## License

MIT License. See `LICENSE`.

Copyright (c) 2026 Ziqiang Wei.

## Declaration of Generative AI

This repository was developed with assistance from generative AI tools.
AI tool specification used during authoring:

- Tool: OpenAI Codex (terminal coding agent)
- Model family: GPT-5
- Usage profile: high-reasoning coding and documentation assistance

All technical decisions, validation, and final approval were performed under the supervision of Ziqiang Wei.
