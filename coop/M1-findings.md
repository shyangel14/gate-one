# Co-op mod: Milestone 1 findings (hooks)

Target: retail build **1.0.2.1**, blake3 `b99f876b74d4a77f…`. RVAs are from the preferred base `0x140000000`.
Goal: you play Lucia on pad 1 and your friend plays Jason on pad 2, in one game instance with alternate-frame split-screen.

## What VODKA already knows (reusable)

| Need | Known today | Where |
|---|---|---|
| Local player ped | `LOCAL_PLAYER` global `0x0ab5_6e38`. The ECS handle is at `ped+0x9c` and the entity type at `ped+0x30` (3 = ped). | `vehicle.rs` |
| Ped pool lookup | `PED_POOL` `0x0abb_6918`, fallback `ENTITY_POOL_PED` `0x0abb_e7d8`. `ped_from_pool_ref()` checks occupancy and generation. | `vehicle.rs` |
| Ped ECS components | stride/map/pools at `0x0abb_eecc` / `eed8` / `eee8`. Vehicle component `0x47`, alt `0x46`. | `vehicle.rs` |
| Pause/menu state | `UI_FRONTEND_ACTIVE`, `USER_PAUSE`, `MENU_PAUSE`, `SYS_PAUSE`, `EXTRA_PAUSE`, `UI_MODAL_MGR` | `vehicle.rs`, `mouselook.rs` |
| Camera directors | gameplay `0x099f_ece8`, cinematic `0x098c_1470/78`, dominant `0x098c_14e8`. Render state at `+0x258`. | `vehicle.rs` |
| Look input into camera | `look_pull` `0x00e4_e3d0` fills the `LookInputBlock` that `camOrbitAimRigNode` and `camFirstPersonOrFreeCam` read (heading `+0x00`, pitch `+0x04`) | `mouselook.rs` |
| Follow-cam auto-center | call site `0x007c_5ee1` → `camFollowAutoCenter::Update` `0x00b6_9900` | `vehicle.rs` |
| Per-frame control update | `INPUT_UPDATE` `0x0223_2ff0`. Control-system subscribe `0x041c_9310`, KBM device `0x9ab1bc0`, allocator `0x4d9c140`. | `native_actions.rs` |
| Pads | SDL3 slots already enumerate several host pads. Only slot 0 reaches the title. | `gameinput/sdl.rs` |
| Hook tooling | `larp_loader::callhook::{redirect_call, after_stub, Regs}`, checked against the build hash | everywhere |
| Disassembler | `iced-x86` and `object` are already in `Cargo.lock`, so we can build an RE helper without new downloads | workspace |

## The real problem

The game has **one** control system and **one** gameplay camera, and both are bound to `LOCAL_PLAYER`. Jason exists as an AI-driven ped during story sections. No hook exists today to:
1. find **Jason's** ped specifically, as opposed to "the current player"
2. move a non-player ped from stick input
3. render the gameplay camera from a different ped

## Leading idea: swap the player each frame

Alternate-frame split-screen already needs the game to render one player per frame. So for each frame N:
- **even N:** `LOCAL_PLAYER` → Lucia, slot 0 → pad 1, render goes to the left/top half
- **odd N:** `LOCAL_PLAYER` → Jason, slot 0 → pad 2, render goes to the right/bottom half

If the game tolerates the player-ped pointer changing between frames, then **control, camera and HUD all follow for free**. That's far less work than writing a ped-puppeting system. The risk is high: the game's own character switch is a heavy, animated process, and subsystems (cameras, tasks, wanted level, audio listener, streaming focus) may cache the player and break, or need resetting on each swap.

The fallback, if the swap is unstable, is puppeting: drive Jason's motion task from pad 2 and keep the camera hooked separately. It's more work, but safer.

## M1 targets to find next (in order)

1. **Character-switch code:** the function the game uses to switch protagonists. Its write to `LOCAL_PLAYER` (`0x14ab56e38`) shows us everything that has to change together.
   - method: scan `.text` with iced-x86 for every instruction that writes `[rip+X]` where X = `0x14ab56e38`, then group the writers.
