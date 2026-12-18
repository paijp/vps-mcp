#!/bin/bash
# vps-mcp ホスト(subdomain/ multidomain/ full)の読み取り専用チェック。
# 何も変更しない。本番データ(ログの中身、IPアドレス、ファイル一覧など)は出さず、
# 版番号・設定値・件数だけを出力する。
#
# 使い方: make hostcheck  (または sudo bash scripts/host-check.sh)
# https://github.com/paijp/vps-mcp
# 結果をそのまま貼り付けて共有してよい形にしてある。

set -u
export LC_ALL=C
[ "$(id -u)" = 0 ] || { echo "root で実行してください (sudo bash $0)"; exit 1; }

h() { printf '\n== %s\n' "$*"; }
if command -v dnf >/dev/null 2>&1; then DNF=1; else DNF=; fi
pkgs() {
  for p in "$@"; do
    if [ -n "$DNF" ]; then rpm -q "$p" 2>/dev/null | grep -v 'not installed'
    else dpkg-query -W -f='${db:Status-Abbrev} ${Package}-${Version}\n' "$p" 2>/dev/null | awk '/^ii/{print $2}'; fi
  done
}
http2_count() { nginx -T 2>/dev/null | grep -cE '^[^#]*(http2[[:space:]]+on|listen[^;]*http2)' || true; }

h "host / os"
head -2 /etc/os-release | tr '\n' ' '; echo
echo "kernel(running): $(uname -r)   boot: $(uptime -s)"
if [ -n "$DNF" ]; then
  echo "kernel(installed): $(rpm -q kernel-core 2>/dev/null | sed 's/kernel-core-//' | tr '\n' ' ')"
  echo "reboot needed: $(dnf -q needs-restarting -r >/dev/null 2>&1 && echo no || echo YES)"
else
  echo "kernel(installed): $(ls /boot/vmlinuz-* 2>/dev/null | sed 's|/boot/vmlinuz-||' | tr '\n' ' ')"
  echo "reboot needed: $([ -e /var/run/reboot-required ] && echo YES || echo no)"
fi
old=$(for p in /proc/[0-9]*; do grep -qsE " /(usr|lib|lib64)/[^ ]* \(deleted\)$" "$p/maps" && cat "$p/comm" 2>/dev/null; done | sort -u | tr '\n' ' ')
echo "processes using replaced files (restart to apply updates): ${old:-none}"

if [ -n "$DNF" ]; then
h "pending security updates (host)"
n=$(dnf -q updateinfo list --security 2>/dev/null | wc -l)
echo "count: $n"
[ "$n" -gt 0 ] && dnf -q updateinfo list --security 2>/dev/null | awk '{print $1, $2, $3}' | sort -u | head -30

h "all pending updates (host, security + other)"
o=$(dnf -q check-update 2>/dev/null | grep -cE '^[[:alnum:]_.+-]+\.(x86_64|noarch|aarch64|i686)[[:space:]]')
echo "count: $o"
[ "$o" -gt 0 ] && dnf -q check-update 2>/dev/null | grep -E '^[[:alnum:]_.+-]+\.(x86_64|noarch|aarch64|i686)[[:space:]]' | awk '{print $1, $2, $3}' | head -15
else
# apt: uses the cached package lists (apt-daily refreshes them); nothing is changed.
up=$(apt list --upgradable 2>/dev/null | grep -v '^Listing')
h "pending security updates (host)"
n=$(printf '%s\n' "$up" | grep -c -- '-security' || true)
echo "count: $n"
[ "$n" -gt 0 ] && printf '%s\n' "$up" | grep -- '-security' | awk '{print $1, $2}' | head -30

h "all pending updates (host, security + other)"
o=$(printf '%s\n' "$up" | grep -c . || true)
echo "count: $o"
[ "$o" -gt 0 ] && printf '%s\n' "$up" | awk '{print $1, $2}' | head -15
fi

h "auto update / reboot"
if [ -n "$DNF" ]; then
  grep -hE '^(upgrade_type|apply_updates|reboot) ' /etc/dnf/automatic.conf 2>/dev/null | tr '\n' ' '; echo
else
  grep -hE 'APT::Periodic::(Update-Package-Lists|Unattended-Upgrade)' /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null | tr '\n' ' '; echo
