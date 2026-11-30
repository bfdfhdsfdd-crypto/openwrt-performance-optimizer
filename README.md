# OpenWrt Performance Optimizer

A hardware-aware performance tuner for OpenWrt 23.05 through 25.12. It applies only kernel settings exposed and accepted by the running device, and backs up configuration before installation.

## Performance profiles

```sh
./install.sh --dry-run --profile throughput
./install.sh --profile throughput
```

| Profile | Intended use | Trade-off |
| --- | --- | --- |
| `balanced` (default) | General router use | Moderate socket buffers; prefers `schedutil` where available |
| `throughput` | Bulk transfers and higher sustained traffic | Larger buffers/backlog, disables TCP slow-start-after-idle, performance CPU governor, larger storage read-ahead; may increase RAM use, heat, and power |
| `latency` | Interactive traffic and responsive CPU scheduling | Smaller buffers than throughput, disables TCP slow-start-after-idle, performance governor; does not replace SQM for bufferbloat |

All profiles enable BBR only when the running kernel advertises it, and request `fq` only if the kernel accepts the qdisc setting. Unsupported sysctls are excluded from the generated persistent file. Actual gains depend on router hardware, drivers, kernel configuration, and workload.

## Optional flow offloading

Flow offloading can improve routed throughput on supported devices. It can bypass or conflict with SQM/QoS, so the default `preserve` mode leaves existing firewall settings untouched.

```sh
./install.sh --flow-offloading software
./install.sh --flow-offloading hardware
./install.sh --flow-offloading off
```

Hardware offloading requires platform/driver support. Verify that firewall forwarding works as expected after enabling it. For bufferbloat control, prefer SQM and do not enable flow offloading unless you have verified they work together on your target.

## Installation

```sh
./install.sh --dry-run
./install.sh
```

Use the status utility after installation:

```sh
/root/openwrt-optimizer-status
sysctl net.ipv4.tcp_congestion_control
cat /proc/sys/net/ipv4/tcp_available_congestion_control
```

## Options

```text
--profile balanced|throughput|latency
--flow-offloading preserve|off|software|hardware
--check
--dry-run
--force
--version
--help
```

Settings are stored in `/etc/sysctl.d/99-openwrt-performance.conf` and `/etc/openwrt-performance.conf`, with a procd service applying supported CPU/storage settings after boot. Firewall changes are made only when `--flow-offloading` is explicitly supplied.

## Rollback

Every installation creates a timestamped backup directory under `/root/` with a `restore.sh` script:

```sh
ls -d /root/backup-openwrt-optimizer-*
/root/backup-openwrt-optimizer-YYYYMMDD-HHMMSS/restore.sh
```
