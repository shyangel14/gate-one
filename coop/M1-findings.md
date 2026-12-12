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

## Split probe run (2026-12-11, `cardtimes-20261211-114153-exp-split.log`): crashed after ~2 s of F12

- **Swap cost is low:** `avg_us=926`, `max_us=1564` per change-player-ped. 14 swaps landed in the first second (`queued=15 busy=14`), i.e. one every second frame, because a queued swap waits a frame for the gate.
- **Crash:** `int3` (0x80000003) at RVA `0x3c40897`. That is the "pool empty" trap in pool allocator `0x143c40820` (free-list head `0x1FFFE`). The pool global is `0x1492d7ae0`, made in `0x145ba8f70` with 0x40-byte entries and a size from config key `0xD9AC79A4`. Its only allocator is `0x1409765d0` (reached through a vtable), which looks like a streaming/asset request per entity. So each full swap starts a request whose slot is freed later, and ~25 swaps in about 2 s ran the pool dry.
- The game's crash log (`AppData\Roaming\app.skuza.vodka\data\7952987A\temp\*.crash.log`) only lists the named pools (PED 208/600 etc.). This pool isn't among them.
- **Conclusion:** a full player swap every frame does far more than move the camera (state transfer plus streaming requests), so it can't drive the split. Next: find the gameplay camera and point it at the other protagonist directly.
- The game *tried* to upload a crash dump (~70 MB). VODKA's network layer (`larp-hle/src/modules/net.rs`) refuses every non-loopback WinHTTP/Winsock connection and DNS lookup. That covers both the exe and `libhttpclient.gdk.dll` (bound through VODKA). So the uploads almost certainly never left the PC. To see the refusal: `LARP_LOG=larp_hle::modules::net=debug,info`.

## Camera RE (2026-12-11)

- **Debug strings are encrypted** in retail: "Camera Position" etc. from the crash log aren't in the exe as plain text.
- **What VODKA already knows:**
  - gameplay director global `0x099f_ece8`, read through getter `0x145073c10` (547 calling functions)
  - cinematic directors `0x098c_1470/78`, dominant `0x098c_14e8`
  - camera selector `0x1408317a0` on the camera thread (first-person hook, `apps/larp/src/hooks.rs`), view-state accessor `0x145073c20` (+0x98 mode)
  - `look_pull` `0x140e4e3d0` → `camOrbitAimRigNode` / `camFirstPersonOrFreeCam`
  - per-frame viewport records `0xA94_BBB0` (0x730 each, camera matrix at +0xC0), used by frame generation
