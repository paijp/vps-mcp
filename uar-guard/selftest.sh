#!/bin/sh
# uar-guard selftest: run each watched pattern (harmless, selftest.py) as
#   nobody   an unprivileged user              enable: killed
#   hostroot root on the host                  enable: seen (spared)
#   nsroot   root in its own PID namespace,    enable: killed
#            standing in for container root
# and check the guard's verdict and the exit code. watch: all seen, exit 0.
# Exit status: number of failures.
cd "$(dirname "$0")" || exit 1
mode=$(grep -q '^UAR_MODE=1' /etc/uar-guard.conf 2>/dev/null && echo kill || echo watch)
f=/tmp/uar-guard-selftest.py
cp selftest.py "$f" && chmod 644 "$f" || exit 1
fail=0

for who in nobody hostroot nsroot; do
	case $who in
	nobody)   run="setpriv --reuid=nobody --regid=nobody --clear-groups python3 $f" ;;
	hostroot) run="python3 $f" ;;
	nsroot)   run="unshare --pid --fork --mount-proc python3 $f" ;;
	esac
	if [ "$mode" = kill ] && [ "$who" != hostroot ]; then
		want=killed; wantrc=137
	else
		want=seen; wantrc=0
	fi
	for c in 143204 143204b 143466; do
		sleep 1	# keep each run in its own second for --since
		start=$(date +%s)
		# inner sh: its "Killed" notice goes to /dev/null, not the screen
		rc=$(sh -c "$run $c >/dev/null 2>&1; echo \$?" 2>/dev/null)
		sleep 1
		got=$(journalctl -u uar-guard --since "@$start" -o cat \
		      | grep "CVE-2026-${c%b}" | tail -1 | awk '{print $2}')
		if [ "$got" = "$want" ] && [ "$rc" = "$wantrc" ]; then r=OK; else r=FAIL; fail=$((fail+1)); fi
		printf "%-4s %-8s CVE-2026-%-7s %-6s exit=%-3s (want %s, exit=%s)\n" \
		       "$r" "$who" "$c" "${got:-none}" "$rc" "$want" "$wantrc"
	done
done
rm -f "$f"
echo "mode=$mode: $fail failure(s)"
exit "$fail"
