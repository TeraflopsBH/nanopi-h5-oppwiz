<p align="center">
  <img src="assets/nanopi-h5-oppwiz-logo.png" alt="NanoPi H5 OPP Wizard" width="auto">
</p>
<br>

# NanoPi Neo Plus2 (Allwinner H5) OPP Wizard
`{nanopi-h5-oppwiz}`
<br>


Interactive TUI and CLI utility, mainly intended for DietPi, on the **NanoPi Neo Plus2** (Allwinner H5). It validates, compiles, applies, verifies, and reverts a Device Tree overlay (`h5-1300mv-opp`) to expose CPU Operating Performance Points (OPPs) up to **1368 MHz** at **1.30 V** (`1300000` uV).

Originally written for DietPi-based NanoPi Neo Plus2 boards, it may work on other Allwinner H5 NanoPi hardware, though it has not been tested on other boards.

<br>
<p align="center">
  <img width="auto" alt="whiptail interactive menu" src="https://github.com/user-attachments/assets/0d4f35e4-95ad-46eb-8236-dbbf4804981d" />
</p>
<br>

## Features

- Interactive TUI & CLI fallback: Adapts to terminal resizing (`40x12` minimum) and automatically falls back to numbered text prompts when no interactive terminal is available.
- Safe `dietpiEnv.txt` updates: Consolidates duplicate `user_overlays=` entries, preserves unrelated overlays, writes timestamped `.bak.*` backups, and syncs changes to disk.
- DTS validation & auto-generation: Checks for `allwinner,sun50i-h5` and `/opp-table-cpu`, compiles with `dtc` (auto-installing `device-tree-compiler` via `apt-get` if missing), or writes a default `h5-1300mv-opp` DTS when none is found.
- Runtime & disk diagnostics: Reports `user_overlays`, primary/alt `.dtbo` presence, `cpufreq` frequencies, dynamic `vdd-cpux` regulator lookup, SoC temperature, DT `opp-1368000000` voltage, and `dmesg` OPP warnings.

## Background

Manufacturer/FriendlyARM BSP kernels for the Allwinner H5 ship with OPP tables reaching roughly 1.37–1.4 GHz, whereas mainline-based DietPi builds cap H5 scaling at `1008000` kHz by default for thermal and voltage-regulation safety. Because frequency steps live in the Device Tree rather than runtime sysfs tunables, an overlay is required to expose higher OPPs.


## Usage

Download the script and run it without arguments on a TTY to launch the interactive menu; without a TTY and without a subcommand, it defaults to `status`.

```bash
sudo nanopi-h5-oppwiz.sh [options] [subcommand]
```

### Subcommands

| Subcommand | Description |
| --- | --- |
| `wizard` | Interactive menu (default on a TTY) |
| `install` | Validate/write DTS, install `dtc` if needed, compile `.dtbo`, update `/boot/dietpiEnv.txt` |
| `revert` | Remove `h5-1300mv-opp` from `user_overlays=` (keeps other overlays) and delete the primary `.dtbo` |
| `status` | Print disk/DT/regulator/thermal report (`0` = applied, `2` = stock, `3` = partial) |
| `check-dts` | Validate DTS syntax and `allwinner,sun50i-h5` / `/opp-table-cpu` markers |
| `verify` | Check `.dtbo`, `user_overlays=`, `1368000` kHz availability, `vdd-cpux` at `>= 1104000` kHz, and `dmesg` |
| `guide` | Display the built-in reference text |

### Options

| Flag | Description |
| --- | --- |
| `--dry-run` | Preview changes (including `diff -u` for `/boot/dietpiEnv.txt`) without mutating files |
| `--force` | Bypass already-applied / already-reverted skip checks |
| `--force-clean-alt` | Also remove `/boot/dtb/allwinner/overlay/h5-1300mv-opp.dtbo` during `revert` |
| `--dts-file <path>` | Use an explicit `.dts` file (overrides `PWD` -> `/root` lookup) |
| `-h`, `--help` | Print the usage summary |

## DTS Resolution Order

When installing, the script resolves the source `.dts` in this order:

1. `--dts-file <path>`
2. `<PWD>/h5-1300mv-opp.dts`
3. `/root/h5-1300mv-opp.dts`
4. Write a new default `h5-1300mv-opp.dts` to `PWD` (if writable) or `/root`

## Safety & Notes

- Modifying OPPs and voltages can cause instability, throttling, or overheating - keep serial/recovery access and backups ready before rebooting.
- `install` and `revert` exit with `10` when no action is needed (already applied or already stock, unless overridden).
- Pass `--dts-file` (or preserve your working directory) when invoking via `sudo` if your `.dts` lives in your user home directory.
