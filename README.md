# OpenWrt Performance Optimizer

A conservative performance optimizer for OpenWrt 23.05 through 25.12.

## What it changes

- Adds supported kernel parameters through `/etc/sysctl.d/99-openwrt-performance.conf`
- Enables TCP BBR when the running kernel provides it, otherwise retains a supported congestion algorithm
- Uses the available CPU frequency policy (`performance` or `schedutil`)
- Uses supported storage scheduler settings exposed by the kernel
- Adds a procd startup service for reboot-persistent application
- Creates `/root/openwrt-optimizer-status` for status checks
- Creates a timestamped backup before installation

The installer does not flush firewall tables or install legacy iptables rules.

## Requirements

- OpenWrt 23.05 or later
- Root access
- 10 MB free overlay space

## Installation

```sh
opkg update
opkg install curl ca-bundle
wget -O install.sh https://raw.githubusercontent.com/Ahmad10611/openwrt-performance-optimizer/main/install.sh
chmod 700 install.sh
./install.sh
```

Use a dry run first:

```sh
./install.sh --dry-run
```

Check firmware compatibility:

```sh
./install.sh --check
```

## Options

```text
--check     Check whether the current firmware is supported
--dry-run   Report compatible optimizations without applying changes
--force     Bypass the older-release compatibility guard
--version   Print the script version
--help      Print command help
```

## Verify

```sh
/root/openwrt-optimizer-status
cat /proc/sys/net/ipv4/tcp_available_congestion_control
sysctl net.ipv4.tcp_congestion_control
sysctl --system
```

## Rollback

Each installation creates a restore script under `/root/`:

```sh
ls -d /root/backup-openwrt-optimizer-*
/root/backup-openwrt-optimizer-YYYYMMDD-HHMMSS/restore.sh
```