fi
for t in dnf-automatic.timer dnf-automatic-install.timer apt-daily-upgrade.timer vps-mcp-reboot.timer weekly-reboot.timer; do
  e=$(systemctl is-enabled "$t" 2>/dev/null); printf '%s=%s ' "$t" "${e:--}"
done; echo
systemctl list-timers --all --no-legend 2>/dev/null | grep -E 'reboot|dnf-automatic|apt-daily-upgrade' | awk '{print $NF, "next:", $1, $2, $3}'

h "journald"
[ -d /var/log/journal ] && echo "persistent: yes" || echo "persistent: NO (volatile)"
journalctl --disk-usage 2>/dev/null
grep -rhE '^\s*SystemMaxUse' /etc/systemd/journald.conf /etc/systemd/journald.conf.d/ 2>/dev/null || echo "SystemMaxUse: (default)"

h "sshd"
echo "drop-ins: $(ls /etc/ssh/sshd_config.d/ 2>/dev/null | tr '\n' ' ')"
echo "sysconfig OPTIONS: $(grep -hE '^OPTIONS=' /etc/sysconfig/sshd 2>/dev/null)"
echo "running: $(ps -o args= -C sshd | grep listener | head -1)"
sshd -T 2>/dev/null | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication) ' | tr '\n' ' '; echo
echo "(注) 起動引数の -oPasswordAuthentication=no は sshd -T に反映されない"
echo "failed password (7d): $(journalctl -u sshd -u ssh --since -7days --no-pager 2>/dev/null | grep -c 'Failed password')"
echo "invalid user   (7d): $(journalctl -u sshd -u ssh --since -7days --no-pager 2>/dev/null | grep -c 'Invalid user')"
echo "accepted login (7d): $(journalctl -u sshd -u ssh --since -7days --no-pager 2>/dev/null | grep -c 'Accepted ')"

h "NoisyTCP (CVE-2026-99288) mitigation status"
echo "net.ipv4.tcp_syncookies=$(sysctl -n net.ipv4.tcp_syncookies)  rps_sock_flow_entries=$(cat /proc/sys/net/core/rps_sock_flow_entries)"
for d in /sys/class/net/*; do
  n=${d##*/}
  case "$n" in lo|veth*|podman*|cni*|virbr*|vpsmcp*|br-*) continue ;; esac
  q=$(ls -d "$d"/queues/rx-* 2>/dev/null | wc -l)
  rps=$(cat "$d"/queues/rx-0/rps_cpus 2>/dev/null)
  echo "$n rx_queues=$q rps_cpus=$rps"
done

h "host packages of interest"
pkgs nginx httpd mod_http2 php-fpm nodejs java-21-openjdk-headless java-25-openjdk-headless bind bind9 openssh-server openssl glibc libc6 postfix podman golang-go chrony mariadb-server mysql-server postgresql-server redis valkey
for s in nginx httpd php-fpm named postfix vps-proxy443.socket vps-proxy80.socket; do
  printf '%s=%s ' "$s" "$(systemctl is-active "$s" 2>/dev/null)"
done; echo
[ -f /etc/named.conf ] || [ -d /etc/bind ] && echo "named GSS-TSIG directives: $(grep -rcE 'tkey-gssapi' /etc/named.conf /etc/named/ /etc/bind/ 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')"
if command -v nginx >/dev/null; then echo "host nginx http2 directives: $(http2_count)"; else echo "host nginx http2 directives: n/a"; fi
# Databases: listening address only (127.0.0.1 / ::1 / unix = not reachable from outside)
ss -ltnpH 2>/dev/null | awk '/"(mariadbd|mysqld|postgres|redis-server|valkey-server)"/ {match($0, /"[a-z-]+"/); n=substr($0, RSTART+1, RLENGTH-2); a=$4; if (a !~ /^(127\.|\[::1\]|0\.0\.0\.0:|\*:|\[::\]:)/) { sub(/.*:/, "", a); a="(own-ip):" a }; print "db listen:", n, a}' | sort -u

h "failed units / errors since boot"
echo "failed units: $(systemctl --failed --no-legend | wc -l)"
echo "err-level log lines since boot: $(journalctl -b -p err --no-pager 2>/dev/null | wc -l)"

h "disk"
df -h / | tail -1
podman system df 2>/dev/null

