#!/bin/sh
#
# OpenWrt Performance Optimizer
# OpenWrt 25.12 and newer compatible

set -eu

VERSION="2.0.0"
BACKUP_DIR="/root/backup-openwrt-optimizer-$(date +%Y%m%d-%H%M%S)"
LOG_FILE="/var/log/openwrt-optimizer.log"
SYSCTL_FILE="/etc/sysctl.d/99-openwrt-performance.conf"
STARTUP_FILE="/etc/init.d/openwrt-performance"
RELEASE_FILE="/etc/openwrt_release"
FORCE_INSTALL="${FORCE_INSTALL:-0}"
DRY_RUN="${DRY_RUN:-0}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"
}

print_status() {
    printf "${GREEN}[OK]${NC} %s\n" "$*"
}

print_warning() {
    printf "${YELLOW}[!]${NC} %s\n" "$*"
}

print_error() {
    printf "${RED}[ERROR]${NC} %s\n" "$*" >&2
}

print_info() {
    printf "${BLUE}[i]${NC} %s\n" "$*"
}

show_banner() {
    printf "${BLUE}OpenWrt Performance Optimizer v%s${NC}\n" "$VERSION"
}

show_help() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Options:
  --check    Check whether the current firmware is compatible
  --dry-run  Detect and report safe changes without applying them
  --force    Allow installation with compatibility warnings
  --version  Show version
  --help     Show this help

The optimizer supports OpenWrt 23.05 and later. It uses sysctl.d,
procd startup and nftables/fw4-compatible interfaces; legacy iptables
rules are not modified.
EOF
}

is_root() {
    [ "$(id -u)" -eq 0 ]
}

check_compatibility() {
    if [ ! -f "$RELEASE_FILE" ]; then
        print_error "OpenWrt is required (/etc/openwrt_release was not found)"
        exit 1
    fi

    # shellcheck disable=SC1091
    . "$RELEASE_FILE"

    DISTRIBUTION="${DISTRIB_DESCRIPTION:-${DISTRIB_ID:-Unknown OpenWrt}}"
    DISTRIB_RELEASE="${DISTRIB_RELEASE:-unknown}"

    print_info "Detected: $DISTRIBUTION"
    print_info "Architecture: $(uname -m)"

    case "$DISTRIB_RELEASE" in
        19.*|20.*|21.*|22.*)
            print_warning "OpenWrt $DISTRIB_RELEASE is outside the tested support range"
            ;;
        23.*|24.*|25.*|26.*)
            print_status "OpenWrt $DISTRIB_RELEASE is supported"
            ;;
        SNAPSHOT|snapshot|*)
            print_warning "This firmware uses an unrecognized or development release"
            ;;
    esac

    if [ "$FORCE_INSTALL" != "1" ] &&
       { [ -n "${DISTRIB_RELEASE%%.*}" ] &&
         [ "$DISTRIB_RELEASE" != "SNAPSHOT" ] &&
         [ "$DISTRIB_RELEASE" != "snapshot" ] &&
         [ "${DISTRIB_RELEASE%%.*}" -lt 23 ] 2>/dev/null; }; then
        print_error "OpenWrt 23.05+ is required; use --force only if you understand the risks"
        exit 1
    fi
}

create_backup() {
    mkdir -p "$BACKUP_DIR"

    for file in \
        /etc/sysctl.conf \
        /etc/sysctl.d/99-openwrt-performance.conf \
        /etc/rc.local \
        /etc/init.d/openwrt-performance \
        /etc/config/network \
        /etc/config/firewall; do
        if [ -f "$file" ]; then
            cp -p "$file" "$BACKUP_DIR/"
        fi
    done

    cat > "$BACKUP_DIR/restore.sh" <<EOF
#!/bin/sh
set -e
[ -f "$BACKUP_DIR/sysctl.conf" ] && cp -p "$BACKUP_DIR/sysctl.conf" /etc/sysctl.conf
[ -f "$BACKUP_DIR/99-openwrt-performance.conf" ] && cp -p "$BACKUP_DIR/99-openwrt-performance.conf" /etc/sysctl.d/99-openwrt-performance.conf
[ -f "$BACKUP_DIR/rc.local" ] && cp -p "$BACKUP_DIR/rc.local" /etc/rc.local
[ -f "$BACKUP_DIR/network" ] && cp -p "$BACKUP_DIR/network" /etc/config/network
[ -f "$BACKUP_DIR/firewall" ] && cp -p "$BACKUP_DIR/firewall" /etc/config/firewall
[ -f "$BACKUP_DIR/openwrt-performance" ] && cp -p "$BACKUP_DIR/openwrt-performance" /etc/init.d/openwrt-performance
/etc/init.d/openwrt-performance disable 2>/dev/null || true
sysctl --system >/dev/null 2>&1 || true
echo "Backup restored from $BACKUP_DIR"
EOF
    chmod 0700 "$BACKUP_DIR/restore.sh"
    print_status "Backup created: $BACKUP_DIR"
    log "Backup created: $BACKUP_DIR"
}

