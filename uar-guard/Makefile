# uar-guard — stopgap against Use-After-Rebirth (CVE-2026-143204/143466).
# Run as root on the host:  git pull && make -C uar-guard <target>

LIB  := /usr/local/lib/uar-guard
UNIT := /etc/systemd/system/uar-guard.service
DOWN := /etc/systemd/system/uar-guard-down.service
CONF := /etc/uar-guard.conf

.DEFAULT_GOAL := help
.PHONY: help install watch enable disable status log mailtest test uninstall

help:
	@printf "uar-guard — stopgap for Use-After-Rebirth until a fixed kernel ships\n\n"
	@printf "  make watch      Log the exploit pattern only (start here, check for false hits)\n"
	@printf "  make enable     Log it and SIGKILL the process that does it\n"
	@printf "  make disable    Stop and disable the guard (remove once the kernel is fixed)\n"
	@printf "  make status     Show the mode, whether it is running, probes and hits\n"
	@printf "  make log        Show hits from the journal\n"
	@printf "  make mailtest   Send a test mail to MAILTO\n"
	@printf "  make test       Trigger each pattern as nobody, host root and namespaced root; check verdicts\n"
	@printf "  make uninstall  disable + remove installed files\n\n"
	@printf "Add MAILTO=you@example.com to watch/enable (once; it is kept) to get mail\n"
	@printf "on a hit (at most every 10 min) and when the guard cannot run.\n"

install:
	@command -v bpftrace >/dev/null || dnf -y install bpftrace
	install -D -m 644 uar-guard.bt $(LIB)/uar-guard.bt
	install -m 755 notify $(LIB)/notify
	install -m 644 uar-guard.service $(UNIT)
	install -m 644 uar-guard-down.service $(DOWN)
	touch $(CONF)
	$(if $(MAILTO),sed -i '/^MAILTO=/d' $(CONF) && echo 'MAILTO=$(MAILTO)' >> $(CONF))
	systemctl daemon-reload

watch enable: install
	sed -i '/^UAR_MODE=/d' $(CONF) && echo UAR_MODE=$(if $(filter enable,$@),1,0) >> $(CONF)
	systemctl reset-failed uar-guard.service 2>/dev/null || true
	systemctl enable uar-guard.service
	systemctl restart uar-guard.service	# returns once the probes are attached
	@$(MAKE) --no-print-directory status

disable:
	-systemctl disable --now uar-guard.service
	@$(MAKE) --no-print-directory status

status:
	@printf "mode:   %s\n" "$$(grep -q '^UAR_MODE=1' $(CONF) 2>/dev/null && echo kill || echo watch)"
	@printf "active: %s\n" "$$(systemctl is-active uar-guard.service 2>/dev/null)"
	@printf "ready:  %s\n" "$$(test -e /run/uar-guard.ready && echo yes || echo 'NO (probes not attached)')"
	@printf "probes: %s (expect 7)\n" "$$(journalctl -u uar-guard _SYSTEMD_INVOCATION_ID=$$(systemctl show -p InvocationID --value uar-guard.service) -o cat 2>/dev/null | grep -o 'Attached [0-9]* probes' | tail -1)"
	@printf "mailto: %s\n" "$$(sed -n 's/^MAILTO=//p' $(CONF) 2>/dev/null | grep . || echo '(none)')"
	@printf "hits:   %s\n" "$$(journalctl -u uar-guard -q -o cat 2>/dev/null | grep -c 'UAR-GUARD \(seen\|killed\)')"

log:
	@journalctl -u uar-guard -o short-iso --no-pager | grep 'UAR-GUARD' || true

mailtest:
	$(LIB)/notify test

# Run each pattern as nobody, as host root and as root in its own PID
# namespace (like a container) and check each verdict against the mode.
# A hit mail follows if MAILTO is set.
test:
	@test -e /run/uar-guard.ready || { echo "uar-guard is not ready (make status)"; exit 1; }
	@sh selftest.sh

uninstall: disable
	rm -f $(UNIT) $(DOWN) $(CONF) /run/uar-guard.lastmail /run/uar-guard.lastmail.down /run/uar-guard.ready
	rm -rf $(LIB)
	systemctl daemon-reload
