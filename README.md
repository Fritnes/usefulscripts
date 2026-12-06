# Useful Scripts

Small shell scripts for Linux server setup, monitoring, and Grafana administration.

> **Review before running:** These scripts can create users, change SSH and sudo configuration, install system packages, write systemd services, and modify Grafana dashboards. Read the relevant script first and make sure you have a recovery path before applying system-level changes.

## Scripts

| Script | Purpose | Requirements |
| --- | --- | --- |
| [`add_user.sh`](add_user.sh) | Create a user and optionally configure a password, SSH key, or sudo access. | Linux, root access; `curl` when fetching keys from GitHub. |
| [`first_install.sh`](first_install.sh) | Apply initial server settings, configure SSH and the `wheel` sudo group, and install `net-tools`. | Debian-like Linux, root access, `sudo`, `visudo`, and systemd. |
| [`install_docker.sh`](install_docker.sh) | Install Docker Engine and the Compose plugin from Docker's apt repository. | Debian/Ubuntu-based system, `sudo`, `/etc/os-release`, and systemd. |
| [`install_node_exporter.sh`](install_node_exporter.sh) | Install or update Prometheus Node Exporter and register a systemd service. | Linux (amd64, arm64, or armv7), root access, `curl`, `tar`, and systemd. |
| [`health_check.sh`](health_check.sh) | Report system load, memory, disk/inode usage, failed services, time sync, pending updates, reboot status, and listening ports. Makes no system changes. | Bash and standard Linux tools; `apt-get` or `dnf` for package-update checks; `ss` for listening ports. |
| [`ssh_check.sh`](ssh_check.sh) | Check whether a host can be reached over SSH directly or through configured jump hosts; optionally compare its reported hostname. | Bash, OpenSSH client, `timeout`, `awk`, and standard utilities. |
| [`migrate_grafana_dashboards.sh`](migrate_grafana_dashboards.sh) | Export dashboards from one Grafana instance and import them to another. | Bash, `curl`, and `jq`; API keys for both instances. |
| [`setup_unattended_upgrades.sh`](setup_unattended_upgrades.sh) | Install and configure automatic package-list refreshes and unattended security upgrades. | Debian/Ubuntu, root access, `apt-get`, and (for timer activation) systemd. |

## Usage

Clone the repository and inspect a script before running it:

```bash
git clone https://github.com/Fritnes/usefulscripts.git
cd usefulscripts
```

### Add a user

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/add_user.sh | sudo bash -s -- -u myuser -pw "mypassword" [-s]
```

Choose one of these authentication options. Leave out `-pw` to be prompted securely for a password:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/add_user.sh | sudo bash -s -- -u myuser -pkey "ssh-rsa AAAA..." [-s]
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/add_user.sh | sudo bash -s -- -u myuser -gh githubuser [-s]
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/add_user.sh | sudo bash -s -- -u myuser [-s]
```

`-s` adds the new user to the sudo or wheel group. Avoid using `-pw` with a real password: command-line arguments may be visible to other local users or retained in shell history.

### First-time server setup

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/first_install.sh | sudo bash
```

### Install Docker

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/install_docker.sh | sudo bash
```

### Install Node Exporter

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/install_node_exporter.sh | sudo bash
```

To install under a custom base directory, provide an absolute path:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/install_node_exporter.sh | sudo bash -s -- /opt/monitoring_tools
```

The default base directory is `/opt/monitoring_tools`.

### Check server health

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/health_check.sh | sudo bash
```

The report is read-only. Disk and inode warnings default to 80% and critical status to 90%; memory and swap use 85% and 95%. Override thresholds or omit the listening-ports section as needed:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/health_check.sh | sudo bash -s -- --warn-disk 70 --crit-disk 85 --no-ports
```

Exit status is `0` for OK, `1` when there are warnings, and `2` when any check is critical. Package-update results use local package lists; run `apt update` first for current Debian/Ubuntu results. The port report lists listening addresses and ports, not owning process names.

### Check SSH access

Run this from the machine that should connect to the target. It uses the current user's SSH configuration, keys, and agent; do not run it with `sudo` unless root's SSH credentials are intended:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/ssh_check.sh | bash -s -- target-host
```

By default, the script tries a direct connection using the current local username. Specify a remote user, expected hostname, per-hop timeout, or one or more jump-host options with `-u`, `-e`, `-t`, and `-j`:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/ssh_check.sh | bash -s -- -u remote-user -e expected-host -t 5 target-host
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/ssh_check.sh | bash -s -- -u remote-user -j remote-user@jump-a -j remote-user@jump-b target-host
```

Each `-j` value is tried separately as a fallback. To specify a multi-hop chain, comma-join the hops in one option, for example `-j remote-user@jump-a,remote-user@jump-b`. The script tries the direct connection first, then the jump options in order. It executes `hostname` remotely to identify the host; it does not open an interactive session.

The script prints one machine-readable line without echoing target/jump addresses, usernames, or hostnames. `OK|direct` or `OK|jump` means SSH succeeded; with `-e`, the result also includes `MATCH` or `MISMATCH`. A hostname mismatch still means the SSH connection succeeded (exit status `0`). `NONE|...` gives a failure reason (exit status `1`); invalid arguments return `2`. New SSH host keys may be added to the invoking user's `known_hosts` file; changed host keys are rejected.

### Configure unattended upgrades

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/setup_unattended_upgrades.sh | sudo bash
```

This enables daily package-list updates and unattended upgrades, installs `unattended-upgrades`, and writes local apt configuration files. Existing versions of those files are backed up before replacement. Automatic reboot is off by default; `--reboot` enables it, and `--reboot-time HH:MM` both enables it and sets the time. For example:

```bash
curl -s https://raw.githubusercontent.com/Fritnes/usefulscripts/refs/heads/main/setup_unattended_upgrades.sh | sudo bash -s -- --reboot-time 04:00 --email admin@example.com
```

Email reports require a working local mail transfer agent. Use `--dry-run` to preview actions, or `--keep-unused` to disable removal of unused dependencies. `--uninstall` removes only the two configuration files managed by this script; it leaves the package installed.

### Migrate Grafana dashboards

```bash
./migrate_grafana_dashboards.sh http://old_url OLD_API_KEY http://new_url NEW_API_KEY ./staging false
```

Arguments are source URL, source API key, destination URL, destination API key, staging directory, and dry-run flag. The staging directory defaults to `./tmp/staging`; dry-run defaults to `true`. Keep the final argument `true` to preview the migration, and use `false` only after reviewing the exported dashboards and confirming the destination. The script writes `grafana_migration.log` in the current directory.

## Important notes

- `first_install.sh` disables SSH password authentication and root login, then restarts `sshd`. Confirm key-based access works before running it, or you may lose remote access.
- `first_install.sh` grants members of `wheel` passwordless sudo and edits `/etc/sudoers` directly. Keep console or out-of-band access available in case the SSH or sudo configuration needs recovery.
- The setup and install scripts make system-wide changes and should be run only on systems you administer.
- Avoid putting API keys or passwords into shared command history, logs, or screenshots.
- The `curl | bash` examples above are convenient, but downloading and inspecting a script before execution is safer.

## License

No license is currently specified. Unless a license is added, others may not have permission to reuse or redistribute this code.