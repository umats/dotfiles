# bili proxy as a systemd user service — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep each user's bili proxy alive across T3 restarts of Claude Code, so Claude's bili MCP server never sees a dead proxy at startup and never drops the `mcp__bili__*` tools.

**Architecture:** Today bili's `SessionStart` hook spawns the proxy inside the claude process's systemd scope (`t3code-claude-*.scope`). T3 kills the scope, taking the proxy down, and on the next launch Claude's bili MCP lists its tools before the hook brings the proxy back. That fails with `TOOLS_LIST_FAILED`, and Claude never lists them again. Fix: a NixOS-declared user service `bili-proxy.service` runs `bili start` on the user's port in its own cgroup, ordered before `t3code.service`. The repo's bili config sets `native.attachExternal: true` so the hook attaches to that daemon instead of refusing it.

**Tech Stack:** NixOS module (`~/iac/nixos`), bash `setup.sh` + its test (`~/iac/dotfiles`), billion-context 0.1.216.

**Spec:** Diagnosis in this session. Verified facts:
- With default config, the hook refuses a `bili start` daemon on its pinned port: `bili: port N is held by a lifecycle-less bili proxy ... set native.attachExternal=true`.
- With `{"native":{"attachExternal":true}}` the hook prints `proxy attached at http://127.0.0.1:N` and spawns nothing (it warns that the proxy has no watchdog, which is expected).

## Global Constraints

- Port source of truth stays `~/.config/billion-context/billion-context.json` `.claude.nativePort`, written per user by `setup.sh` (`BILI_PORTS`, umats=18791, else the repo default 18790). The service reads it at start and never falls back to a default; nothing duplicates ports in Nix.
- bili is installed per user by `setup.sh` at `~/.local/bin/bili` (npm, self-updating). Not packaged by Nix.
- Users: the same `[username] ++ additionalUsernames` set as `roles/t3code.nix` (`ConditionUser` list). Linger is already on for them.
- Bind 127.0.0.1 only.
- nixos style: alejandra, statix, deadnix (`nix flake check`).
- No commits or deploys unless the user asks. No `nixos-rebuild switch` by the agent.

## Review Focus

1. **bili self-update.** A plain `bili start` daemon is never rotated by hooks (`rotateStalePredecessor` needs a lane and an armed watchdog), so after an update new hooks see `code-fingerprint-mismatch`. Fix: set `ACP_AUTO_RESTART_ON_UPDATE=1` on the unit only. bili's `performSelfRestart` spawns a non-detached replacement, waits until it listens, then exits 0. `ExitType=cgroup` keeps the unit active while that replacement lives, so systemd neither kills it nor restarts. A gap remains: bili closes the listener, drains for up to 10s, then starts the replacement, so the port refuses connections for a few seconds once per release. That is accepted, since bili offers nothing better. The setting does not go in `claude/bili.json`, because that would also reach hook-spawned and pi proxies.
2. **Missing config, or config without a numeric `nativePort`.** Never fall back to 18790, tsubus's port, which umats could hijack. Use `ConditionPathExists` on the config, exit 78 from the script, and `RestartPreventExitStatus=78`.
3. **Restart gap and port squatting.** A session that starts while the service is down spawns an in-scope proxy, bringing the original bug back. Use a flat `RestartSec=2s` with `StartLimitIntervalSec=0`. Don't use `RestartSteps`: systemd's restart counter never resets while the unit runs, so stepped delays would grow permanently. Use `stopIfChanged = false` so a NixOS switch restarts the unit instead of stopping and starting it. An `ExecStartPost` polls `/__bili/health` for up to 15s, so units ordered after this one start only once it listens.
4. **bili installed or reconfigured after boot.** Conditions are only checked at start. Whenever the unit exists, `setup.sh` restarts it if it rewrote the config and otherwise starts it (a no-op when it is running). Without a user bus, it prints a hint.
5. **Restarting T3 needlessly.** The dependency is declared on the bili side (`wantedBy` plus `before` on `t3code.service`), so the t3code drop-in and its `restartTriggers` stay untouched. The Node runtime is `pkgs.nodejs_latest` (26.x), the same as today's proxies.

---

### Task 1: NixOS user service `bili-proxy`

**Files:**
- Modify: `~/iac/nixos/modules/nixos/roles/t3code.nix`, which already owns the per-user T3 wiring. Do not change the `dropin` string.

**Interfaces:**
- Produces: user unit `bili-proxy.service`, which is wanted by `default.target` and `t3code.service` and ordered before `t3code.service`.

- [ ] **Step 1: Add** `systemd.user.services.bili-proxy`:
  - `description = "billion-context proxy for Claude Code (outside T3's agent scopes)"`
  - `wantedBy = ["default.target" "t3code.service"]; before = ["t3code.service"];`
  - `unitConfig`:
    - `ConditionUser = map (u: "|${u}") users;`
    - `ConditionPathExists = ["%h/.local/bin/bili" "%h/.config/billion-context/billion-context.json"];`
    - `StartLimitIntervalSec = 0;`
  - `path = [pkgs.nodejs_latest pkgs.jq pkgs.curl];` (the bili shim is `#!/usr/bin/env node`)
  - `environment.ACP_AUTO_RESTART_ON_UPDATE = "1";`
  - `stopIfChanged = false;`
  - `serviceConfig`:
    - `Restart = "always"; RestartSec = "2s";`
    - `RestartPreventExitStatus = 78; ExitType = "cgroup";`
  - `script`:
    - `port=$(jq -r '.claude.nativePort // empty' "$HOME/.config/billion-context/billion-context.json" || true)`
    - `[[ $port =~ ^[0-9]+$ ]] || { echo "bili-proxy: no numeric .claude.nativePort in billion-context.json (run setup.sh claude)" >&2; exit 78; }`
    - `exec "$HOME/.local/bin/bili" start --host 127.0.0.1 --port "$port"`
  - `postStart`: read the port the same way, then loop up to 15s (`for _ in $(seq 30); do curl -sf "http://127.0.0.1:$port/__bili/health" >/dev/null && exit 0; sleep 0.5; done; exit 0`). It never fails the unit; it only delays dependants. Add `coreutils` to `path` for `seq`/`sleep` if the generated PATH lacks them.