- **Static intersection** of director-getter callers with `LOCAL_PLAYER` readers: 12 functions (`0x2009110 0x28e0440 0x2bfae80 0x2de5b40 0x2de5fd0 0x440fa50 0x4e8de60 0x5c04870 0x98af30 0xb0ecd0 0xb89030 0xfad70`), not yet examined.
- **F9 probe** (`coop.rs` `find_player_in_camera`): logs every offset in the director (0x2000 bytes), and one pointer deeper (0x800 bytes), that holds the player's ped pointer or handle. Press it before and after a swap; offsets that follow the player are the camera's follow target.
- **F9 result** (`Gate-One\profiles\cardtimes-20261211-120942-exp-camfind.log`, 3 presses: Jason, Lucia, Jason; director `0x12efcb360` the whole run). The same offsets followed the player every time:
  - `dir+0x300`, `dir+0x928`: the director's follow fields (ped pointer).
  - `dir+0x230`: the **active camera object**, one per character (`0x2673bc380` Jason, `0x2673c3300` Lucia, Jason's again on press 3). In it, `+0x258` and `+0x320` hold the ped and `+0x360` the handle: the camera's attach/follow target.
  - `dir+0x350 -> +0x5c8`, `dir+0x358 -> +0x548`: objects inside the director itself (`dir+0x360`, `dir+0x3e0`) that also hold the ped.
- **Next experiment (F12 held, `retarget_tick`):** write the other protagonist into `dir+0x300/0x928` every frame, without swapping the player. It logs whether the writes survive (`kept`/`reverted`) and whether the director switches its camera (`dir+0x230`) to that character's. The original values are restored on release. Shift+F12 is still the per-frame swap probe.
- **F12 result** (`cardtimes-20261211-121630-exp-camfollow.log`): `kept=0`, `reverted` every frame. The game rewrites `dir+0x300/0x928` from the player every frame. But the writes aren't ignored: `dir+0x230` **flips between camera objects** while F12 is held. The director sees the follow target change and builds a fresh camera (default orientation: the reset the user saw), then re-reads the player. The new camera's `+0x258/+0x320` still hold the player.
- **Static search for the writer failed:**
  - `xref --field-writes` (new mode) found 7 functions storing both `+0x300` and `+0x928`. The likely ones are constructors (`0x1cdcb90` puts a vtable at `+0x300`).
  - no tracked-assign (`0x145302dc0`) call targets `+0x300/+0x928`.
  - 85 functions do a 64-bit register store to `+0x300`, but none of them reads `LOCAL_PLAYER` or uses the director getter. So the director gets its ped through a call.
- **Next: hardware write-watchpoints.** F9 now also sets Dr0 = `dir+0x300` and Dr1 = `dir+0x230` on every thread for 2 s. A VEH records each writing instruction (RIP after the write) into a fixed table, then logs `coop camera: written … writer=title+…`.
- **Watchpoint runs:**
  - `camwatch`: `threads=0`. The thread contexts weren't 16-byte aligned, so `GetThreadContext` failed. Fixed with an aligned wrapper; per-step counts and errors are now logged.
  - `camwatch2`: armed on all 181 threads, no errors, but `writers=0` in every 2 s window, including 9 s after a swap. **The director writes `+0x300/+0x230` only when its target changes, not every frame.** In the F12 run, our own writes set off the fix-up.
- **Probe key:** F9 is VODKA's perf overlay and the user has no Scroll Lock, so the probe is **Shift+F11**. It now arms a 4 s watch **and** queues a swap in the same press, to catch the writes the swap causes.
- **camwatch3: found the writer.**
  - `dir+0x300` is written at `title+0x4fdb212` (`mov [rsi],r9`) inside `0x144fdb1c0`.
  - That function is a generic tracked-pointer setter `set(slot=rcx, ptr=rdx)`, with 274 call sites. It returns at once if `[rcx+8] == rdx`, so the director calls it every frame and it only writes on a change.
  - `dir+0x230` (camera) is cleared at `title+0x51f261c`, then the new camera is set at `title+0x546b6d2`.
- **Next experiment (F12):** hook the setter's entry. When `rcx == dir+0x2f8` and `rdx` is the player, F12 swaps `rdx` for the other protagonist, so the game itself writes the field. The log shows setter calls, substitutions, and the caller's RVA.
- **camfollow2: `setter_calls=0` while F12 was held.** The director's slot is only set on a change.
  - The per-frame camera step `0x14073c730` calls:
    1. `0x14073ca00`. It computes the **camera focus ped**: the player from `0x1402ec830()`, or the override `[0x148012960]` if that's non-zero, plus two more overrides. It stores the result through the same setter into the global slot **`0x149a631d0`** (ped at `+8`).
    2. `0x14073cbd0(dir+0x2f0)`. If `[dir+0x300] != [0x149a631d8]`, it calls the reset `0x1456d4480` (the camera rebuild) and the setter for `dir+0x2f8`. This was the only caller logged: `0x73cc62`.
  - **Next experiment:** the F12 hook now also substitutes on the focus slot `0x149a631d0`. If raw override writes are needed later, `[0x148012960]` is the game's own focus override.
- **camfollow3: the camera follows the other protagonist.** Holding F12 keeps it there (`kept=146/147`; the one revert is the first frame). Letting go returns it to the player.
  - Each protagonist has a **persistent camera object**: Lucia `…bc380`, Jason `…c3300`. The director switches between them rather than rebuilding them.
  - `setter_calls` is about one per frame on the focus slot (caller `0x73c748`).
- **Next experiment:** Shift+F12 (replacing the per-frame swap probe) toggles **alternation**. The focus slot gets the other protagonist on every other focus update, to test whether a per-frame camera switch is stable and cheap. Things to watch: orientation resets, flicker rate, perf, crashes.
- **camalt result:** stable for 13.2 s (401 focus updates, 200 substituted, no crash). The image strobes between the two characters and **controls stay on the player** (Lucia).
  - Presented fps fell from 60 to ~31 while it ran. The game itself ticks ~30/s (401 updates / 13.2 s), so frame generation was probably dropping the frames as camera cuts. Under split, FG is off, so **each half gets ~15 fps**. This is the main cost of alternate-frame.
  - Toggling off reset the orientation (the director's reset `0x1456d4480` on the change). We don't yet know whether each view keeps its orientation during alternation.
- **Next:** the same toggle with `LARP_SPLIT`, to check whether the present parity lines up with the focus parity (one character per half).
- **Split aspect:**
  - The runs so far render at **3840x2160**: the launcher resolution is `default`. The split cuts the middle half of *that* frame (1920x2160 per half) and the display then scales the 16:9 result onto the user's 3440x1440 monitor.
  - For halves of the real ultrawide (1720x1440 each), add `LARP_RESOLUTION=3440x1440` to `-Set`. VODKA's native Hor+ ultrawide mode (`apps/larp/src/ultrawide.rs`) then makes the scene 3440x1440. `-Set` is applied after the launcher config (`run-cardtimes.ps1:63` vs `:49`). No split code change is needed.
- **camsplit result: split + alternation works.**
  - One half shows Jason and the other Lucia, stable for 126 s (4153 focus updates). Controls stay on Lucia.
  - Minor pixel flicker, most likely temporal AA/upscaler history mixing the two views. Each view needs its own history later.
  - **Problem: the camera orientation resets every frame.** Mouse look barely moves and snaps back to centre, because the director clears and rebuilds its camera on every focus change (`dir+0x230` cleared at `0x51f261c`, set at `0x546b6d2`). The "persistent" camera addresses are just pool slots being reused.
  - The reset `0x1456d4480(dir+0x2f0)` is called before the follow setter. It looks up something from the *old* ped (`[ped+0x9c]`) and sets `[dir+0x308]=0xff`. It's a state cleanup, not the orientation itself.
- **Next: angle probe (Shift+F11; the watch+swap probe is retired).** It snapshots the director (0x2000) and the active camera (0x1000), then logs every float that changed 2 s later. Done standing still while turning with the mouse, this finds the heading/pitch fields. Plan: save each character's angles before a rebuild and write them into the new camera.
- **camangles result: the look angles are in the director**, at `dir+0xa20` (heading, radians, wraps at ±π) and `dir+0xa24` (pitch).
  - Probe 1 (right, up): heading 3.099 → -2.500 (+0.68 across the wrap), pitch -0.288 → -0.312.
  - Probe 2 (left, down): heading 2.020 → 0.934, pitch -0.167 → -0.028.
  - The camera object's matrix (`cam+0x20..0x5c`, copied at `+0xd0`, and at `dir+0x20`/`+0x180`) is derived from these. `cam+0x2d8` mirrors the pitch.
- **Next experiment: angle carry-over.** At the director-slot setter call (before its follow changes), save `[dir+0xa20]` (8 bytes) for the old ped, and write the new ped's saved pair, using a 2-slot table keyed by ped. This runs on every follow change (alternation, F12, F11). If the rebuild overwrites `+0xa20` after this point, the write must move later (around the camera writer `0x546b6d2`).
- **camcarry result:**
  - The 3440x1440 split looks right: the canvas is 3440x1440, so each half is 1720x1440.
  - The carry-over ran (110 saves, 109 restores), but the view still snaps back to centre. **Something writes the angles after the restore.**
- **Next:** Shift+F11 *while alternating* arms the watchpoints on `dir+0xa20` and `dir+0x230` for 4 s. Our own restore shows up as "outside the title"; the title writer that comes after it is the target.
- **camwatch4 result:**
  - The title writes `dir+0xa20` about 29 times a second (each focus change), all inside **`0x1420b8440(dir)`**. It does `mov qword [rcx+0xa20],0`, then computes the heading (`atan2` of the target's forward, via `[dir+0x910]`->vtbl+0x30, or the ped at `[dir+0x928]`) and the pitch, and stores `+0xa20`/`+0xa24`. That is "put the camera behind the new target".
  - The angle carry-over at the director-slot setter ran *before* this, so it was always overwritten. That run also logged `angle_restores=0`.
  - `dir+0x230` writers were confirmed again (`0x51f261c` clears, `0x546b6d2` sets).
- **Next experiment:**
  - Each ped's angles are saved at the focus-slot hook (the start of each camera step, before any change, keyed by `[dir+0x300]`).
  - An entry hook plus `after_stub` on `0x20b8440` writes the new target's saved angles (target `[dir+0x928]`) **after** the reset returns.
- **camkeep result:**
  - The hook ran (`angle_restores` 2403 in 42 s), but the **camera still doesn't turn**. The mouse still nudges both views, which snap back.
  - Restoring `dir+0xa20` after the reset is not enough. During alternation the only title writer of `+0xa20` is the reset (camwatch4), so mouse look never reaches it there.
- **Next:** Shift+F11 in **normal** play (not alternating) watches `dir+0xa20` and the camera's `+0x2d8` (its mirror of the angles). The goal is to find where mouse look is applied and how it reaches the director.
- **camwatch5 result (normal play):**
  - `0x20b8440` writes `dir+0xa20` about 29 times a second **in normal play too**. So `+0xa20/+0xa24` is an *output*, derived every frame from the camera's forward vector via `[dir+0x910]`->vtbl+0x30. It is not the look state.
  - `cam+0x2d8` is written by `0xed58c2`, a generic quaternion helper, so it's derived as well.
  - Our after-reset restore had been writing junk (`0x80000000`) into `+0xa20` every frame. It now runs only while alternating.
- **The real look state:** VODKA `vehicle.rs` `camFollowAutoCenter` (`Update` = `0x140b69900`, called at `0x1407c5ee1`): `ac+0xd8`/`ac+0xe0` point at the follow camera's current heading and pitch floats.
- **Next probe:**
  - An entry hook on `0xb69900` records `ac`, `[ac+0xd8]` and `[ac+0xe0]`. It's an entry hook because VODKA already redirects the call site.
  - Shift+F11 logs where those floats live (relative to the active camera, `ac` or the director), their values, and the call count.
  - The goal is to save and restore *those* per character.
- **camlook result: the look state is `camera+0x2ed8` (heading, absolute radians) and `camera+0x2edc` (pitch).** The auto-center component is at `camera+0x2c50`.
  - In normal play the heading wrapped through ±π and the pitch went from -1.09 to 1.34.
  - During alternation the pitch was exactly 0 at every probe: each activation resets it.
  - The per-protagonist camera objects really do persist (Lucia `…bc380`, Jason `…c3300`).
- **Next experiment:** in the auto-center `Update` entry hook, when the active `ac` changes:
  1. save the outgoing camera's heading/pitch (from its own object, as left after its last frame);
  2. write the incoming camera's saved pair before its `Update` runs.
  This runs on every camera change (alternation, F12, F11). Counters `look_saves`/`look_restores` are logged when alternation turns off.
- **camlook2 result:**
  - The look save/restore runs on every switch (`look_restores` 3301 of 3303 changes).
  - **Turning F12 / alternation off now keeps the angle.**
  - During per-frame alternation the camera still won't turn (it nudges both halves). Each activation probably does more than reset the angles: a blend or transition from the previous camera, or input gating on the first frame.
  - Driving the game's director every frame is fighting a system built for occasional switches.
- **Alternative proposed (2026-12-11):** a puppet render camera.
  - The director always follows the player (no switching, no rebuilds).
  - On odd frames, our own orbit camera around the other protagonist (our heading/pitch/distance; pad 2 later) replaces the render view at the point the renderer takes its camera matrix (viewport records at `0xA94_BBB0`, matrix at +0xC0; or the camera-frame copy at the selector hook `0x1408317a0`).
- **Pixel flicker in split (analysis, 2026-12-11):**
  - The title's temporal upscaler is a FidelityFX context that VODKA replaces with **DLSS** (`larp_gpu::dlss`: preset K, render 1728x720 → 3440x1440, `auto_exposure=true`). Its history buffer holds the *other* view every other frame.
  - The title's motion vectors are computed against the previous frame's camera, which is also the other view.
  - Other temporal effects inside the title (denoisers, SSR/AO accumulation) mix the views too. They're secondary.
  - Fix plan:
    1. In `dlss.rs`, while `LARP_SPLIT` is set, keep **two DLSS features**, one per view, chosen by frame parity. A per-frame `reset` is a comparison mode.
    2. With the puppet camera, also give the title each view's own *previous* camera, so its motion vectors are right.
- **Per-view DLSS, built 2026-12-11:**
  - `dlss.rs` `Context` gained a `split_feature` slot. While `LARP_SPLIT` is set, the SR path uses `split_feature` on even dispatches and `feature` on odd ones. The history-continuity check (`needs_reset_every`) steps by 2.
  - `LARP_SPLIT_DLSS=views` (the default under split), `reset` (one feature, history dropped every dispatch) or `shared` (the old behaviour) are selected in `split.rs` `dlss_views()`.
  - RR (ray reconstruction) is untouched; the user's runs have it off.
  - The dispatch parity is independent of the present parity, so a skipped dispatch swaps which feature gets which view until the next one is skipped.
  - Don't run rustfmt over `dlss.rs`: the file is wider than `rustfmt.toml` and gets fully reformatted. Edits were redone by hand on the committed file.
- **dlssviews result:** both features were made (`DLSS: feature made` twice, `views=Separate`). The user saw "a little better". What's left is most likely the motion vectors (each measured against the other view's camera) and the title's own temporal effects. Both point to the puppet camera next.
- **Puppet camera RE, step 1 (user chose this, 2026-12-11):**
  - The render camera comes from the **viewport records** (`0xA94_BBB0`, 0x730 bytes each, camera rows at +0xC0, perspective at +0x6D0, indices at `0xA21_0D10/14`; VODKA `larp-game` hooks.rs `Viewports`). They have hundreds of readers, so the place to override is their source.
  - The director's output frame is `dir+0x20` (rows right, up, back, position at `+0x50`), copied at `+0x180`.
  - `0x73c730` (called from `0x73c4e0`) only chooses the target (focus, then the follow check). The frame is computed elsewhere.
  - Probe: Shift+F11 in normal play logs the director's position next to both records in use, and watches `dir+0x50`/`dir+0x1b0` for 4 s to find the frame writer.
- **campuppet1 result:**
  - The director's frame is written once a frame by **`0x1453af8b0(dst=rcx, src=rdx)`**, a generic copy-and-orthonormalise of a 4x4 frame (16-byte aligned) with many callers. It writes both `dir+0x20` and `dir+0x180` (caller not yet named).
  - Positions: the director (0.11, 16.05, 66.26) vs the viewport record (-5311.9, 3536.2, 66.25). The director's frame is in a **local space**, offset in x/y from the render records' world space, while z matches. So the puppet camera must be built in the director's space.
- **Puppet step 1 (built):**
  - An entry hook on `0x53af8b0` (prologue `48 83 ec 78 c5 78 29 64 24 60`) is filtered to `rcx == dir+0x20/0x180`. When **Ctrl+F12** is on, every other frame `rdx` points at our 16-byte-aligned copy of the source with position z + 4 m.
  - The toggle log shows frames and replacements.
- **puppet1 result (Ctrl+F12, +4 m on odd frames):**
  - **The override works.** `frames=730 replaced=730` (dir+0x20 and +0x180 on every odd frame), and the user had full mouse control on Lucia's half.
  - Artefacts:
    - Lucia's half shows heavy blur, like flying fast. Likely the title's motion blur and motion vectors, both measured against the previous frame's (other) camera.
    - The other half looks "super zoomed in", with some objects rendering wrongly. Unknown so far: occlusion culling reprojected from the other view's depth, or `+0x180` is not a plain copy.
    - Lucia jitters while moving, and the game feels slow-motion. fps held ~30-33 (`host` lines), so it isn't a frame-rate drop.
  - All of these point to temporal and previous-frame state being shared between the views.
- **Next probe:** Shift+F11 now also dumps viewport records 0..3 (4 x 0x730 bytes) to `%TEMP%\coop-viewports-N.bin`. Taken with Ctrl+F12 on, consecutive frames differ by exactly 4 m in z, which should expose the record fields that hold the *previous* frame's camera.
- **puppet2 result (record dumps, Ctrl+F12 on, standing still):**
  - `dir+0x180` is **derived from `dir+0x20`**: raised once at 0x20 and again at 0x180, it read true + 8 (75.2) vs true 67.2. The viewport records take their camera from **`dir+0x180`** (the final frame).
  - Record layout: current camera rows at **+0xC0** (position +0xF0); **previous frame's camera at +0x1C0** (position +0x1F0); another current position at +0x408. Records 0/2 and 1/3 are identical (two in use), each holding the other's camera as "previous".
  - Fix: the puppet override is now **only on `dir+0x180`**, with parity counted there.
  - Next: Shift+F11 watches `rec0+0x1F0` and `rec1+0x1F0` to find the code that fills the previous camera, so each view can be given its own (from two frames back).
- **puppet3 result:**
  - The records' previous-camera field (`rec+0x1F0`) is written from **outside the title** (`0x7ffe9aefcd4e`/`…cd56`, a system copy routine, presumably `memcpy`), 348 times in 4 s (~87/s, several records a frame). The record is built elsewhere and bulk-copied in.
  - The watch handler now names the **title caller** of such copies (the first title-range qword in the faulting thread's top 24 stack slots; reported as `via_copy`).
- **puppet4 result (+ screenshot `coop/puppet.png`):**
  - The "zoomed, broken" half is the raised camera **inside the roof** of the covered area the user stood under: close-up wooden beams, motion-blurred. **The puppet override renders correctly.** The other half is normal but motion-blurred.
  - The record table is filled by `memcpy` from two places:
    1. `0x6544d0` copies `rsi+0x20` into several indices (5 call sites).
    2. `0xa81940` copies the record of the viewport object `[0x14a94d9f0]`; `0x144e3bfa0` = `lea rax,[rcx+0x10]`, so the record is at object+0x10. It then frame-sets `table+0x1CC0+idx*0xB0` from object+0x740.
  - After the 4 records, the table holds a side array of 0xB0-byte entries at +0x1CC0.
- **Next probe:** Shift+F11 watches the viewport object's own record: previous position `+0x10+0x1F0` and current position `+0x10+0xF0`. It finds who sets "previous = last current", so each view can be given its own previous camera at the source.
- **Later (user request):** the HUD for each half needs its own copy, scaled per half with the safe zone correct for 1720x1440.

## Earlier next-steps (static phase)

1. Runtime check: hook `0x1456fad00` and log every call (ped pointer, model, caller) while switching between Jason and Lucia in-game. That confirms it's the switch path.
2. Disassemble `0x14104bc70` and `0x1456faca0` to see what else changes alongside the pointer (player info, control, camera, audio listener).
3. Identify the object behind `0x140be6310`/`0x140be5bc0`, and whether writing `+0x178` re-targets the gameplay camera.
4. Test experiment: call the setter with Jason's ped from the F10 menu, once rather than every frame, and observe.

## Not done yet

- Nothing is verified at runtime. The function roles above are inferred from disassembly only.
- No in-game test has been run.