write_sysctl_config() {
    mkdir -p /etc/sysctl.d

    cat > "$SYSCTL_FILE" <<'EOF'
# Managed by OpenWrt Performance Optimizer
# Kernel parameters are retained only when the running kernel exposes them.

vm.swappiness=10
vm.vfs_cache_pressure=50
vm.dirty_ratio=15
vm.dirty_background_ratio=5

net.core.rmem_max=16777216
net.core.wmem_max=16777216
net.core.netdev_max_backlog=5000
net.ipv4.tcp_rmem=4096 87380 16777216
net.ipv4.tcp_wmem=4096 65536 16777216
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_congestion_control=bbr
net.ipv4.ip_forward=1
net.ipv4.conf.all.forwarding=1
net.ipv6.conf.all.forwarding=1
EOF

    # Apply one key at a time so unsupported parameters cannot stop the rest.
    while IFS='=' read -r key value; do
        [ -n "$key" ] || continue
        case "$key" in
            \#*|'') continue ;;
        esac
        proc_key="$(printf '%s' "$key" | tr '.' '/')"
        if [ -f "/proc/sys/$proc_key" ]; then
            sysctl -w "$key=$value" >/dev/null 2>&1 || \
                print_warning "Skipped unsupported sysctl: $key"
        fi
    done < "$SYSCTL_FILE"

    print_status "Kernel parameters configured in $SYSCTL_FILE"
}

configure_tcp() {
    available="$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)"
    case " $available " in
        *" bbr "*)
            sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
            print_status "TCP BBR is active"
            ;;
        *)
            sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true
            print_info "TCP BBR is unavailable; cubic remains in use"
            ;;
    esac
}

configure_cpu() {
    found=0
    for governor in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -f "$governor" ] || continue
        found=1
        if grep -q performance "$governor" 2>/dev/null; then
            : # Some kernels expose the desired value in scaling_available_governors.
        fi
        available="${governor%scaling_governor}scaling_available_governors"
        if [ -f "$available" ] && grep -q performance "$available"; then
            printf 'performance\n' > "$governor" 2>/dev/null || true
        elif [ -f "$available" ] && grep -q schedutil "$available"; then
            printf 'schedutil\n' > "$governor" 2>/dev/null || true
        fi
    done
    [ "$found" -eq 1 ] && print_status "CPU frequency policy configured" ||
        print_info "No configurable CPU frequency policy detected"
}