h "containers (running)"
if ! command -v podman >/dev/null; then echo "podman なし"; exit 0; fi
printf '%-36s %-6s %-12s %-6s %-14s %-6s %-16s %-10s %-10s %-5s %-6s %s\n' NAME OS NGINX HTTP2 PHP-FPM PHP-S HTTPD MOD_HTTP2 NODE JAVA SECUPD RESTART
for c in $(podman ps --format '{{.Names}}'); do
  podman exec "$c" sh -c '
    # Rocky (dnf/rpm) or Debian (apt/dpkg, Containerfile.debian) container.
    . /etc/os-release 2>/dev/null
    case "$ID" in
      debian)
        os="deb${VERSION_ID}"
        v() { dpkg-query -W -f="\${db:Status-Abbrev} \${Version}\n" "$1" 2>/dev/null | awk "/^ii/{print \$2}" | sed "s/[+~]deb.*//;s/^[0-9]*://"; }
        fpm=$(systemctl list-units --type=service --no-legend "php*-fpm.service" 2>/dev/null | awk "{print \$1}" | head -1); fpm=${fpm%.service}
        phppkg=${fpm:-php-fpm}; httpdpkg=apache2; h2pkg=; javaglob="openjdk-*-jre-headless"
        jv=$(dpkg-query -W -f="\${db:Status-Abbrev}\n" $javaglob 2>/dev/null | grep -c "^ii")
        su=$(apt list --upgradable 2>/dev/null | grep -c -- "-security")
        ;;
      *)
        os=$(sed -n "s/.*release \([0-9.]*\).*/\1/p" /etc/rocky-release 2>/dev/null)
        v() { rpm -q --qf "%{VERSION}-%{RELEASE}" "$1" 2>/dev/null | grep -v "not installed" | sed "s/\.el10.*//" || true; }
        fpm=php-fpm; phppkg=php-fpm; httpdpkg=httpd; h2pkg=mod_http2
        jv=$(rpm -qa "java-*-openjdk-headless" 2>/dev/null | wc -l)
        su=$(dnf -q -C updateinfo list --security 2>/dev/null | wc -l)
        ;;
    esac
    st() { systemctl is-active "$1" 2>/dev/null | cut -c1-3; }
    ng=$(v nginx); h2=$(nginx -T 2>/dev/null | grep -cE "^[^#]*(http2[[:space:]]+on|listen[^;]*http2)")
    php=$(v $phppkg); [ -n "$php" ] && php="$php($(st $fpm))"
    phps=$(pgrep -cf "(^|/)php[0-9.]* .*-S " 2>/dev/null); phps=${phps:-0}
    hd=$(v $httpdpkg); [ -n "$hd" ] && hd="$hd($(st $httpdpkg))"
    m2=; [ -n "$h2pkg" ] && m2=$(v $h2pkg)
    nd=$(v nodejs)
    rs=$(for p in /proc/[0-9]*; do grep -qsE " /(usr|lib|lib64)/[^ ]* \(deleted\)\$" "$p/maps" && cat "$p/comm" 2>/dev/null; done | sort -u | grep -vxE "systemd|systemd-.*|\(sd-pam\)|agetty|dbus-.*" | tr "\n" "," | sed "s/,\$//")
    printf "%-6s %-12s %-6s %-14s %-6s %-16s %-10s %-10s %-5s %-6s %s\n" "${os:--}" "${ng:--}" "$h2" "${php:--}" "$phps" "${hd:--}" "${m2:--}" "${nd:--}" "$jv" "$su" "${rs:--}"
  ' 2>/dev/null | sed "s|^|$(printf '%-36s ' "$c")|"
done
echo
echo "stopped containers: $(podman ps -a --filter status=exited --format '{{.Names}}' | wc -l)"
echo "(注) SECUPD はコンテナ内のキャッシュ(Rocky: dnf -C / Debian: apt のパッケージ一覧)による件数。0 でも最新とは限らない"
echo "(注) OS 欄: Rocky は版番号、Debian は deb<版>。Debian の MOD_HTTP2 は apache2 本体に含まれるため - 表示"
echo "(注) RESTART は更新で置き換わったファイルを使い続けているプロセス(systemd 系は除く)。再起動で反映される"
echo "(注) PHP-S は PHP 組み込みサーバ(php -S)のプロセス数。PHP 更新後は php-fpm と同様に再起動が必要"
