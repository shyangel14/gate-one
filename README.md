<div align="center">

<img src="assets/banner.svg" alt="Gate One" width="100%"/>

<br/>

˚ ༘ ♡ ⋆｡˚ &nbsp; **my lil workshop for VODKA / LARD** &nbsp; ˚｡⋆ ♡ ༘ ˚

scripts, patches & co-op mod research, all in one pretty place (◕‿◕✿)

<br/>

![license](https://img.shields.io/badge/license-GPL--3.0-ff8cc6?style=for-the-badge&labelColor=ffe3f1)
![made with](https://img.shields.io/badge/made_with-PowerShell_%26_Rust-c995f2?style=for-the-badge&labelColor=f3e8ff)
![status](https://img.shields.io/badge/status-in_progress-ffb3d9?style=for-the-badge&labelColor=ffe3f1)
![vibe coded](https://img.shields.io/badge/100%25-vibe_coded-ff6fb5?style=for-the-badge&labelColor=ffe3f1)

</div>

<br/>

> [!CAUTION]
> **✧ disclaimer: this whole repo is vibe-coded (even this read-me) ✧**
>
> Almost everything here was written together with an AI, then tried until it seemed to work (￣▽￣;)
> Nobody has properly reviewed or audited it. It may be wrong, fragile, or break your install.
> Read anything before you run it, and back up your game and saves first ♡

<br/>

## ✿ ˚ ‧ about ‧ ˚ ✿

Gate One is where I keep my own VODKA / LARD work: build and profiling scripts, performance and controller patches, and the research for a shared-PC co-op mod ₍ᐢ. .ᐢ₎

It holds **only my files** ♡ the upstream projects it builds on are cloned right next to it and are gitignored:

| ⊹ upstream ⊹ | ⊹ where it lives locally ⊹ |
|:---:|:---:|
| [skuza-oss/vodka](https://github.com/skuza-oss/vodka) | `vodka/` · `vodka-0.x.x/` · `vodka-sweep-src/` |
| [larpcity/larp](https://github.com/larpcity/larp) | `larpcity/` |

<br/>

## ❀ ⋆ what's inside ⋆ ❀

| ✧ path | ✧ what it is |
|---|---|
| `build-exp.ps1` | builds a branch into the separate experiment install (`vodka-exp`), leaving the main install alone |
| `run-cardtimes.ps1` | starts the game with VODKA's GPU timing on and logs where the card's time goes |
| `profile-nsys.ps1` · `nsys-probe*.ps1` | Nsight Systems capture helpers |
| `*.diff` | patches against upstream VODKA (fence waits, heap-feed shards) |
| `000*.patch` | `git am` patches: native ultrawide output, DualSense rumble / adaptive triggers / light bar |
| `HANDOFF-angel-port.md` | notes for picking up the angel-port work |
| `coop/` | co-op mod research: hook findings (`M1-findings.md`) and the `xref` RE helper (Rust) |
| `profiles/` | profiling results; raw logs and `.nsys-rep` captures stay local |

> [!WARNING]
> ✿ **vibe-coded patches** ✿ the `.diff` and `.patch` files were made by vibing, not by careful engineering.
> They aren't upstream-approved and haven't been tested beyond "it ran on my PC" (´･ω･\`)

<br/>

## ♡ ୨୧ co-op mod ୨୧ ♡

> two players, one game, one couch (˶ᵔ ᵕ ᵔ˶)

The goal is two players in one game instance: one on pad 1, one on pad 2, with **alternate-frame split-screen** ✦ even frames render camera A, odd frames render camera B, and each frame fills its own half of the screen.

✧ read the findings so far → [`coop/M1-findings.md`](coop/M1-findings.md)

> [!NOTE]
> ୨୧ the co-op research is vibe-coded too: addresses and hook notes were worked out with AI help and may be plain wrong. Double-check before you build anything on them (・・;)

<br/>

## ⋆ ˚｡ setup ｡˚ ⋆

┊ the scripts expect this repo at `G:\Games\Vodka-lard` with the upstream clones beside it<br/>
┊ run them from a normal PowerShell<br/>
┊ none of them need admin ( ˘ ³˘)♡<br/>
┊ they're vibe-coded, so read them first and run them at your own risk

<br/>

## ✦ license ✦

The patches in this repo modify GPL-3.0 code (VODKA, LARP) and are covered by GPL-3.0 when distributed.

Like GPL-3.0 says, it all comes **with no warranty**, and since it's vibe-coded, that goes double ♡

<br/>

<div align="center">

‧₊˚ ✧ ┈┈┈┈┈┈┈ ♡ ┈┈┈┈┈┈┈ ✧ ˚₊‧

made with love, way too many frame captures & a whole lot of vibes (｡•̀ᴗ-)✧

<sub>✧ one last time: vibe-coded, no warranty, use at your own risk ✧</sub>

</div>
