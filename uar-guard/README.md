# uar-guard (moved)

The Use-After-Rebirth stopgap (CVE-2026-143204, CVE-2026-143466) now lives
in its own repository, rewritten as a BPF LSM program:

**https://github.com/paijp/uar-guard**

## Why the version that was here is not enough

The bpftrace version that used to be in this directory let the dangerous
call run and then sent SIGKILL to the caller. That can be bypassed:

- **A shared socket survives.** If the socket is shared with another
  process (fork, or passed over a UNIX socket), the process that made the
  transition is killed but the other one keeps the socket, still in the
  dangerous state, and can carry on.
- **The kill is late.** The kernel work of the transition is already done,
  and other threads of the process may run on other CPUs until the signal
  is delivered.

In testing it stopped the socket transitions the public exploit is reported
to use (the exploit itself was never run against it), but it would not stop
an attacker who knows how the guard works. The new version refuses the call with `EPERM` before
it runs, so the dangerous state is never created.

## Moving to the new version (as root)

The service name and `/etc/uar-guard.conf` (mode and `MAILTO`) are the
same, so the new version replaces the old one in place:

```
git clone https://github.com/paijp/uar-guard && cd uar-guard
make enable
make test        # expect: mode=block: 0 failure(s)
```

Then remove the old script, which is no longer used:

```
make -C <this directory> clean-old
```

To remove the old version without installing the new one, run
`make -C <this directory> uninstall`.