2. **Jason/Lucia identity:** a per-character id or model hash on the ped (`CPlayerInfo` or similar), so we can tell the two apart in the ped pool.
3. **Camera target:** where `camFollowPed`/the gameplay director reads its target ped. That's either confirmation that it re-reads `LOCAL_PLAYER` each frame or a second pointer to swap.
4. **Frame boundary:** a hook point once per game frame, before simulation (the `INPUT_UPDATE` caller is a candidate), to do the swap.
5. **Present split:** in the D3D12 layer, the final swapchain present, where each frame's image gets copied into its half.

## Tooling plan

A small `tools/xref` binary (Rust, iced-x86 plus object, already in the workspace):
- `xref <exe> --write-global 0x14ab56e38` lists every instruction that writes the address
- `xref <exe> --read-global …` / `--calls-to …` give us the rest
- output is RVA, function start and disassembly context

It reads the game exe **locally only**. Nothing from it is copied into the repo, matching the "no game code" rule.

## xref tool (built 2026-12-11)

`coop/xref` is a standalone crate (iced-x86 1.22 and object 0.41). Build it with `cargo build --release --manifest-path coop/xref/Cargo.toml`.
Modes are `--writes`, `--reads`, `--refs`, `--calls` and `--func <addr>`, which disassembles the whole `.pdata` function. Addresses are VAs at `0x140000000` or RVAs.
Sanity check: `--calls 0x140b69900` finds exactly the known site `0x7c5ee1`.

## Static results: `LOCAL_PLAYER` (`0x14ab56e38`)

- There are 1836 reads but only **2 direct stores**. One is init (`0x5c222f5` in `0x5c21cf0`) and the other clears it (`0x27fa0fc` in `0x27fa0e0`, after `0x1450cb0e0(&LOCAL_PLAYER)`, which looks like a tracked-pointer release).
- The address is taken (`lea`) in only 4 places:
  - **`0x1456fad00`: the "set local player ped" routine (probable).** It is 70 bytes long. It calls `0x145302dc0(&LOCAL_PLAYER, ped)`, which looks like a tracked-pointer assign, then `0x1456fad50(ped)`. Next, if the ped exists, it calls `0x144dd7510([ped+0x9c])` and then `0x140ca4dce0(result)`, and finally tail-jumps to `0x1409aef40`. This is how the player pointer changes properly, rather than a raw store.
  - **`0x140be6310`, twice (`+0x1c1`, `+0x5b0`): reads a target ped from `[obj+0x178]` and falls back to `LOCAL_PLAYER` when that's null.** It then does matrix math on the ped's position. This looks like a camera or aim helper with its own target override, which is a promising lever for pointing a view at Jason without swapping the player. Its only caller is `0x140be5bc0` (`+0x77`).
  - `0x27fa0f0`: the clear path above.
- Callers of the setter `0x1456fad00`:
  - `0x14104bc70` (`+0x372`): a large function that calls `0x140ca4970(?, 0)` first. **Prime candidate for the character switch.**
  - `0x1456faca0` (`+0x35`): a small wrapper. It calls `0x1410d5b60(ped)`, then the setter, then tail-calls `0x1456fafb0([ped+0x9c])`. Possibly "make this ped the player".
  - `0x1424a5b10` (`+0xc8`): calls the setter with `null` (teardown).

## Runtime results (2026-12-11, probe run `cardtimes-20261211-060528-exp-coop.log`, 3 swaps)

The hook installed fine (prologue matched). It logged 8 calls:

| # | time | caller | new ped | model_info | what it was |
|---|---|---|---|---|---|
| 1 | 11:08:19 | `0x104bfe7` (`0x104bc70`) | `…885c0` h `0x460000` | `…601c0` | load: initial player |
| 2 | 11:08:21 | `0x56facda` (wrapper) | `…886c0` h `0x460001` | `…60700` | load: second ped, 1.7 s later |
| 3 | 11:09:47 | `0x24a5bdd` | null | — | teardown (load/restart) |
| 4 | 11:09:51 | `0x104bfe7` | `…886c0` h `0x860001` | `…601c0` | load again |
| 5 | 11:09:52 | wrapper | **`…889c0`** h `0x1060004` | **`…60460`** | load settles on protagonist A |
| 6 | 11:10:27 | wrapper | **`…897c0`** h `0x1060012` | **`…60700`** | swap 1 → protagonist B |
| 7 | 11:11:05 | wrapper | `…889c0` | `…60460` | swap 2 → A |
| 8 | 11:11:18 | wrapper | `…897c0` | `…60700` | swap 3 → B |