- [ ] **Step 2: Validate.**
  - Run `nix flake check` in `~/iac/nixos`: it must pass.
  - Run `nix build .#nixosConfigurations.meiwa.config.system.build.toplevel --no-link --print-out-paths`, then read `<out>/etc/systemd/user/bili-proxy.service` and check:
    - the conditions
    - `StartLimitIntervalSec=0`, `RestartPreventExitStatus=78`, `ExitType=cgroup`, `RestartSec=2s` and `X-StopIfChanged=false`
    - `Before=` and `WantedBy` for `t3code.service`
    - the env var, the node-26 path and the scripts
  - Also confirm that the t3code drop-in text is unchanged.
  - Run the generated start script by hand against a scratch HOME:
    - Set it up: symlink `$HOME/.local/bin/bili` to the real shim, export `ACP_AUTO_UPDATE=0` and `BILI_ADVISORY_CHECK=0` so the real install is never updated, and use port 18795.
    - With no `nativePort` the script must exit 78. With `nativePort` 18795 it must serve `/__bili/health`. Kill it afterwards.

### Task 2: Hook attach config, and start/restart from `setup.sh`

**Files:**
- Modify: `~/iac/dotfiles/claude/bili.json`: add `"native": {"attachExternal": true}` only.
- Modify: `~/iac/dotfiles/setup.sh`:
  - New function `bili_service CHANGED` (1 if `bili_file` wrote the config, otherwise 0), called in non-check mode: `bili_service 0` just before the early `return` on the unchanged path (`extra_ok`), and `bili_service 1` after `write_file`.
  - If `command -v systemctl` fails, do nothing.
  - If `systemctl --user cat --no-pager bili-proxy.service >/dev/null 2>&1` fails: print `bili-proxy: no user unit or no user bus; start it with systemctl --user start bili-proxy`, but only when CHANGED=1. Otherwise stay quiet.
  - Otherwise run `systemctl --user restart` (CHANGED=1) or `systemctl --user start` (CHANGED=0) on `bili-proxy.service`. On failure print `bili-proxy: <verb> failed (systemctl --user status bili-proxy)`. Restart prints `bili-proxy: restarted (in-flight requests were dropped)`.
  - One comment line near `BILI_PORTS`: the NixOS `bili-proxy` user service reads this port from the bili config.
- Test: `~/iac/dotfiles/test/setup_test.sh`

- [ ] **Step 1: Failing test** `test_bili_proxy_service`:
  - Add a `systemctl` stub to `write_stubs`. It logs `systemctl $*` to `$HOME/calls.log` and exits 0, except `cat`, which exits 1 unless `STUB_BILI_UNIT=1`. Unset `STUB_BILI_UNIT` in `new_env`.
  - Case A: with `STUB_BILI_UNIT=1`, a fresh `setup.sh claude` logs `systemctl --user restart bili-proxy.service`.
  - Case B: a second run logs `systemctl --user start bili-proxy.service` and no new restart.
  - Case C: a fresh env without `STUB_BILI_UNIT` logs no restart or start, and the output contains `bili-proxy: no user unit`.
  - Assert `jq -e '.native.attachExternal == true' "$SOURCE_REPO/claude/bili.json"`, which pins the real repo file.
- [ ] **Step 2: Run** `bash test/setup_test.sh`. The new test fails.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `bash test/setup_test.sh`. Everything passes. Run `shellcheck setup.sh test/setup_test.sh` if it is available.

### Task 3: Rollout (user-driven, documented in the final report only)

Order matters. `attachExternal` is harmless while no daemon runs, so the config goes first:
1. As tsubus and as umats, run `~/iac/dotfiles/setup.sh claude`. This writes `attachExternal` and prints the "no user unit" hint.
2. Run `sudo nixos-rebuild switch --flake ~/iac/nixos#meiwa`. The user-unit switch starts `bili-proxy` for the lingering users; T3 is not restarted, because the drop-in is unchanged. Every later nixpkgs bump that changes the node or jq store path restarts `bili-proxy` during a switch, dropping in-flight requests.
3. Per user, check `systemctl --user status bili-proxy`. If it is retrying because an old scope-owned proxy holds the port, kill that pid (it is in `/tmp/bili-proxy-<port>.log` or `ss -ltnp`), then run `systemctl --user restart bili-proxy`.
4. Check the cgroup with `systemctl --user status bili-proxy`: the process sits under `bili-proxy.service`. A new claude session's hook output contains `proxy attached at`, and `mcp__bili__compress` is available after a T3 restart.
5. Self-update can't be forced while the installed version is latest, so it is unverified until the next release. After one, `curl -s 127.0.0.1:<port>/__bili/status | jq .stale` should be `false` once bili's self-restart has run, and `systemctl --user status bili-proxy` shows no restart in between (ExitType=cgroup).