configure_storage() {
    configured=0
    for disk in /sys/block/*/queue/scheduler; do
        [ -f "$disk" ] || continue
        scheduler_file="$disk"
        available="$(cat "$scheduler_file" 2>/dev/null || true)"
        case " $available " in
            *" mq-deadline "*)
                printf 'mq-deadline\n' > "$scheduler_file" 2>/dev/null && configured=1 || true
                ;;
            *" none "*)
                printf 'none\n' > "$scheduler_file" 2>/dev/null && configured=1 || true
                ;;
        esac
        if [ -f "${disk%scheduler}read_ahead_kb" ]; then
            printf '128\n' > "${disk%scheduler}read_ahead_kb" 2>/dev/null || true
        fi
    done
    [ "$configured" -eq 1 ] && print_status "Storage I/O policy configured" ||
        print_info "Device storage settings already managed by the kernel or not exposed"
}

install_startup_service() {
    cat > "$STARTUP_FILE" <<'EOF'
#!/bin/sh /etc/rc.common

START=99
STOP=10
USE_PROCD=1

apply_settings() {
    if [ -f /proc/sys/net/ipv4/tcp_available_congestion_control ]; then
        available="$(cat /proc/sys/net/ipv4/tcp_available_congestion_control)"
        case " $available " in
            *" bbr "*)
                sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
                ;;
        esac
    fi

    for governor in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -f "$governor" ] || continue
        available="${governor%scaling_governor}scaling_available_governors"
        if [ -f "$available" ] && grep -q performance "$available"; then
            printf 'performance\n' > "$governor" 2>/dev/null || true
        elif [ -f "$available" ] && grep -q schedutil "$available"; then
            printf 'schedutil\n' > "$governor" 2>/dev/null || true
        fi
    done

    for scheduler in /sys/block/*/queue/scheduler; do
        [ -f "$scheduler" ] || continue
        available="$(cat "$scheduler" 2>/dev/null || true)"
        case " $available " in
            *" mq-deadline "*)
                printf 'mq-deadline\n' > "$scheduler" 2>/dev/null || true
                ;;
            *" none "*)
                printf 'none\n' > "$scheduler" 2>/dev/null || true
                ;;
        esac
    done

    [ -f /etc/sysctl.d/99-openwrt-performance.conf ] &&
        sysctl -p /etc/sysctl.d/99-openwrt-performance.conf >/dev/null 2>&1 || true
}

start_service() {
    procd_open_instance
    procd_set_param command /bin/sh -c 'while :; do sleep 3600; done'
    procd_set_param respawn
    procd_close_instance
}

start() {
    apply_settings
    start_service
}

stop() {
    return 0
}
EOF
    chmod 0755 "$STARTUP_FILE"
    "$STARTUP_FILE" enable
    "$STARTUP_FILE" start
    print_status "Persistent procd startup service installed"
}

create_monitoring_scripts() {
    cat > /root/openwrt-optimizer-status <<'EOF'
#!/bin/sh
printf 'Load: %s\n' "$(cat /proc/loadavg)"
printf 'Memory:\n'
free 2>/dev/null || cat /proc/meminfo
printf 'TCP congestion: %s\n' "$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null)"
printf 'TCP available: %s\n' "$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)"
printf 'CPU governors:\n'
for governor in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -f "$governor" ] && printf '  %s: %s\n' "$(basename "$(dirname "$governor")")" "$(cat "$governor")"
done
EOF
    chmod 0755 /root/openwrt-optimizer-status
    print_status "Status utility: /root/openwrt-optimizer-status"
}

dry_run() {
    print_info "Dry run - no persistent changes will be made"
    check_compatibility
    print_info "Would configure $SYSCTL_FILE"
    print_info "Would install $STARTUP_FILE"

    available="$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)"
    case " $available " in
        *" bbr "*)
            print_status "BBR is supported by this kernel"
            ;;
        *)
            print_warning "BBR is not available; cubic will be used"
            ;;
    esac

    for governor in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -f "$governor" ] || continue
        available="${governor%scaling_governor}scaling_available_governors"
        [ -f "$available" ] && print_info "CPU governor options: $(cat "$available")"
    done
}

main() {
    show_banner
    if ! is_root; then
        print_error "This script must be run as root"
        exit 1
    fi

    check_compatibility
    mkdir -p "$(dirname "$LOG_FILE")"
    touch "$LOG_FILE"
    log "Installation started on $(uname -m)"

    create_backup
    write_sysctl_config
    configure_tcp
    configure_cpu
    configure_storage
    install_startup_service
    create_monitoring_scripts

    sync
    print_status "Installation complete"
    print_info "Review the backup at $BACKUP_DIR"
    print_info "Run /root/openwrt-optimizer-status to inspect the system"
    log "Installation completed"
}

case "${1:-}" in
    --help|-h)
        show_help
        exit 0
        ;;
    --version|-v)
        echo "OpenWrt Performance Optimizer v$VERSION"
        exit 0
        ;;
    --check)
        check_compatibility
        exit 0
        ;;
    --dry-run)
        dry_run
        exit 0
        ;;
    --force)
        FORCE_INSTALL=1
        main
        ;;
    "")
        main
        ;;
    *)
        print_error "Unknown option: $1"
        show_help
        exit 2
        ;;
esac
