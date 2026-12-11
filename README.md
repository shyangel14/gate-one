# Gate One

Gate One is the workshop for my VODKA / LARD work: build and profiling scripts, performance patches, and the research for a shared-PC co-op mod.

It holds only my own files. The upstream projects it builds on are cloned next to it and are gitignored:

| Upstream | Where it lives locally |
|---|---|
| [skuza-oss/vodka](https://github.com/skuza-oss/vodka) | `vodka/`, `vodka-0.x.x/`, `vodka-sweep-src/` |
| [larpcity/larp](https://github.com/larpcity/larp) | `larpcity/` |

## What's here

| Path | What it is |
|---|---|
| `build-exp.ps1` | Builds a branch into the separate experiment install (`vodka-exp`), leaving the main install alone |
| `run-cardtimes.ps1` | Starts the game with VODKA's GPU timing on and logs where the card's time goes |
| `profile-nsys.ps1`, `nsys-probe*.ps1` | Nsight Systems capture helpers |
| `*.diff` | Patches against upstream VODKA (fence waits, heap-feed shards) |
| `000*.patch` | `git am` patches: native ultrawide output, DualSense rumble / adaptive triggers / light bar |
| `HANDOFF-angel-port.md` | Notes for picking up the angel-port work |
| `coop/` | Co-op mod research: hook findings (`M1-findings.md`) and the `xref` RE helper (Rust) |
| `profiles/` | Profiling results. Raw logs and `.nsys-rep` captures stay local |

## Co-op mod

The goal is two players in one game instance: one on pad 1, one on pad 2, with alternate-frame split-screen (even frames render camera A, odd frames camera B, and each frame fills its half of the screen). See [`coop/M1-findings.md`](coop/M1-findings.md).

## Setup

The scripts expect this repo at `G:\Games\Vodka-lard` with the upstream clones beside it. Run them from a normal PowerShell. None need admin.

## License

The patches in this repo modify GPL-3.0 code (VODKA, LARP) and are covered by GPL-3.0 when distributed.
