# Handoff: angel-port rename + simple launcher (ready to build, not built)

Repo: `G:\Games\Vodka-lard\vodka` · branch `pipelining` · **nothing committed**.
The user asked to wait before building. Build only when they say so.

## What was done (another session, all uncommitted)

1. **Simplified Play page** in the existing Tauri launcher (`launcher/src/main.ts`, `shell.css`):
   - Quality preset tiles: Performance / Balanced / Quality / Native. They set `upscaler` (DLSS on NVIDIA, else FSR) and `upscaler_mode`. Native sets `upscaler=off` and turns frame generation off. A hand-tuned mix shows a "Custom" tag (or "Auto" when the upscaler is left at its default).
   - Frame generation is an on/off switch (2x; DLSS FG when Streamline is installed, else FSR). It's disabled under Native.
   - Display row (resolution + FPS cap) and Console profile (Series S/X).
2. **Rebrand VODKA → angel-port** (the user chose "brand + exe names"):
   - Game binary: `vodka.exe` → **`angel-port.exe`** (`apps/larp/Cargo.toml` `[[bin]] name`). The Cargo **package is still `larp`**, so `cargo build -p larp` produces `angel-port.exe`.
   - Launcher: Tauri `productName`/title `angel-port`, identifier **`app.angelport.launcher`** (was `app.skuza.vodka`). `main.rs::import_vodka_config` copies `%APPDATA%\app.skuza.vodka\launcher-config.json` into the new folder on first start.
   - `config.rs`: `CORE_EXE = "angel-port.exe"`, `LEGACY_CORE_EXE = "vodka.exe"`. Detection and migration go larp.exe → angel-port.exe/vodka.exe and vodka.exe → angel-port.exe.
   - Release packaging (`scripts/build-release.ps1`): `angel-port.exe`, `angel-port-launcher.exe`, `dist\angel-port-win64` + `angel-port-win64.zip`.
   - The Fluxer/Ko-fi rail buttons and their links were removed. The README now credits "based on VODKA by skuza and larp" (GPL), and the CHANGELOG has an "Unreleased — angel-port" entry.
   - **Kept on purpose:** the updater (`updater.rs`) still pulls **VODKA** releases (user's choice); its UI says "Replaces angel-port … with VODKA". `LARP_*` env vars, `larp-*` crates, localStorage keys, README benchmark tables (measured on VODKA builds), old changelog entries, `scripts/publish-mirror.ps1`, and folder names (`Vodka-lard`, `vodka`, `vodka-exp`) are unchanged.
3. **New default theme "Angel"** (navy / white / pink accent `#ff8cc6` / blue `#8ec5ff`). It replaces the earlier "Frost". It's stored as backend preset `obsidian` + explicit colors (like "Ink"), so `LARP_OVERLAY_THEME` carries the colors to the in-game F9/F10 overlay without a new overlay preset. Defined in `palette.ts`, `theme.css`, and `config.rs` (`ANGEL`, the default for fresh installs).
4. The user's own scripts outside the repo (`G:\Games\Vodka-lard\build-exp.ps1`, `run-cardtimes.ps1`, `profile-nsys.ps1`, `nsys-probe-game.ps1`) now use `angel-port.exe` and the process name `angel-port, vodka`. They read the config from `app.angelport.launcher`, falling back to `app.skuza.vodka`.

## Verified

- `pnpm run build` in `launcher\` (tsc + vite): OK.
- `cargo test --locked` in `launcher\src-tauri`: 31 passed, 1 ignored (includes the new `default_theme_is_angel_and_valid` and `migrates_vodka_exe_to_angel_port_exe`).
- `cargo check --locked -p larp --target x86_64-pc-windows-msvc` (with `DXC` set): OK.
- UI checked in a browser with a mocked Tauri bridge only. **Not yet run as the real Tauri app or with the real game.**

## ⚠ Not from that session: co-op work is in the tree

These changes belong to separate co-op mod work and are **not** part of the rename:
`apps/larp/src/run.rs` (modified), `crates/larp-hle/src/lib.rs` (modified), `crates/larp-hle/src/coop.rs` (new, untracked).
A build from this tree **includes them**. Ask the user whether they should be in this build, and keep them out of any rename commit.

## How to build (when the user says go)

1. Launcher first, so the packager can pick it up:
   `cd G:\Games\Vodka-lard\vodka\launcher` → `pnpm install` → `pnpm tauri build`
   (outputs `launcher\src-tauri\target\release\larp-launcher.exe`; the packager renames it to `angel-port-launcher.exe`).
2. Game + package: `G:\Games\Vodka-lard\vodka\scripts\build-release.ps1` (optional `-TargetDir <cargo target>`, `-SkipBuild`, `-LauncherExe <path>`). It sets `-C target-cpu=x86-64-v3` and compiles the replacement shaders. Output: `vodka\dist\angel-port-win64\`, `angel-port-win64.zip`, and `SHA256SUMS.txt` (overwritten).
3. The old install `vodka\dist\vodka-win64\` (which the user currently plays from) is **left untouched**. The new build goes beside it.

## After the first run of the new build

- Windows treats `angel-port.exe` as a new program: run **PC Setup → Apply all recommended** once to re-apply the NVIDIA driver profile (`nvprofile`, keyed to the exe path) and the High-performance GPU preference.
- Check that the launcher shows the Angel theme, kept the game path (config import), and finds `angel-port.exe`.