What this proves:
- **The character swap goes through the wrapper `0x1456faca0` → setter `0x1456fad00`.** `0x14104bc70` is player creation at load, not the swap.
- **Both protagonists stay alive as peds while you aren't controlling them.** The same two pointers and handles alternate, and nothing gets recreated. So Jason exists the whole time, which is what both the per-frame swap and puppeting need.
- The setter only runs at the end of the swap (after the game's own transition). Calling the wrapper ourselves might give an instant swap without the animation. That needs testing.
- `model_info+0x18` is **0** for every ped, so that's not the model hash in this game. For now we tell A and B apart by their `model_info` pointers (`…60460` and `…60700`); those are fixed for the session but not across runs.
- The handle's upper bits change between loads (`0x46…` → `0x86…` → `0x106…`), which looks like a generation counter. Don't cache handles across loads.

## Next

1. ~~Which of A/B is Lucia?~~ Confirmed 2026-12-11: **A (`…889c0`, model_info `…60460`) = Lucia; B (`…897c0`, model_info `…60700`) = Jason.** These pointers are only valid for that session.
2. Find a stable id for each character, e.g. a model-name hash somewhere in model_info or a character id in the player info.
3. Experiment: an F10/hotkey that calls the wrapper `0x1456faca0` with the other protagonist's ped, once. Does it swap instantly? Does the camera follow? Does anything break?
4. If (3) is stable, try swapping on alternate frames for a few seconds, to measure the cost and find what flickers or breaks.

## F11 direct-swap experiment (2026-12-11, `cardtimes-20261211-062214-exp-coopswap.log`)

- One normal swap, then F11. The wrapper call **worked**: the setter ran (`ours=true`) and `LOCAL_PLAYER` became the other protagonist.
- **About 15 ms later the game crashed** with an access violation **on a different thread** (`0x7850`, not the input thread). It faulted at RVA `0x4f38b26`, at the start of `0x144f38b20`: `mov eax,[rcx+4]` with `rcx = 0x100277592320`, a garbage or stale container pointer.
- Stack candidates: `0x1400b06f0` → `0x144f38a80` → … `0x144f38b20`. A handle→object lookup `0x145098060` and `0x140c8e050` → `0x140c8e0f0` → `0x140c95b70` are also on the stack. None of these is identified yet.
- Pointer and handle ids changed this run: the peds were `…886c0`/`…885c0` and the model_info pointers were different (`…604e0`, `…60780`). **So model_info pointers are not stable across runs either.**
- Reading: calling the wrapper from the input-update entry swaps the player at a point in the frame where worker threads are still using player-related data. The game's own swap happens later, at a safe point, after its transition. This is most likely a race or skipped preparation, not a bad hook.
- The game's own crash handler then tried to **upload the minidump (about 70 MB) to its developer's crash server** (`submit.backtrace.io`). Whether the upload went through is unknown.

### Next approach
Don't call the wrapper from an arbitrary point. Instead:
1. Disassemble the only caller of the wrapper, `0x141eba830` (`+0x2f0`). It clears a flag at `[rdi+0xb1]` and takes the wrapper's flags from `[rax+0x2b]`, so it's the game's swap state machine.
2. Either queue a swap through that state machine (safe, but with the game's transition), or find where in the frame it runs and do our swap at that same point.

## F11 swap at the game's swap point: WORKS (2026-12-11, `cardtimes-20261211-110822-exp-coopswap3.log`)

- **First try (`coopswap2`):** F11 was queued but never ran. The swap step `0x1421d0450` is task `0x45192525`, registered in `0x1421c7200`. It has a run condition, `0x1421d0460`, which is true only while `[0x14a94b7a8] != 0` and `[ctx+0x10] != 0`, so the step runs only while the game has a swap request pending.
- **Fix:** hook the condition's getter call at `0x21d046e`. When F11 is queued and `[ctx+0x10] == 0`, write the sentinel `0xffffffff` there. At the swap point (`0x21d0454`, before `0x1459aca70`), take the sentinel back out and call `0x14284a940(ctx, target, 0, 1, 1)` (flags `0x6`, copied from the normal swap), then `0x14284ab90(ctx, 1)`.
- **Result:** 8+ F11 swaps back and forth. Each returned `ok=true` with `LOCAL_PLAYER` switched. The user confirmed it in-game. No crash.
- **Peds this run:** A `0x2626886c0` (handle `0x460001`) and B `0x2626897c0` (handle `0x460012`). The handle of the second protagonist differs from earlier runs (`0x460010`).
- **Still to check:** whether camera, HUD and audio all followed. The user reported "it worked"; ask for details when doing the next step.

## Stable protagonist id (2026-12-11, from the model-info dumps of 3 runs)

- These model-info fields take the same two values in every run (as `u32`): `+0x110` = `0x257e5bac` / `0x2fe5af54`. That value repeats at `+0x114`, `+0x118` and `+0x1fc`, which suggests a model name hash. `+0x10c` = `0xcca11517` / `0x36b9c7ed` pairs with it. Many more fields are stable too (bounds floats at `+0x20..0x4c`, etc.).
- **Confirmed in-game** (`cardtimes-20261211-112659-exp-coopid.log`; the user loaded as Jason): **Jason = `0x257e5bac`/`0xcca11517`**, **Lucia = `0x2fe5af54`/`0x36b9c7ed`**.
- **Ped array:** peds are `0x100` bytes apart, indexed by `handle & 0xffff` (handles `0x460000/01/10/12` map to `…885c0/886c0/895c0/897c0`). F11 searches this array for the other protagonist. **Works:** with no normal swap first, Lucia was found after 17 slots and 3 F11 swaps switched, no crash.

## Next (after the working swap)

1. Stable Lucia/Jason id, so F11 needs no normal swap first and pad 2 always maps to the same character.
2. Pad-2 control: drive the inactive protagonist from the second pad (AI tasks or input per ped).
3. Per-frame alternation toward split-screen (cost per swap; camera `+0x178` path `0x140be6310`).
4. **Streaming around both players.** The user saw this in-game: when the protagonists were far apart, an F11 swap showed low-res world and character plus a short hitch, so the game streams only around the current player/camera. Co-op needs both areas loaded at once. Find the streaming focus (the position the streamer reads) and add a second one, then watch memory/VRAM.
5. User setting: **vertical vs horizontal split-screen** (requested 2026-12-11), as an env/config option on the compositor.

## Split-screen groundwork (2026-12-11)

- **VODKA present path:** `HostGpu::present` (`crates/larp-gpu/src/host.rs`, ~line 13894) copies the title's scene texture into the swap-chain back buffer (`CopyResource`, ~line 14050), then blends the title's other planes over it. The HUD/UI arrives as a separate plane. Frame generation (`dlssfg::present`) takes a different route and has to be off while splitting.
- **Compositor idea:** keep one window-sized texture. Each presented frame, copy the **middle half** of the scene into one half of it (alternating), then copy that texture to the back buffer. Cropping keeps the aspect ratio correct (it just narrows the FOV), and the crop axis is the user's vertical/horizontal setting.
- **`0x140be6310` is not the camera:** it computes a target position (vehicle offset from `+0x928`, `+0x178` target ped, else `LOCAL_PLAYER`). Its only caller is `0x140be5bc0`. It's a weak camera lead.
- **First feasibility probe:** swap the player every frame with the working swap (the camera already follows a swap) and alternate the halves in the compositor. That measures the swap cost per frame and shows whether the camera cuts cleanly, before any deeper camera RE.

## Earlier next-steps (static phase)

1. Runtime check: hook `0x1456fad00` and log every call (ped pointer, model, caller) while switching between Jason and Lucia in-game. That confirms it's the switch path.
2. Disassemble `0x14104bc70` and `0x1456faca0` to see what else changes alongside the pointer (player info, control, camera, audio listener).
3. Identify the object behind `0x140be6310`/`0x140be5bc0`, and whether writing `+0x178` re-targets the gameplay camera.
4. Test experiment: call the setter with Jason's ped from the F10 menu, once rather than every frame, and observe.

## Not done yet

- Nothing is verified at runtime. The function roles above are inferred from disassembly only.
- No in-game test has been run.
