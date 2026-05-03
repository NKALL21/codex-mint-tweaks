# codex-mint-tweaks

Personal post-install tweaks for [Codex Desktop on Linux](https://github.com/ilysenko/codex-desktop-linux), targeting Linux Mint 22.x but works on any Ubuntu 24.04-based distro.

Mitigates the well-known **upstream OpenAI CPU/GPU bugs** in Codex Desktop's bundled webview:

- [openai/codex#17394](https://github.com/openai/codex/issues/17394) — `git stable-metadata` worker loop in non-git workspaces
- [openai/codex#16857](https://github.com/openai/codex/issues/16857) — high GPU from spinner/shimmer animation
- [openai/codex#11877](https://github.com/openai/codex/issues/11877) — TUI animations excessive output
- [openai/codex#16849](https://github.com/openai/codex/issues/16849) — `open-in-targets` error retry loop
- [openai/codex#7972](https://github.com/openai/codex/issues/7972), [#17730](https://github.com/openai/codex/issues/17730), [#17856](https://github.com/openai/codex/issues/17856), [#16231](https://github.com/openai/codex/issues/16231), [#3022](https://github.com/openai/codex/issues/3022), [#11738](https://github.com/openai/codex/issues/11738), [#10846](https://github.com/openai/codex/issues/10846), [#17429](https://github.com/openai/codex/issues/17429), [#20295](https://github.com/openai/codex/issues/20295) — related high-CPU reports

Reddit discussion: [r/codex — Has anyone noticed Codex in VS Code using high CPU while idle?](https://www.reddit.com/r/codex/comments/1suvg6s/has_anyone_noticed_codex_in_vs_code_using_high/)

## What this does

| # | Tweak | Why |
|---|---|---|
| 1 | `apt install ydotool ydotoold at-spi2-core` | Computer Use input synthesis + AT-SPI accessibility |
| 2 | Installs `ydotoold.service` systemd unit | Ubuntu 24.04 / Mint 22.x ships the binary without one |
| 3 | Adds user to the `input` group | Required for `/dev/uinput` access (re-login needed) |
| 4 | Runs `codex-computer-use-linux setup` | Flips GNOME accessibility on (works on Cinnamon too) |
| 5 | Disables `codex-update-manager.service` | Background daemon was contributing to CPU |
| 6a | Patches `use-git-stable-metadata-*.js` | Failed `stable-metadata` resolves to `null` instead of triggering React Query retry storm |
| 6b | Patches `index-*.js` | `experimentalFeature/enablement/set` swallows errors instead of looping on unsupported features (e.g. `workspace_dependencies`) |
| 6c | Injects `codex-anim-fix.css` | Disables shimmer/spinner infinite animations + forces reduced-motion globally |
| 7 | Installs `~/.local/bin/codex-desktop-capped` | Runs Codex inside a systemd cgroup: `CPUQuota=200%`, `IOWeight=10`, `MemoryHigh=4G`, `nice -n 5` |
| 8 | User-local desktop entry override | Application-menu launcher uses the cap |
| 9 | Sets `~/.config/codex-desktop/settings.json` | Enables Computer Use UI (`codex-linux-computer-use-ui-enabled: true`) |
| 10 | (`--wipe-profile`) Wipes Electron profile + Codex history | Old workspace-root hints / stale thread state can re-trigger the loops on launch |

## Prerequisites

- Linux Mint 22.x or Ubuntu 24.04+ (other Debian/Ubuntu derivatives may work, untested)
- `codex-desktop` already installed at `/opt/codex-desktop`. Build from [ilysenko/codex-desktop-linux](https://github.com/ilysenko/codex-desktop-linux):
  ```bash
  git clone https://github.com/ilysenko/codex-desktop-linux.git
  cd codex-desktop-linux
  CODEX_LINUX_ENABLE_COMPUTER_USE_UI=1 make build-app
  CODEX_LINUX_ENABLE_COMPUTER_USE_UI=1 make package
  sudo dpkg -i dist/codex-desktop_*.deb
  ```
- `sudo` access for the apt install + writing `/opt/codex-desktop/`

## Usage

```bash
git clone https://github.com/NKALL21/codex-mint-tweaks.git
cd codex-mint-tweaks

# First time on a fresh box
./install.sh

# Also wipe profile/history (preserves auth/config/AGENTS.md/memories)
./install.sh --wipe-profile

# After every codex-desktop package upgrade — re-applies the webview patches
# and re-disables the update-manager.
./install.sh --reapply

# Best-effort undo
./install.sh --uninstall
```

After install, **log out and back in** so the `input` group activates.

Launch via the application menu (uses the cap) or:

```bash
~/.local/bin/codex-desktop-capped &
```

## Verifying

```bash
# CPU cap active?
systemctl --user list-units --type=scope | grep codex-desktop-capped

# Webview patches applied?
grep -c "catch(()=>null)" /opt/codex-desktop/content/webview/assets/use-git-stable-metadata-*.js
grep -c "experimentalFeature/enablement/set\`,t).catch" /opt/codex-desktop/content/webview/assets/index-*.js
ls /opt/codex-desktop/content/webview/codex-anim-fix.css

# Computer Use ready?
/opt/codex-desktop/resources/plugins/openai-bundled/plugins/computer-use/bin/codex-computer-use-linux doctor

# update-manager off?
systemctl --user is-active codex-update-manager     # → inactive
```

## Cosmetic side effects

The animation CSS override removes:

- Thinking shimmer (the gradient pulse while Codex is working)
- Sidebar tab shimmers
- Loading spinner rotation
- Smooth-scroll behaviour

Functional UI is unchanged. If you want any of this back, edit `patches/codex-anim-fix.css` and run `--reapply`.

## Per-machine override of the cap

The wrapper reads three env vars; set them in your shell rc to lift or tighten the cap:

```bash
export CODEX_CPU_QUOTA=400%   # 4 cores
export CODEX_IO_WEIGHT=50
export CODEX_MEM_HIGH=8G
```

## Limitations

- Patches target the minified webview output. They use regex-anchored matching, but a major OpenAI re-bundle could break the patterns. If `--reapply` reports `expected 1 match, found 0`, OpenAI changed the code; the script will leave files untouched and warn — your install is safe, just unpatched.
- The CPU cap doesn't fix the root bug, just contains it. Codex inside the cap can still feel sluggish if it's in a loop, but your other apps stay responsive.
- Computer Use window introspection (`can_query_windows`, `can_focus_windows`) needs a GNOME Shell extension and is unavailable on Cinnamon. Element-aware AT-SPI inspection and input synthesis still work — that's enough for most automation.
- The deb package overwrites `/opt/codex-desktop/` on every upgrade. Always `--reapply` after `dpkg -i`.

## Files installed

```
/etc/systemd/system/ydotoold.service          # ydotool daemon unit
~/.local/bin/codex-desktop-capped             # cap launcher wrapper
~/.local/share/applications/codex-desktop.desktop  # menu entry override
~/.config/codex-desktop/settings.json         # Computer Use UI flag
/opt/codex-desktop/content/webview/codex-anim-fix.css     # animation override
/opt/codex-desktop/content/webview/assets/*.bak           # patch backups
/opt/codex-desktop/content/webview/index.html.bak         # injection backup
```

## Files NOT touched

`~/.codex/auth.json`, `~/.codex/config.toml`, `~/.codex/AGENTS.md`, `~/.codex/memories/`, `~/.codex/skills/`, `~/.codex/plugins/`, `~/.codex/vendor_imports/` — your auth, config, and durable data are preserved even with `--wipe-profile`.

## License

MIT (do whatever).

## Related

- [ilysenko/codex-desktop-linux](https://github.com/ilysenko/codex-desktop-linux) — the Linux community port this assumes you've already installed
- [igorkuznecov/patch-codex-extension](https://github.com/igorkuznecov/patch-codex-extension) — same idea but for the VS Code extension; inspired the stable-metadata patch
