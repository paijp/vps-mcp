# uar-guard — stopgap against Use-After-Rebirth (CVE-2026-143204/143466).
# Run as root on the host:  git pull && make -C uar-guard <target>

LIB  := /usr/local/lib/uar-guard
UNIT := /etc/systemd/system/uar-guard.service
CONF := /etc/uar-guard.conf

.DEFAULT_GOAL := help
.PHONY: help install watch enable disable status log uninstall

help:
	@printf "uar-guard — stopgap for Use-After-Rebirth until a fixed kernel ships\n\n"
	@printf "  make watch      Log the exploit pattern only (start here, check for false hits)\n"
	@printf "  make enable     Log it and SIGKILL the process that does it\n"
	@printf "  make disable    Stop and disable the guard (remove once the kernel is fixed)\n"
	@printf "  make status     Show the mode and whether it is running\n"
	@printf "  make log        Show hits from the journal\n"
	@printf "  make uninstall  disable + remove installed files\n"

install:
	@command -v bpftrace >/dev/null || dnf -y install bpftrace
	install -D -m 644 uar-guard.bt $(LIB)/uar-guard.bt
	install -m 644 uar-guard.service $(UNIT)
	systemctl daemon-reload

watch: install
	echo UAR_MODE=0 > $(CONF)
	systemctl enable uar-guard.service
	systemctl restart uar-guard.service
	@$(MAKE) --no-print-directory status

enable: install
	echo UAR_MODE=1 > $(CONF)
	systemctl enable uar-guard.service
	systemctl restart uar-guard.service
	@$(MAKE) --no-print-directory status

disable:
	-systemctl disable --now uar-guard.service
	@$(MAKE) --no-print-directory status

status:
	@printf "mode:   %s\n" "$$(grep -q UAR_MODE=1 $(CONF) 2>/dev/null && echo kill || echo watch)"
	@printf "active: %s\n" "$$(systemctl is-active uar-guard.service 2>/dev/null)"
	@printf "hits:   %s\n" "$$(journalctl -u uar-guard -q -o cat 2>/dev/null | grep -c 'UAR-GUARD \(seen\|killed\)')"

log:
	@journalctl -u uar-guard -o short-iso --no-pager | grep 'UAR-GUARD' || true

uninstall: disable
	rm -f $(UNIT) $(CONF)
	rm -rf $(LIB)
	systemctl daemon-reload
