# Charging Gadgets — port notes (slice 1: the charging station)

Ported from **Charging Gadgets 1.14.1** (`charginggadgets-1.14.1.jar`, SHA-1
`3208ea2ca10d786895d03c2cd3a124d14393b357`, SHA-256
`411bae6c95c1c4ab19e0431785341dabe39b6eaf5f132abd00514264243ba2ac`) for
Minecraft Java 1.21.1 / NeoForge. **MIT → licence rank 0**; local-only until
publishing is approved (ARCHITECTURE.md §8).

**Format: the flat SDK package (2026-11-18), version `0.2.0`.** The retired
`.hnmod` bundle (`0.1.0`) was migrated to the flat `.hmod` — see
[`## Migration to the SDK format`](#migration-to-the-sdk-format) for the file
map, the helper→shape table, the measured `check`/`fits` output and every trap.
`src/runtime.rs` is **byte-identical** to the pre-migration
`mixins/charginggadgets/runtime.rs` (sha256
`234fdaac9de2e55482b592f539dddf4cbb3e41fe7620e608bc1b378457ca632a`), including
the file inside the built package. The retired tree is
`ports/_shared/evidence/charginggadgets/retired-hnmod-0.1.0/`.
Pins: nightly **`0b14f8acfd97fa2c750e42795249dcc981178ca4`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, launcher 0.2.78.

Status: **ported-partial** — slice 1 (the fuelled FE buffer, the charge slot,
the two-slot menu and its readout, the block item's charge and the content
carry) is implemented; its behaviour was verified in game at `0.1.0`, and the
migration keeps the rules byte-identical (see the gaps for the one run this
migration could not repeat). The gap list below is the rest of the mod.

**Why this mod now:** it is the rank-0 `content`/`machines` core mod
`python3 ports/tools/precheck-mod.py charginggadgets` ranks first (jar licence
MIT, rank 0, no unported dependency, no worldgen). It exited **3** at this
touch for the one reason that is correct here — *already ported-partial — not a
new dispatch* — and the job is its migration, briefed by
`ports/_shared/queue/brief-charginggadgets-sdk.md`.

## Class + tier and the approach

- **Class:** `content`; **tier:** `machines` (`ports/ledger.csv`,
  `ports/_shared/source-map/atm10-sources.csv`).
- **Approach** (`horizon/docs/modpacks.md`, "What packs need and what runs
  today"): a **machines** shape — a block entity with a server tick, a declared
  energy capability, a container and a menu/screen — plus the carried block
  assets/lang/recipe/loot. Not a data-only block, and nothing here is `deep`.
- **Carry-over vs agent port:** the blockstate, both models, six textures, the
  lang file, the recipe, the loot table, the advancement and the pickaxe tag are
  carried from the jar (`tools/assemble_content.py`, decisions in
  [`CONTENT.md`](CONTENT.md)); the behaviour, the block entity, the container,
  the menu, the screen and the commands are the agent port.

## What the slice does

- **The block.** `charginggadgets:charging_station`, a 176 x 166-panel machine on
  the **`minecraft:stonecutter`** template (vanilla's only 4-value-`facing`
  template whose class opens a menu on use), hardness 2.0 / blast resistance 2.0
  / stone sounds, a full cube. Placed with `facing` opposite the player, as
  upstream's `getStateForPlacement`. The carried model is
  `block/orientable_with_bottom` with the jar's five textures.
- **The buffer.** 1,000,000 FE (`Config.GENERAL.chargerMaxPower`), declared
  through `block_entity_energy` (API 142, `Capabilities.Energy.BLOCK`): any side
  may fill it up to 1,000,000 a call, **nothing** may drain it — upstream's
  `extractEnergy` returns 0. The amount is the int `energy` in the block
  entity's compound, as upstream saves it.
- **The burn.** One step a server tick while the buffer has room for a whole
  step, 625 FE a step; `counter = floor(burnTime / 50)`, so **one coal = 32
  steps = 20,000 FE**. The burn time is the engine's own `minecraft:cooking_fuel`
  value (`Providers::burn_time`), so modded fuels work; the crafting remainder
  is honoured (a lava bucket leaves a bucket). The next fuel loads in the tick
  the counter reaches zero, as upstream's `burn()` calls `initBurn()`.
- **The charge.** Each tick after the burn, `min(stored, 2500)` FE goes into the
  item in slot 1 through `Capabilities.Energy.ITEM` (API 307:
  `native_item_energy` / `native_item_energy_insert`), and only what the item
  accepted is debited. A non-chargeable item, a full item and an empty buffer
  take nothing.
- **The item's own charge.** The block item declares the same buffer
  (`item_energy_buffer`, API 307), which is the pin's form of upstream's
  `charginggadgets:energy` component: the tooltip shows
  `screen.charginggadgets.energy` when charged, and `place_block` (API 14) fills
  the block the item becomes (upstream's `updateCustomBlockEntityTag`).
- **The menu.** `charginggadgets:charging_station_menu` (2 slots, 4 data slots:
  `energy/32`, `capacity/32`, `counter`, `maxburn`, upstream's own
  `ContainerData`), slots at upstream's (65, 43) and (119, 43) pixels in the
  176 x 166 panel; the screen draws the FE and the burn steps as numeric
  readouts.
- **Harness controls.** `/charginggadgets info <pos>`, `/charginggadgets energy
  <pos> <amount>`, `/charginggadgets item <pos> <amount>`, `/charginggadgets
  held <amount>` — the first three read/set a station, the last charges the held
  item. Upstream has no commands of its own (its config/GUI are the only
  controls); precedent `/powah info|set`, `/mininggadgets energy`.

## Hooks (0.1.0, kept as history)

*The 0.1.0 wiring. The 0.2.0 mapping is the helper→shape table in
[`## Migration to the SDK format`](#migration-to-the-sdk-format); these
injections and helpers no longer exist.*

| Hook (API) | Helper | What it does |
|---|---|---|
| `block_entity` (15) | `block_entity.rs` | the station's block entity |
| `block_entity_ticks` (15) | `block_entity_ticks.rs` | ticks on the server |
| `block_entity_container` (16/17) | `block_entity_container.rs` | two slots, every face in and out, the menu type |
| `block_entity_energy` (142) | `block_entity_energy.rs` | the 1,000,000 FE insert-only buffer |
| `block_entity_tick` (17) | `block_entity_tick.rs` | burn, then charge, then the data slots |
| `screen` (19) | `screen.rs` | the menu's two slots and the panel size |
| `screen_draw` (19) | `screen_draw.rs` | the FE and burn readouts |
| `item_energy_buffer` (307) | `item_energy_buffer.rs` | the block item's FE buffer |
| `place_block` (14) | `place_block.rs` | a charged item fills the block it becomes |
| `tooltip` (12) | `tooltip.rs` | the item's charge line |
| `register_commands` (8) | `register_commands.rs` | the four harness commands |
| `perform_command` (8) | `perform_command.rs` | their bodies |
| `content_root` (raw target) | `embedded_content.rs` | writes the bundle's own content out and loads it |

13 injections (12 named hook points + one raw `content_root` target), 2 modules,
**0 unstamped**.

## Pin facts that shaped this slice

1. **Item-level FE is real at this pin.** `item_energy_buffer` (API 307) is
   stamped and the engine keeps the amount in the stack's `custom_data`
   (`game/native_item_energy.rs`), so the station charges a genuine
   `Capabilities.Energy.ITEM` buffer — not a durability stand-in. ARCHITECTURE
   §3's remaining energy gap is specifically *block-to-block* transfer, which
   this slice does not need.
2. **A block's own tick cannot read a neighbour's buffer** (`native_energy_at`
   refuses the ticking entity), but the station only reads *its own* compound and
   the *item* it holds, both of which are in hand inside the tick.
3. **A fuel item is consumed when the counter loads, not while it burns**, so an
   empty fuel slot after `ctl container` means the coal is already burning —
   which is why the e2e keeps a fuel stack in the slot while it inserts the
   charge item.
4. **No capability-aware slot rule**: `menu_slot_rules` (API 130) is a free
   function in the library crate and cannot name the gameplay-side bundle, so
   the tick refuses what it cannot burn or charge instead of the slot refusing
   the insert (gap 4 below).

## Content (`assets/` + `data/` in the package)

The carried trees moved up from the retired `content/` unchanged: `assets/` and
`data/` are the package root's, beside `src/`. They were assembled from the jar
by `tools/assemble_content.py` (now retired into
`ports/_shared/evidence/charginggadgets/retired-hnmod-0.1.0/tools/`);
[`CONTENT.md`](CONTENT.md) lists every carried and every written file and why.
24 entries: the blockstate (4 facings), the block and item models, 26.3's item
definition, six textures (five block + the unused GUI background), `en_us.json`,
the loot table and recipe (upgraded to 26.3), the advancement, the pickaxe tag,
the block/menu/creative-tab declarations and five `c:` item tags.

## Embedded content (AE2 pattern) — historical, removed by the SDK format

*The `.hnmod` container is retired (2026-11-18): one flat `.hmod` carries the
content and the code, so this whole workaround is gone — there is no
`content_root` injection, no cache file and no `EMBEDDED`/`CONTROL` leg. What
follows is what 0.1.0 did and the in-game evidence it left; the control leg in
the new `tools/e2e.sh` is an unmodified game (`PLAIN_GAME`).*
The registry stores **one file per project** (playbook §1.0), so a port with both
halves could not be listed faithfully: an `.hnmod` is code-only and an `.hmod`
is content. This bundle now carries its content, exactly as the merged AE2 entry
does:

- **`mixins/charginggadgets/data/charginggadgets-content.hmod`** is the built
  `content/charginggadgets.hmod`, byte for byte (20,248 B,
  `f926468a…6117`). `tools/package.py` packs `data/**` as
  `mixins/<id>/data/…` (top-level `.rs`/`.toml` plus everything under
  `data/`), with the same fixed zip timestamps, so a rebuild reproduces the
  SHA-256 (two consecutive runs: identical). It refuses a
  `data/<id>-content.hmod` that is not byte-identical to `content/<id>.hmod`,
  so a rebuilt content mod can never ship stale inside the bundle.
- **`mixins/charginggadgets/embedded_content.rs`** with the `embedded-content`
  `[[injection]]` (`target = "horizon_client::game::mods::content_root"`,
  `kind = "HEAD"`, `cancellable = true`, bindings `root`/`enabled`/`dev`)
  compiles the file in with `native_data!` (API 41), writes it to
  `.horizon-cache/charginggadgets-embedded-content.hmod` when the copy on disk
  differs, appends it to the dev-mod list and returns its `content_root`. The
  helper calls `content_root` once more and stops at its own
  `dev.contains(&file)` guard, so the second call runs the vanilla body — the
  same one-level recursion AE2 uses. An unwritable cache logs a warning and
  `Continue`s (no content) instead of failing the game.

Verified in game with **only the bundle** (`EMBEDDED=1`, no `--dev-mod`): the
whole scenario A–H passes, and the file the helper wrote is byte-identical to
`content/charginggadgets.hmod`. The control (`CONTROL=1`) launches the same
binary with `.horizon-cache` replaced by a plain file, so the helper refuses its
content: the station item never arrives and
`setblock … charginggadgets:charging_station` leaves `minecraft:air` — the ids
are unknown without the embedded file, so the PASS is not vacuous.

This makes the `.hnmod` the single listable artifact of this port; it does not
by itself publish it (licence approval is still required, ARCHITECTURE.md §8).

### In-game transcript (quoted from `e2e-embedded.log`)

```
== control: the same game with no embedded content file ==
  without the embedded file: no station item, the block stayed minecraft:air
  launch: no --dev-mod; the bundle carries its own content
  embedded content: 20248 B at /tmp/opencode/charginggadgets-home.bClTko/.horizon-cache/charginggadgets-embedded-content.hmod, identical to content/charginggadgets.hmod
== E: one coal is 32 burn steps, exactly 20,000 FE ==
  one coal: 20000 FE, counter 0/0
== F: 2,500 FE a tick, and the station loses exactly what the item gains ==
  76 ticks: item 35000 -> 225000 (+190000), station 965000 -> 775000 (-190000)
PASS: … one coal is exactly 20,000 FE, … the charge slot takes exactly 2,500 FE a tick with no FE created or lost …
EXIT:0
```

The same scenario with `SELFTEST=1` ends `FAIL` + `EXIT:1`
(`e2e-embedded-selftest.log`).

## Migration to the SDK format (version 0.2.0, 2026-11-18)

Horizon's mod-API merge (#16941, launcher ≥ 0.2.70, PR #17992) retired `.hnmod`; the registry
closed every `.hnmod` submission (this port's was **#871**) with one reason. The unit is now
**one flat `.hmod`**: content, native code, or both. Pins for this migration: nightly
**`0b14f8acfd97fa2c750e42795249dcc981178ca4`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, launcher 0.2.78, SDK slice cached at
`ports/_shared/sdk/0b14f8a/`. The recipe followed is `ports/imfast/notes.md` (first migration)
with `ports/mekanismgenerators/notes.md` for the content+code and Part/declaration shapes.

### The line that makes this a migration and not a rewrite

`src/runtime.rs` is `mixins/charginggadgets/runtime.rs` **byte-identical** (SHA-256
`234fdaac9de2e55482b592f539dddf4cbb3e41fe7620e608bc1b378457ca632a`; `cmp` exit 0, and the
packaged entry is again the same bytes). Its **16 tests were green before any glue was
written** (`sdk-runtime-first.log`: `running 16 tests … 16 passed; 0 failed`, with `src/lib.rs`
holding only `pub mod runtime;`), and they still pass with the glue (24 tests). Evidence:
`ports/_shared/evidence/charginggadgets/runtime-carryover.txt`.

### File map

| 0.2.0 path | What it is |
|---|---|
| `horizon-mod.toml` | the only manifest and the only identity: `id`, `version = "0.2.0"`, `api = "0.2"`, `side`, `capabilities`, `license`/`homepage`/`issues`, `[native]` game/`horizon`/`mixins` |
| `Cargo.toml` | one crate, edition 2024; its only dependency is `horizon-mod-api` from `.horizon/sdk/` |
| `src/lib.rs` | the one `#[mod_api::horizon_mod] impl Hooks`: `register`, `register_commands`, `run_mod_command` |
| `src/runtime.rs` | the pure logic (burn, charge, menu data slots), byte-identical |
| `src/station.rs` | the glue: `StationPart` (a `BlockEntityPart`), `StationItemPart` (an `ItemPart`), `StationEnergy` (the item's `EnergyHandler`), `container()`, `battery()`, `item_buffer()`, `menu()`, `read`/`write`, `info_line`, `set_energy`/`set_item_energy`/`set_held_energy`, and the tests of the declarations |
| `assets/charginggadgets/**`, `data/**` | the carried content, moved up from the retired `content/` **unchanged** |
| `LICENSE`, `LICENSE-NOTICE.md`, `README.md` | inside the package (LICENSE-NOTICE is new; it holds the provenance the old packager injected) |
| `tools/e2e.sh`, `tools/parse_info.py` | the scenario, rewritten for a launcher-built game; the line parser unchanged |
| `CONTENT.md`, `FINDINGS.md`, `notes.md` | the record (not packed) |

Moved to `ports/_shared/evidence/charginggadgets/retired-hnmod-0.1.0/`: `mixins/`
(`horizon-mixin.toml`, `runtime.rs`, `support.rs` and the twelve helpers), the
`charginggadgets.hnmod` (35,305 B), `compatibility.json`, `rust-toolchain.toml`, the 0.1.0
`Cargo.toml`/`Cargo.lock`/`AGENTS.md`/`PLAN.md`, the built `content/charginggadgets.hmod`
(20,248 B) and `content/horizon-mod.toml`, and the nine old tools (`horizon.py`,
`package.py`, `package.sh`, `assemble_content.py`, `notice.py`, `test_stage.py`,
`test_template.py`, `hmod-load.sh`, `tools/audit/`). Nothing was deleted: the old tree is the
evidence.

### Manifest mapping

| 0.1.0 | 0.2.0 |
|---|---|
| `horizon-mixin.toml` `[mod] id = "charginggadgets"` | `id = "charginggadgets"` (also the namespace) |
| `[mod] version = "0.1.0"` | `version = "0.2.0"` — a resubmission is a **new version** |
| `[mod] priority = 100` | gone; ordering is `#[listener(priority = …)]` on a hook |
| `[compatibility] horizon_revision = "1d63e0a5…"` | `[native] horizon = "0b14f8ac…"` (40 hex, exactly) |
| mixins `5a64af93…` (bundle) | `[native] mixins = "e59da9094f0c…"` — **it moved** |
| game 26.3 (content manifest) | `[native] game = "26.3"` |
| `[[module]] runtime` + `state` | **no plan section**: `src/runtime.rs` is a module, `src/station.rs` its glue |
| 12 `[[injection]]` + 1 raw `content_root` target | one `Hooks::register` of declarations and Parts (table below) |
| `horizon-native.json`, `compatibility.json` | gone |
| `content/horizon-mod.toml` | the root manifest (same `api`/`side`/`capabilities`, plus `[native]`) |
| — | `api = "0.2"`, `side = "both"`, `capabilities = ["registries"]` (the content declares a block/item/menu), `license`, `homepage`, `issues` |

### Helper → shape table

| 0.1.0 injection (API) | 0.2.0 shape | kept / gap |
|---|---|---|
| `block_entity` (15) | `BlockEntityPart::block_entity`, on the type built by `block_entity_type("charging_station").blocks(&["charging_station"]).build()` | **kept** — returns `Some(Compound::new())` |
| `block_entity_ticks` (15) | `BlockEntityPart::block_entity_ticks` sets `event.ticks` | **kept** |
| `block_entity_container` (16/17) | `Registrar::block_container(&block, ModContainer)`, still naming the content menu `charginggadgets:charging_station_menu` | **kept** — the same two slots and face lists |
| `block_entity_energy` (142) | `Registrar::block_energy(&block, ModEnergyBuffer)` | **kept** — 1,000,000 FE, `max_insert` 1,000,000, `max_extract` 0, every face in, none out; the amount is still the int `energy` in the saved compound |
| `block_entity_tick` (17) | `BlockEntityPart::block_entity_tick` | **kept**; `mark_modified` became the `Changed`/`Unchanged` reply |
| `screen` (19) | `BlockEntityPart::screen` returns `Some(Screen)` | **kept** — 176 x 166, slots at (65, 43)/(119, 43), inventory at (8, 84) |
| `screen_draw` (19) | `BlockEntityPart::screen_draw`, drawing on the event's `DrawContext` | **kept** — the same two numeric readouts |
| `item_energy_buffer` (307) | `Registrar::item_capability(&ITEM_ENERGY, id, \|_, place\| …)` with `StationEnergy` | **kept, different mechanism**: a provider, not a declaration |
| `place_block` (14) | `ItemPart::on_block_placed_by` | **kept** — a charged item fills the block it becomes |
| `tooltip` (12) | `ItemPart::tooltip` | **kept** — `screen.charginggadgets.energy` when charged |
| `register_commands` (8) | `Hooks::register_commands`, pushing typed `Command`s (`<pos:block_pos>`, `<amount:integer>`) | **kept** |
| `perform_command` (8) | `Hooks::run_mod_command`, reading the typed `CommandInvocation` | **kept, simpler**: no word parsing, positions resolved by the dispatcher |
| `content_root` (raw target) | — | **gone by design, not a gap**: one `.hmod` carries `assets/`, `data/` and `src/`, so the helper that wrote an embedded content file out has nothing left to work around |

Host calls, 0.1.0 → 0.2.0:

| 0.1.0 (`Game`) | 0.2.0 |
|---|---|
| `game.res.providers().burn_time(items, stack, false)` | `host.item_burn_time(stack.item())` |
| `items().get(&stack.item).remainder` | `host.item_crafting_remainder(&stack)` (then `ItemStack::shrink(1)`) |
| `game.native_item_energy(stack)` / `native_item_energy_insert` | the item's `minecraft:custom_data.horizon_energy` int, read and written by `stack_charge`/`charged` in the tick and by `StationEnergy` through `ITEM_ENERGY` at a place |
| `game.native_with_mod_block_entity(pos, f)` | `host.block_entity(level, pos)` + `BlockEntityRef::{data, item_slot, merge_data}` |
| `game.world.block_entities.get(&key)` | `host.block_entity(host.level(host.dimension())?, pos)` |
| `game.world.game_time` | `LevelRef::game_time(host)` |
| `game.world.modified.insert(chunk)` | nothing: the tick reply dirties the chunk, `Changed` only when something moved |
| `game.native_text(batch, …)` | `event.draw.text(…)` |
| `game.native_feedback(Text)` | `host.commands().feedback(Text)` |
| `game.held_slot()` / `stack_in_mut` | `ItemPlace::PlayerHand { player, hand: Hand::Main }` from the command's `CommandSource::Player` |

The twelve stamped hooks and the one target injection are therefore **12 mapped, 0 recorded as
gaps**; the thirteenth (the embedded-content target) has no successor because the format
removed the reason it existed.

### Build and check (the SDK ladder, measured)

`build-slot.sh` runs the command **from the campaign root** while an SDK package has no staged
tree, so every step passes `bash -c 'cd ports/charginggadgets && …'` and the runner is used for
the slot accounting only (the task's own command shape):

```sh
cd /home/adlf/Desktop/all_the_mods_10_rust_rewrite
BUILD_LOCAL=1 ports/tools/build-slot.sh run --job sdk-cgd --port ports/charginggadgets --step test \
    -- bash -c 'cd ports/charginggadgets && CARGO_INCREMENTAL=0 cargo test'
BUILD_LOCAL=1 ports/tools/build-slot.sh run --job sdk-cgd --port ports/charginggadgets --step lint \
    -- bash -c 'cd ports/charginggadgets && cargo clippy --all-targets -- -D warnings'
BUILD_LOCAL=1 ports/tools/build-slot.sh run --job sdk-cgd --port ports/charginggadgets --step fmt \
    -- bash -c 'cd ports/charginggadgets && cargo fmt --check'
BUILD_LOCAL=1 ports/tools/build-slot.sh run --job sdk-cgd --port ports/charginggadgets --step build \
    -- bash -c 'cd ports/charginggadgets && rm -f Cargo.lock && cargo horizon-mod build'
BUILD_LOCAL=1 ports/tools/build-slot.sh run --job sdk-cgd --port ports/charginggadgets --step check \
    -- bash -c 'cd ports/charginggadgets && cargo horizon-mod check charginggadgets.hmod'
```

| Check | Result | Evidence |
|---|---|---|
| runtime carried over | `cmp` exit 0, SHA-256 `234fdaac…632a`, packaged entry identical | `runtime-carryover.txt` |
| runtime tests before glue | **16 passed**, 0 failed (`src/lib.rs` = `pub mod runtime;` only) | `sdk-runtime-first.log` |
| the glue's tests can fail | 8 new tests, every body `todo!()` → **16 passed, 8 failed**, each with `not yet implemented` | `sdk-glue-red.log` |
| all tests | **24 passed**, 0 failed | `sdk-test.log` |
| lints | `cargo clippy --all-targets -- -D warnings` exit 0, **0 warnings** | `sdk-clippy.log` |
| formatting | `cargo fmt --check` clean (no `--all`: it would walk the fetched SDK) | `sdk-fmt.log` |
| package | `cargo horizon-mod build` → `target/horizon-mod/charginggadgets.hmod` | `sdk-build.log` |
| determinism | two consecutive builds **byte-identical**, same SHA-256 | this file, §package |
| registry check | `charginggadgets 0.2.0 (native-mod, format native-1/0b14f8acfd97fa2c750e42795249dcc981178ca4/e59da9094f0c2fdda6c627fe9eff22dec6a906f0, for 26.3)`, **48,087 B**, SHA-256 `87c46de5…ea12`, unsigned, **EXIT 0** | `sdk-check.log`, `sdk-check-json.log` |
| what it uses | 369 surface entries (172 type, 86 handle, 40 method, 35 hook, 27 trait, 5 part, 2 capability, 2 macro) | `sdk-uses-summary.log`, `sdk-check-uses.log` |
| fits the pinned build | `0b14f8a made for`, **EXIT 0** | `sdk-fits.log` |
| carried content | `assets/` + `data/` are the retired `content/` trees, byte for byte | §File map |
| fresh-clone repeat | `.horizon/`, `target/` and `Cargo.lock` removed, then `cargo horizon-mod build` | SDK fetched by itself; **same size, same SHA-256** (`sdk-fresh-clone.log`) |
| package | `charginggadgets.hmod` **48,087 B**, SHA-256 `87c46de5705e5eddd399c1a8c970d863fc3f1996bacca0a1f42cb09a5610ea12`, **32 entries** (`horizon-mod.toml`, `Cargo.toml`, `LICENSE`, `LICENSE-NOTICE.md`, `README.md`, 11 asset files, 12 data files, `src/lib.rs`, `src/station.rs`, `src/runtime.rs`, `uses.json`) | `sdk-sha256.txt`, `unzip -l` |
| skills line | `python3 ports/tools/check-skills.py --notes ports/charginggadgets` | §Skills below |

### Traps this migration hit (beyond `imfast`'s and `mekanismgenerators`')

1. **The block entity is out of the world during its own tick.** The hook's own doc says the
   block entity at `pos` reads as a `Mod` with an empty id and a save leaves it out, so asking
   `ItemPlace::BlockEntity { pos, slot: 1 }` for `ITEM_ENERGY` inside the tick can answer
   nothing. The tick therefore charges the stack the event hands it — the same reason 0.1.0
   used `native_item_energy(stack)` — while `/charginggadgets item` and `info` (outside a tick)
   use the capability.
2. **Item energy is a provider, not a declaration.** There is no `Registrar::item_energy`; the
   shape is `registrar.item_capability(&ITEM_ENERGY, id, |_, place| Some(Box::new(handler)))`,
   and the handler owns the `ItemPlace` (which is `Clone` but `#[non_exhaustive]`: clone it, do
   not build a variant you have not read).
3. **The stock `ItemComponentEnergy` writes an int component, not this port's key.** It would
   have changed the item's stored shape from `minecraft:custom_data.horizon_energy` (the 0.1.0
   and API-307 shape) to a bare int under a chosen component. `StationEnergy` keeps the old key
   through `ItemComponentHandler` over `minecraft:custom_data`, so an item charged before the
   migration keeps its charge and the `info` line still reads it.
4. **`Compound::get` takes a `JavaString` the facade does not export.** `Tag::get(&str)` is the
   public reader; for a `Compound` write `data.get(&KEY.into())` (the parameter type names it),
   and insert with `KEY.into()`.
5. **`#[horizon_part] impl BlockPart for …` is required beside the `BlockEntityPart` impl**,
   even when it is empty, or the block's subscription is missing.
6. **`registrar.item_part(registrar.item_key(id), part)` is a double mutable borrow.** Bind the
   key to a local first (the compiler says *cannot borrow `*registrar` as mutable more than once*).
7. **A menu is still a content declaration.** `ModContainer.menu` names
   `data/charginggadgets/horizon/menu/charging_station_menu.json` exactly as before, and the
   slots a `screen` hides are hidden on the server too (so shift-clicks skip them).
8. **The package root is the old `content/`.** `assets/` and `data/` move up unchanged; the
   content-only `horizon-mod.toml` is replaced by the root manifest, which must gain `[native]`
   and keep `api`/`side`/`capabilities`.
9. **`cargo test` needs `.horizon/sdk/` before the first `cargo horizon-mod` command.** Copying
   the slice from another port (or one `cargo horizon-mod hooks …`) fetches it; the fresh-clone
   run at the end proves it also fetches itself.
10. **`check --json` reports `"side": null` for a native package** even with `side = "both"`;
    that is the checker's report shape (`mekanismgenerators` trap 9), not a manifest error.
11. **The control leg changed meaning.** The old `EMBEDDED=1`/`.horizon-cache` control proved
    the content came from the embedded file; the package *is* the block now, so the control is
    an unmodified game (`PLAIN_GAME`): no block id, no item, no command.
12. **An unused field is a `-D warnings` failure.** `Sight.id` stopped being read when the
    readout became upstream's `Charging Station at …` line; the struct no longer carries it.
13. **Menu data slots are 16-bit on the wire.** `energy/32` and `capacity/32` keep both in
    range (upstream's own `ContainerData` choice); do not "simplify" them to raw FE.

### Gaps after the migration

Behaviour gaps 1–10 below (deviations and gaps, slice 1) are unchanged: the slice boundary is
the same. The migration adds three record-level ones:

14. **No in-game run at 0.2.0.** `horizon-launcher` is not installed here, so a game carrying
    this package cannot be built (an SDK package is compiled **into** the client by the
    launcher; there is no staging path for it). `tools/e2e.sh` was rewritten for `GAME=`
    (launcher build with the package) and `PLAIN_GAME=` (unmodified build, the control) and was
    **not run**; it refuses to start without `GAME`, and the 0.1.0 runs below remain the
    in-game evidence for the behaviour, which the byte-identical `runtime.rs`, the same saved
    keys, the same numbers and the same command lines make the same behaviour.
    **The first thing the in-game run must confirm** is the one claim this migration cannot
    test offline: that the content block gets its block entity from the *declaration*
    (`block_entity_type("charging_station").blocks(&["charging_station"])`) — scenario A's
    `info` line answers the station only if it does — and the second is that the station's
    charge slot is filled through the item provider (`ITEM_ENERGY`), which scenario F measures
    at exactly 2,500 FE a tick with conservation.
15. **The old `content_root` control leg is gone** (traps 11): the new control is the
    unmodified game.
16. **Only this mod's item is chargeable by the tick.** The tick reads the stack's own
    `minecraft:custom_data` key, as API 307 did, instead of asking `ITEM_ENERGY` at the
    out-of-world block entity (trap 1). Upstream asked the item's capability, so another mod's
    battery would have charged there; nothing else in this game answers `ITEM_ENERGY`, so the
    observable behaviour is the same, and the capability path is used everywhere the entity *is*
    in the world (`/charginggadgets item`, and any other mod's machine reaching the item).

## Verification (the 0.1.0 ladder, kept as history)

Pin **`1d63e0a5a37a7a708eb0b32b49bf0dfeb28ed8a9`**, mixins
**`5a64af938ec86b00d53d16a408aabc0038fb3e57`** (schema 6); checkouts
`ports/_shared/pins/horizon-1d63e0a` and `.../horizon-mixins-5a64af9`. Every
build/test/e2e ran through `ports/tools/build-slot.sh` with
`CARGO_INCREMENTAL=0`; no bare cargo, no `--target-dir`. Evidence:
`ports/_shared/evidence/charginggadgets/`.

| Step | Evidence | Result |
|---|---|---|
| runtime TDD (red) | `test-red.log` | **0 passed, 16 failed** — every body `todo!()` |
| runtime TDD (red, second cycle) | `test-green.log` history | two assertions were wrong (a coal loads *and* burns in its first tick): 14 passed / 2 failed, then green |
| runtime tests (green) | `test-green.log` | **16 passed**, 0 failed |
| fmt | `fmt.log`, `fmt-helper.log` | `cargo fmt --all -- --check` and `rustfmt --check mixins/charginggadgets/embedded_content.rs` both exit 0 (empty output) |
| clippy | `clippy.log` | `--all-targets --locked --offline -- -D warnings`, exit 0, `Finished dev profile` (re-run for the embedded slice) |
| stage | `stage.log` | `stage_changed: true`, 2 modules, 13 injections |
| check | `horizon-check.log` | `cargo_exit: 0`, **0 warnings** |
| embedded test | `horizon-test.log` | `test result: ok. **16 passed**; 0 failed; 1240 filtered out` |
| fast build | `horizon-build.log` | `cargo_exit: 0`, 0 warnings |
| e2e | `e2e.log` | **PASS**, `EXIT:0` |
| fail-capability | `e2e-selftest.log` | `SELFTEST=1` → **EXIT:1** (`the station holds 20000 FE, expected 19375`) |
| e2e, one file only (`EMBEDDED=1`, no `--dev-mod`) | `e2e-embedded.log` | **PASS**, `EXIT:0`; the control leg (same binary, `.horizon-cache` unusable) shows the ids unknown |
| embed fail-capability | `e2e-embedded-selftest.log` | `SELFTEST=1 EMBEDDED=1` → **EXIT:1** |
| log checker | `check-e2e-logs.py charginggadgets --strict` | `logs=5 ok=5 missing-exit=0 bad-exit=0` |
| `.hmod` build/check | `package.log` | 20,248 B, `f926468a…6117`, 24 entries, “no code: content only” |
| `.hnmod` (content embedded) | `package.log` | 33,658 B, `b02bd130…6e58`, 18 entries incl. `mixins/charginggadgets/data/charginggadgets-content.hmod` |
| `cargo horizon-mod check --kind native-mod` | `check-native.log` | exit 0, `native-mod … for 26.3` |
| load-check | `hmod-load.log` | **PASS** with `--dev-mod <the .hmod>` on the shared unmodded game; the same ids unknown without it (`block: minecraft:air`) |

### In-game transcript (quoted from `e2e.log`)

```
== A: a station placed from its item is empty ==
  Charging Station at [202, 101, 0]: 0/1000000 FE, burning 0/0 steps, fuel empty, charge empty, t=177
  block charginggadgets:charging_station, 0/1000000 FE
== B: a non-fuel item in the fuel slot makes no FE and is kept ==
  still 0 FE after 40 ticks, fuel minecraft:dirt x1
== C: an item in the charge slot of an empty station takes nothing ==
  the empty station gave nothing: item 0 FE
== D: a full buffer fills a 999,000 FE item to its cap, debited 1,000 ==
  the item stopped at 1000000/1000000, the station at 999000 FE
== E: one coal is 32 burn steps, exactly 20,000 FE ==
  Charging Station at [202, 101, 4]: 20000/1000000 FE, burning 0/0 steps, fuel empty, charge empty, t=527
== E2: three coals beside a discharged item conserve their FE ==
  three coals: station 0 FE + item 60000 FE = 60000 FE
== F: 2,500 FE a tick, and the station loses exactly what the item gains ==
  76 ticks: item 35000 -> 225000 (+190000), station 965000 -> 775000 (-190000)
== G: a non-chargeable item in the charge slot takes nothing ==
  a stone stack took nothing: the station still holds 10000 FE
== H: a charged station item fills the block it is placed as ==
  Charging Station held item: 999000/1000000 FE.
  Charging Station at [202, 101, 12]: 999000/1000000 FE, burning 0/0 steps, fuel empty, charge empty, t=1119
PASS: … an empty station charges nothing, a non-fuel item makes no FE, one coal is exactly 20,000 FE, a full buffer fills a 999,000 FE item to its cap for exactly 1,000 FE, the charge slot takes exactly 2,500 FE a tick with no FE created or lost, a non-chargeable item and an empty buffer do nothing, and a charged item fills the block it is placed as
EXIT:0
```

The run is fail-capable four ways: `SELFTEST=1` flips E's assertion and exits 1;
B, C, G are controls that must not change a number (a non-fuel item, an empty
station, a non-chargeable item); E2 and F assert **conservation** (nothing is
created or lost); and `hmod-load.sh` shows the same ids unknown without the
package.

### Packaged artifacts

| File | Size | SHA-256 | Entries |
|---|---:|---|---:|
| `charginggadgets.hmod` (0.2.0, the delivered package) | 48,087 B | `87c46de5705e5eddd399c1a8c970d863fc3f1996bacca0a1f42cb09a5610ea12` | 32 |
| `content/charginggadgets.hmod` (0.1.0, retired) | 20,248 B | `f926468ab6c22b7b1f19e5d2688e30d4126751c3cef16b19058f5baa90f76117` | 24 |
| `charginggadgets.hnmod` (0.1.0, retired) | 33,658 B | `b02bd130df827a615d843345876ded838d63535b8d82d5af4ae1ea84f02e6e58` | 18 |

The 0.2.0 `.hmod` is the single artifact a registry entry needs at this pin: it carries
`assets/`, `data/` and the Rust, so there is no embedded copy and no second package. The two
0.1.0 files are evidence in
`../_shared/evidence/charginggadgets/retired-hnmod-0.1.0/`.

### Changelog for the resubmission (verbatim)

> Supersedes #871, closed because Horizon retired `.hnmod` (#17992). Changes: flat SDK package
> with `api = "0.2"` and `[native]` pinned to `0b14f8a`/`e59da90`; the twelve injected helpers
> become `impl mod_api::Hooks` methods and Parts (a `BlockEntityPart` for the block entity, its
> tick and its screen, an `ItemPart` for the tooltip and placement), the container, the FE
> buffer and the item's charge become declarations (`block_container`, `block_energy`,
> `item_capability`), and the `content_root` embedded-content workaround is no longer needed
> because one `.hmod` carries the content and the code. `runtime.rs` and its 16 tests are
> unchanged (byte-identical), the content is the same files moved to the package root, and the
> harness commands are the same typed commands. Version `0.1.0` → `0.2.0`.

### Port version (reviewer rule, playbook §1.7)

The registry version is the **port's** version, not the original mod's: the
manifest carried `1.14.1`, which the reviewer flagged on earlier submissions.
`1.14.1 → 0.1.0` was the first change; the SDK migration takes it to **`0.2.0`**
(a resubmission is always a new version), which is the `version` in
`horizon-mod.toml` and in `Cargo.toml`. The 0.1.0 packaging note that follows is
history.

`content/horizon-mod.toml`, `mixins/charginggadgets/horizon-mixin.toml` `[mod]`
and the version path `tools/package.sh` copies; `tools/package.sh` now also
builds the content first, syncs it into `mixins/charginggadgets/data/` and runs
`cargo horizon-mod check --kind native-mod` on the bundle (the order
`disenchanting_table/tools/package.sh` already used). Two packaging runs gave
identical bytes (`f926468a…6117` / `b02bd130…6e58`, both sizes unchanged in the
manifest's byte count since `1.14.1` and `0.1.0` are the same length), both
`cargo horizon-mod check` kinds exit 0, and the `EMBEDDED=1` leg was re-run
because it compares the written cache file with `content/charginggadgets.hmod`:
`PASS` + `EXIT:0`, cache 20,248 B identical. Evidence:
`../_shared/evidence/charginggadgets/{e2e-embedded,check-final}.log`.

### Campaign gates at this touch

- `python3 ports/tools/precheck-mod.py charginggadgets` → exit 0,
  `DISPATCHABLE`, jar licence MIT (rank 0).
- `python3 ports/tools/check-e2e-logs.py charginggadgets --strict` → 2/2.
- `python3 ports/tools/check-skills.py --notes ports/charginggadgets` → the
  `Skills:` line below.
- `tools/test_template.py` and `tools/test_stage.py` are the inherited scaffold
  fixtures. They do not apply to this bundle: `test_template.py` runs the mixin
  CLI against a workspace with no `native-hooks.json` and stops with
  `E_HOOK_CATALOG` (a named hook needs the catalog), and `test_stage.py` drives
  the old `ports/horizon` layout (`git -C ports/horizon status` → 128). Both are
  kept unmodified so the scaffold stays comparable with `ports/_template`; the
  real ladder above (`tools/horizon.py stage → check → test → build`) is the
  evidence. Logs: `test_template.log`, `test_stage.log`. The same limitation is
  recorded by `mininggadgets`, `powah` and `quarryplus`.

## Review repairs (PR #526, 2026-11-11)

Review: `ports/_shared/horizon-mods/reviews/pr-526-charginggadgets.md` (CHANGES_REQUESTED, 1 P1).

| Reviewer's item | This job |
|---|---|
| **[P1] the entry says 0.1.0 / `b02bd130…` but the linked release `charginggadgets-1.14.1` is a different build (`1878b25f…`, version 1.14.1 inside)** | **aligned on the port's version**: the artifact in this tree is 0.1.0 (`horizon-mixin.toml`, `horizon-native.json`), the registry entry now carries its digest, and the 1.14.1 release is an orphan that must not be linked — that release text is the **orchestrator's** to correct when it re-uploads `charginggadgets-0.1.0` |
| the native ZIP carries no LICENSE/notice | **fixed** by the packager |

The packager change also replaced the digest: the entry now names
`fff31eadce875532710fd803233289b908b7626f13462898e39950e24d79c545` (35,305 B), which is the
exact bytes of `charginggadgets.hnmod` in this tree.

Artifact at that time: `charginggadgets.hnmod` **35,305 B**
`fff31eadce875532710fd803233289b908b7626f13462898e39950e24d79c545`.

*Superseded by the 0.2.0 flat package ([§Migration](#migration-to-the-sdk-format-version-020-2026-11-18)):
`charginggadgets.hmod` **48,087 B**, SHA-256
`87c46de5705e5eddd399c1a8c970d863fc3f1996bacca0a1f42cb09a5610ea12`, 32 entries.*

## Skills

Skills: superpowers/using-superpowers,brainstorming,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-port

`cargo fmt`, `cargo clippy --all-targets -- -D warnings` and `cargo test` were
run before hand-back. The 0.1.0 `#[allow(private_interfaces, …)]` exception for
the injected module's own `Game`/`ModBlockEntity` parameters is gone with the
injected module: the SDK's hooks hand out borrowed views and traits, so no lint
suppression is needed anywhere in this crate.

## Deviations and gaps (slice 1)

1. **Breaking the station loses its FE — closed in the break-keeps-FE slice
   (0.2.3).** Upstream's `getDrops` puts the stored energy on the dropped item;
   the port now does the same through `Hooks::block_drops`: the first
   station-item drop carries the FE as vanilla `minecraft:block_entity_data`
   (`{id, energy}` only) plus the item's charge key, and placing the drop
   restores exactly that FE (leg I). The two slots still spill through the
   engine's container handling, and no burn counter rides the drop.
2. **The block item's charge is a capability, not a private component.** It
   declares `Capabilities.Energy.ITEM`, so a station item can be charged like a
   battery (upstream's own station refuses it). Deliberate: it is the pin's form
   of `charginggadgets:energy`, it keeps the place-to-restore behaviour, and it
   is what gives this port's game a chargeable item for the e2e.
3. **GUI background and bars — drawn procedurally since 0.2.5.** The menu now
   sets its own background and draws the panel, slot frames, bar troughs and
   FE/burn fills at upstream geometry with sampled colours (leg K screenshots);
   the carried jar GUI texture was deleted unused, so no jar-derived GUI bytes
   ship. Deviations from upstream art: solid fills instead of the textured
   atlas (and no 1px baseline line at empty), no hover tooltip over the energy
   bar, and the Inventory label sits over the energy bar's foot where the
   engine places it.
4. **Per-slot insert rules — closed for the menu path in the insert-rules
   slice (0.2.4), tick refusal retained elsewhere.** Upstream's
   `RestrictedSlot.mayPlace` and `ChargerItemHandler.insertItem` refuse a
   non-fuel item in slot 0 and a non-chargeable one in slot 1; the port's menu
   now answers the same through `MenuPart::menu_slot_rules` (fuel: burn time,
   fuel component, or bucket; charge: station item only), proven through the
   menu click path in leg J. Items inserted by automation or the container
   helper still sit inert and are refused by the tick, as before; the
   automation occupancy clause (charge slot takes nothing while occupied)
   is engine merge mechanics here, not a ported rule.
5. **Multi-item charge stacks — closed in the multi-item slice (0.2.6).** The
   charge slot now charges a counted stack as upstream does: one energy pool
   for the whole stack, moved at 2500 FE a tick with exact debit (leg L). The
   harness `/item` command still seats through the capability handler, whose
   behaviour on counted stacks is not claimed here.
6. **No config file.** `chargerMaxEnergy` is the constant 1,000,000 (upstream's
   default); `config/` is not created.
7. **No particles, sounds or `lit`-style visuals**, no comparator output, no
   `getDisplayName` title beyond the block's own name, and no redstone/hopper
   automation tests (the container faces are declared, but only `ctl container`
   drove them).
8. **Block-to-block FE transfer is not exercised**: this build has no second
   energy block, so the `Capabilities.Energy.BLOCK` insert path is declared and
   read back through `/charginggadgets energy` but no neighbour filled it. The
   pin has no block-to-block helper (ARCHITECTURE.md §3).
9. **The advancement is carried unchanged**; it is inert unless its 1.21.1
   format matches 26.3 (nothing reads it in-game here).
10. **Not carried:** the `charginggadgets:energy` component registration, the
    item group code, `pack.mcmeta`, and any JEI/Jade/recipe-viewer integration
    (upstream has none of its own).

## Provenance (upstream analysis)

Repository `https://github.com/Direwolf20-MC/ChargingGadgets`, commit
**`5f6d7b63bbc1397d9b7a528b31c431f24da4ec11`** (2024-08-10, "Update for 1.21.1",
`mod_version=1.14.1`); shallow clone deleted after the findings were written.
Files read and behaviour extracted: [`FINDINGS.md`](FINDINGS.md). The jar stays
as licence evidence in `ports/_shared/licence-cache/charginggadgets-1.14.1.jar`
(provenance: `ports/_shared/carry-work/charginggadgets/SOURCE.md`). Clean-room
rewrite: no Java was copied or translated and no jar was decompiled.

## Review fixes (2026-11-18 review, rebuilt 2026-11-19 at 0.2.1)

Skills: superpowers/using-superpowers, systematic-debugging, test-driven-development, verification-before-completion; BeautifulRust/rust-best-practices, rust-port

**Finding (`src/station.rs:213`, `src/lib.rs:60`).** `/charginggadgets info` remotely disclosed both
slot contents and the charged item's energy at player-chosen coordinates, with no proximity or
container-access check.

**Fix.** `runtime::info_permitted(permission, distance)` (operator level 2, or the console, anywhere;
everyone else within `INFO_REACH` = 6 blocks; an unreadable distance refused) is checked in the
`info` arm before the read, and a refusal prints `INFO_DENIED`.

**Test.** `runtime::tests::the_station_readout_needs_reach_or_permission` (red against an
always-allowed stub).

**Two port defects the in-game leg found (fixed here).**
- **G** — a stone stack in the charge slot silently drained the station's buffer: `charge_slot`
  charged any item, and a stone has no `ITEM_ENERGY` capability to read the FE back from, so the
  station lost 2,500 FE a tick. `charge_slot` now charges only the station item
  (`station::remember_item` records its `ItemKey` at registration; `is_station_item` checks it). G
  failed before and passes now.
- **H** — `/charginggadgets held` (a harness command) could not write the carried item: the
  capability's `exchange` through a command source's hand committed nothing. It now rewrites the
  selected inventory slot's stack directly (`set_held_energy` → `charge_stack` → `ItemStack::set` on
  `minecraft:custom_data`). H failed before and passes now.

**Ladder (0.2.1).** `cargo test` 25 passed · clippy `-D warnings` exit 0 · `fmt --check` exit 0 · two
builds byte-identical · `check` exit 0 (`charginggadgets 0.2.1 …`) · `fits --build 0b14f8a` exit 0.

**In game.** `launcher-game.sh run charginggadgets` → `PASS` + `E2E EXIT:0` (A–H); control →
`FAIL: the station item did not register` + `EXIT:1`. Evidence:
`ports/_shared/evidence/charginggadgets-e2e/`.

**Package.** `charginggadgets.hmod` **50,340 B**, sha256
`c7786f07cc38cde0c20a9bddc87a184a689d1f516ec441a588b320cf83d13b52`.

## Re-cut to 7ec3f5b (version 0.2.2, 2026-12-15)

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-review

Recut-only slice: frozen 0.2.1 at pin `0b14f8acfd97fa2c750e42795249dcc981178ca4` re-cut to campaign pin Horizon `7ec3f5b46c2cd06bff377e8080bffef3e7edff19` + mixins `e59da9094f0c2fdda6c627fe9eff22dec6a906f0` + launcher 0.2.109. No behaviour change; `src/` untouched (runtime carry-over).

### Repin audit verdicts (measured first, logged before any edit)

Evidence: `ports/_shared/evidence/charginggadgets/repin-7ec3f5b/repin-audit.log` plus the raw per-entry list `repin-audit-raw2.log`. Queue check first: local slots 5/5 running, 8 waiting, no charginggadgets orphan lease; compile steps forwarded first (Tier R).

- Section deltas, top-level surface ids: 0b14f8a to 11cd443 hooks 749 to 819, traits 215 to 231, handles 1765 to 1930, functions 63 to 68, types 1647 to 1834, behaviours 2 to 3, zero removals. 11cd443 to 7ec3f5b hooks 819 to 854, traits 231 to 244, handles 1930 to 2031, functions 68 to 70, types 1834 to 1934, zero removals. Direct 0b14f8a to 7ec3f5b also zero removals in every section.
- Frozen uses.json (379 entries: assoc 1, capability 2, handle 94, hook 35, macro 2, method 42, part 5, trait 27, type 171): **379 of 379 present at 7ec3f5b with identical hashes**, 0 missing, 0 changed. Expanded index includes nested fields, methods and variants from surface.json.
- Used traits: every trait hash identical across both jumps; 0 methods removed and 0 signatures changed in every used trait; additions only (Hooks plus 95 methods across the two jumps, DrawContext plus 14, others 0 to 4).
- Enumerated breaking subset at 7ec3f5b, touched or not: `entity_inside` not touched; `living_breathe` air and max fields not touched; `server_list_ping` address version 2 not touched; `Block.scaffolding_collision` not used directly (indirect content Block only: type Block hash and Block.new identical, compile and e2e are the proof); `Block.attachment_direction` not touched; `GeneralEntityCategory` variants not touched; `SceneBlock.light` not touched; `SpecialModelPart.item_transform` not touched; PoseOp Rotate not touched; Datapack List and Object kinds not touched.
- Registry main verified via the GitLab raw entry at the gate: owners AdLf0208 (ours, Update route), kind native-mod, only version 0.2.1 published with sha256 c7786f07cc38cde0c20a9bddc87a184a689d1f516ec441a588b320cf83d13b52. Version 0.2.2 was unused.
- Verdict: runtime carry-over, no glue deviation forced. Manifest flip recorded below; rebuild and in-game run are the compile proof.

### Adaptations (recorded deviations, no behaviour change)

1. `horizon-mod.toml`: version 0.2.1 to 0.2.2 and `[native] horizon` 0b14f8acfd97fa2c750e42795249dcc981178ca4 to 7ec3f5b46c2cd06bff377e8080bffef3e7edff19. Mixins pin unchanged, game 26.3 and api 0.2 unchanged.
2. `Cargo.toml`: version 0.2.1 to 0.2.2 to match (identity remains horizon-mod.toml).
3. `tools/e2e.sh`: default CTL path horizon-11cd443 to horizon-7ec3f5b shared ctl (stale pin copy). The launcher-game env exports still override CTL, GAME and the control game at run time; the control game is passed as PLAIN_GAME from CONTROL_GAME.
4. Stale `.horizon/sdk` (0b14f8a copy) deleted and re-seeded from the shared 7ec3f5b SDK cache (`ports/_shared/sdk/7ec3f5b/crates`, byte-identical to a healthy port SDK slice) after two forwarded test attempts failed on the absent remote SDK slice; the forwarded build materialised the SDK remotely and the seeded local slice then synced. No source file changed.
5. `tools/e2e.sh` `fail()` and `on_error()` re-echo their FAIL line after dumping the game log, so the verdict stays in the log tail the slice checker reads. Assertions unchanged; the first SELFTEST run at this pin already failed with the exact expected line before this harness tidy, and the re-run after it failed identically.

### Package (before and after)

- Before (frozen): **0.2.1, 50,340 B, sha256 `c7786f07cc38cde0c20a9bddc87a184a689d1f516ec441a588b320cf83d13b52`**, 32 entries, at 0b14f8a.
- After: **0.2.2, 50,338 B, sha256 `c3aaf401567eea761ead79fabc6fa14ebda6c3f1a357f373d808caff54e49a17`**, 32 entries, at 7ec3f5b. Rebuilt byte-identical twice forwarded (plus a third matching forwarded build), cmp clean, sha equal. Delivered at `ports/charginggadgets/charginggadgets.hmod`.

### Ladder (forwarded first; queue named per step)

Queue at decisions: local 5/5 running with 6 to 17 waiting throughout, so every compile step forwarded with BUILD_LOCAL unset and bare PATH tools.

- Unit: forwarded attempts 1 and 2 failed EXIT:101 on the absent remote `.horizon/sdk` slice (logged `sdk-test-forwarded.log`); after SDK seeding the exact step forwarded green: **25 passed, 0 failed** (`sdk-test.log`, refreshed to top-level evidence).
- Clippy forwarded exit 0, 0 warnings (`sdk-clippy.log`). Fmt forwarded exit 0 (`sdk-fmt.log`).
- Package builds forwarded exit 0 (`sdk-build-forwarded1.log`, `sdk-build1.log`, `sdk-build2.log`, all the same sha).
- Check forwarded exit 0: `charginggadgets 0.2.2 (native-mod, format native-1/7ec3f5b46c2cd06bff377e8080bffef3e7edff19/e59da9094f0c2fdda6c627fe9eff22dec6a906f0, for 26.3)`, 50338 bytes (`sdk-check.log`).
- Fits forwarded exit 0 with the full hash: `7ec3f5b made for` (`sdk-fits.log`).
- Verify: forwarded attempt failed EXIT:2 on the remote relative path (`sdk-verify-forwarded.log`); local `verify-sdk-package.py charginggadgets` **1/1 EXIT:0** with the 25-test line (`sdk-verify.log`).
- Launcher game build: forwarded attempt EXIT:127 (remote relative-path class, `launcher-build-forwarded.log`); scoped-local with `HORIZON_LAUNCHER_OVERRIDE` pointing at `ports/_shared/bin/launcher-pinbuilt-7ec3f5b/horizon-launcher` exit 0 (`launcher-build.log`, override line present). Export verified: `native-7ec3f5b-dc2a9e3a7814`, native-mods.json mods charginggadgets 0.2.2 at 7ec3f5b, left_out empty.

### In-game proof on the new bytes (full existing scenario, re-proven)

Game from the pin-built launcher export above; logs in `ports/_shared/evidence/charginggadgets/repin-7ec3f5b/` with copies in `charginggadgets-e2e/`. Forwarded e2e attempts for both legs logged EXIT:127 (`fwd-e2e-attempt.log`, `fwd-selftest-attempt.log`, plus `fwd-selftest-attempt2.log` after the harness verdict tidy in adaptation 5); proof legs scoped-local per the brief pin-upgrade route.

Default leg `e2e-default.log` **PASS + EXIT:0**, every leg parsed exact:

- Control (plain game, harness CONTROL leg): no station item before or after (counts 0 to 0), setblock leaves `minecraft:air`, no `/charginggadgets` reply. Unknown-id refusal parsed, not just absence of error text.
- A: placed station reads `0/1000000 FE`, block `charginggadgets:charging_station`.
- B: dirt in fuel slot, still 0 FE after 40 ticks, fuel `minecraft:dirt x1` kept.
- C: charge item in empty station, buffer present, item 0 FE after 40 ticks.
- D: item 999000 set, station full, item stops at `1000000/1000000`, station at 999000 FE (debited exactly 1000, stable).
- E: one coal gives exactly 20000 FE, counter 0/0.
- E2: three coals with a discharged item: station 0 FE + item 60000 FE = 60000 FE conserved.
- F: 76 ticks, item 35000 to 225000 (+190000), station 965000 to 775000 (-190000): exactly 2500 FE a tick with conservation (the harness asserts gain equals 2500 times the parsed tick delta and spent equals gain).
- G: stone in charge slot, no buffer, station still holds 10000 FE after 40 ticks.
- H: held reply `999000/1000000 FE`, placed block at z 12 reads 999000 FE.

Counterfactual `e2e-selftest.log`: `SELFTEST=1` flips E to expect 19375, actual 20000, so **FAIL + EXIT:1** with the exact line `FAIL: the station holds 20000 FE, expected 19375`.

Coverage rows are unchanged from the 0.2.1 record: the same families (block and item registration, fuel burn, charge slot, menu data, harness commands info/energy/item/held, charged-item placement) are re-proven above on the new bytes; the ten recorded deviations and gaps below (breaking loses FE, GUI texture and bars, per-slot insert rules, config, particles and sounds, block-to-block transfer exercise, advancement, component and item-group carry) remain not ported and are not claimed by this slice. No family was added or dropped by the re-cut.

### Changelog for 0.2.2

Re-cut of 0.2.1 from retired pin 0b14f8a to Horizon 7ec3f5b with launcher 0.2.109, same version sequence bumped to 0.2.2. No behaviour change: the charging station, its 1000000 FE buffer, one coal as 32 steps of 625 FE, the 2500 FE a tick charge with conservation, the two-slot menu readout, the item charge in its tooltip and placement, and the harness commands are byte-for-byte the same logic, re-proven in game on the new package including the plain-game control and the SELFTEST counterfactual.

### Next slice

Breaking the station keeps its FE (deviation 1 in the gaps list above). Gap line: "Breaking the station loses its FE. Upstream getDrops puts the stored energy on the dropped item; the pin has no loot-function hook for a mod block drops, so the drop is the plain block item." ARCHITECTURE section 3 now records the proven route: `Hooks::block_drops` writes the block entity saved compound onto the dropped stack as vanilla `minecraft:block_entity_data`. Fits the machines tier (block entity plus drops, no new surface beyond the block_drops hook, whose presence at 7ec3f5b must be gated first). Concrete assertion: place a station, set it to 500000 FE with `/charginggadgets energy`, break it in survival, place the dropped item again, and assert the parsed `/charginggadgets info` reply reads 500000/1000000 FE while a fresh uncharged item placed beside it reads 0; `SELFTEST=1` expecting 499375 must FAIL EXIT:1.

## Breaking the station keeps its FE (version 0.2.3, 2026-12-15)

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-review

Gate first, logged before any edit in `ports/_shared/evidence/charginggadgets/breakkeepsfe/gate.log`. Queue check first: local 5/5 running, 14 waiting, no charginggadgets orphan lease; compile steps forwarded first, launcher/e2e proof legs scoped-local after logged forwarded attempts.

### Gate cites

Upstream (Charging Gadgets 1.14.1 at commit 5f6d7b63, fetched at the gate): `ChargingStationBlock.java:61` getDrops takes the BLOCK_ENTITY loot parameter at line 62, builds loot drops at line 64, and at line 70 sets `CGDataComponents.ENERGY` to the tile's stored energy on the first station-item drop. `CGDataComponents.java:16` is the persistent Integer component `charginggadgets:energy`. `ChargingStationItem.java:45` updateCustomBlockEntityTag at line 49 receives that component's FE into the placed block; line 37 is the tooltip read. `ChargingStationTile.java:167-169` saves the energy storage under the `energy` key. So upstream carries only the FE int on the drop; the slots spill separately through onRemove at `ChargingStationBlock.java:78`.

Pin surfaces at 7ec3f5b, per part: `Hooks::block_drops` present (global listener, no BlockPart-scoped variant) with event fields dimension, pos, state, breaker, breaker_entity, block_entity, tool, drops, experience, cancelled; `LevelHost::block_entity_data` reads the removed block entity's saved compound through the event; `LevelHost::state_block` identifies the station; `ItemStack::apply_components` writes component patches on a drop stack. Vanilla placement merges a `minecraft:block_entity_data` payload into the new block entity before placement hooks when its id names the declared type (pin hook notes), which is the proven rftoolsutility route. The survival-break harness route is proven in rftoolsutility's e2e: gamemode survival, hold a pickaxe, ctl break, collect or step onto the drop, read components from the Inventory data line, place the carried item itself.

One design constraint from upstream semantics: the payload must carry only `{id, energy}`. Cloning the whole saved compound would also carry counter and maxburn, and a restored positive counter over the spilled (empty) fuel slot would burn FE from nothing in burn_tick. Upstream carries only FE, and so does the port.

### What landed

- `station::drop_patch(energy)` builds the patch: `minecraft:block_entity_data` with `{id: charginggadgets:charging_station, energy}` clamped to capacity, plus `minecraft:custom_data` with the same FE under the item's existing charge key. Zero or negative carries nothing. The two carriers hold the same value and both placement merges are absolute-set clamped, so they never add; the custom_data carrier is the port's existing tooltip and place-restore path, the block_entity_data carrier is vanilla placement.
- `Hooks::block_drops` in lib.rs: station state only, block entity data read through the event, FE from the existing saved-state reader, patch applied to the first station-item drop (upstream findFirst), and nothing written for an empty station.
- TDD: two new station tests were red first forwarded (25 passed, 2 failed on the stub), then green. Unit total is now 27 passed. `src/runtime.rs` is untouched and byte-identical in the package.
- Version bumped 0.2.2 to 0.2.3 in horizon-mod.toml and Cargo.toml after verifying 0.2.3 unused on registry main (owners AdLf0208). Package: **0.2.3, 52,351 B, sha256 `ba8db84c2e5782d12bb96530dfa3157aeb43910d1298f345cafdf87791497299`**, 32 entries, rebuilt byte-identical twice forwarded. Before this slice the frozen package was 0.2.2, 50,338 B, sha256 `c3aaf401567eea761ead79fabc6fa14ebda6c3f1a357f373d808caff54e49a17`.

### In-game proof (leg I, same run as A-H and CONTROL)

Evidence `ports/_shared/evidence/charginggadgets/breakkeepsfe/e2e-default.log`, PASS plus EXIT:0. Fresh control station at z=-12 reads exactly 0 FE. The H station at z=12 is set by `/charginggadgets energy` and its reply and info line both read `500000/1000000 FE`. In survival with an iron pickaxe the station breaks to air; the picked-up drop's Inventory data line reads, parsed exact: station item at Slot 1b with `minecraft:custom_data {horizon_energy: 500000}` and `minecraft:block_entity_data {id: "charginggadgets:charging_station", energy: 500000}`. Placing that carried drop back (never a fresh item) gives an info line reading `500000/1000000 FE, burning 0/0 steps`. A-H values are unchanged in the same run (one coal 20000 FE, conservation 60000, F gain equals 2500 times ticks, H 999000). Counterfactual `e2e-selftest-break.log`: `SELFTEST_BREAK=1` (also armed by SELFTEST=1) expects 499375 at leg I and fails with `FAIL: the station holds 500000 FE, expected 499375` plus EXIT:1, after A-H and the drop readback pass in the same run. Plain `SELFTEST=1` still fails at leg E as before. First default attempt failed on a harness defect (leg I positions z=16 and z=20 were outside the arena floor z -14..14, kept as `e2e-default-attempt1-arena-range.log`); the rerun with in-arena positions passed with assertions unchanged.

Coverage: breaking-keeps-FE is now `tested` (leg I). Deviation 1 above is closed. Remaining deviations 2-10 are unchanged and not claimed here: the slots still spill on break (upstream does too), and no counter or maxburn rides the drop (upstream does not carry them either).

### Ladder

Forwarded first per step (local queue 5/5 with 14 waiting at decisions): test red then green 27 passed, clippy 0 warnings, fmt clean after one formatting fix, package builds forwarded twice byte-identical, check forwarded exit 0 for 0.2.3, fits forwarded with the full 7ec3f5b hash, verify forwarded attempt failed on the remote relative path then local 1/1 exit 0. Launcher: forwarded attempt exit 127, then scoped-local with the pin-built launcher override exit 0, game `native-7ec3f5b-c6653ea2d8da` with charginggadgets 0.2.3 and nothing left out. E2E forwarded attempts exit 127 for both legs; proof legs scoped-local behind the same override-built game.

### Changelog for 0.2.3

Breaking a charging station now keeps its FE on the dropped item: a station broken in survival drops its own item carrying the stored FE, and placing that item back restores exactly that FE with the burn counter reset, as upstream does. An empty station drops a plain item. All other behaviour is unchanged and re-proven in game in the same run.

### Next slice

Per-slot insert rules (deviation 4): upstream RestrictedSlot refuses a non-fuel item in slot 0 and a non-chargeable item in slot 1, while the port accepts both and refuses in the tick. Gate first whether a menu-slot-rules surface exists at 7ec3f5b that a native mod can name, and whether a ctl route reaches it (menu click path, not the container helper which bypasses menus). Concrete assertion if expressible: with a station open, attempt to place dirt into the charge slot through the menu click path and assert the parsed info line still shows the charge slot empty (or unchanged) and the dirt stack unmoved in the inventory, while coal into the fuel slot succeeds and burns; stone in the fuel slot is the differential; a SELFTEST flip of the charge-slot contents must FAIL EXIT:1. If no expressible route exists, close as blocked with the exact missing symbol and keep deviation 4.

## Per-slot insert rules (version 0.2.4, 2026-12-15)

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-review

Gate first, logged before any edit in `ports/_shared/evidence/charginggadgets/insert-rules/gate.log`. Queue check first: local 5/5 running, 10 waiting, no charginggadgets orphan; compile steps forwarded first, released launcher 0.2.110 primary per leg (pin-built override only on a fresh logged refusal; none occurred).

### Gate cites and rule table

Upstream at commit 5f6d7b63: `ChargingStationTile.java:30-32` Slots FUEL(0), CHARGE(1). Menu path `ChargingStationContainer.java:49-50` places RestrictedSlot fuel then charge; `RestrictedSlot.mayPlace` at lines 123-131: CHARGE accepts only a stack with the item-energy capability (line 125), FUEL accepts only burnTime != 0 (line 128). Automation path `ChargerItemHandler.java:27-38`: FUEL bucket always inserted (lines 28-29), FUEL burnTime at most 0 refused (lines 31-32), CHARGE refused without the capability or while occupied (lines 34-35).

Port rule table (runtime `slot_accepts`, glue computes the inputs): slot 0 accepts bucket or smelting fuel; slot 1 accepts only the station item, the one item answering the item-energy capability in this game (the tick's existing identity equivalent); other slots keep the engine answer. The occupancy clause binds upstream's automation insert, not menu mayPlace, and is not ported as a rule.

Pin surfaces at 7ec3f5b: `MenuPart::menu_slot_rules` with `MenuSlotRulesEvent` (menu, backing slot, container, stack, context, may_place, max_stack) is present and registered with `registrar.menu_part(menu_id, part)`, the disenchanting_table shape proven at this pin. The ctl menu route is interact to open, wait-for screen container, ctl screen slot listing (machine slots from 300), click-slot pickup then place — proven offscreen at this pin by disenchanting_table. This harness launches offscreen now (was headless) for the menu legs; no screenshot or visual claim is made, menus are asserted from parsed screen and info JSON.

One measured surprise, recorded honestly: the first coal attempts read as refusals, and a panic probe (since removed) showed the lent menu host answering burn=1600 and fuel-component present for coal with the correct menu and backing slot — coal had in fact been accepted and consumed by the burn tick within a tick, so the harness slot assertion raced the burn. The harness now asserts carried-empty plus the exact burned buffer. A generated 347-entry vanilla fuel list was tried and removed again as unnecessary once the probe showed both live reads working on the lent host; the shipped rule unions burn time and fuel-component presence only.

### What landed

- `runtime::slot_accepts(slot, is_fuel, is_bucket, is_station_item)` pure rule with SLOT_FUEL and SLOT_CHARGE constants; three unit tests red first forwarded (27 passed, 3 failed), then green. Unit total 30 passed. Runtime.rs changes are additive only.
- `StationMenuPart` MenuPart in station.rs answering may_place for this menu's two slots from burn_time, cooking_fuel component presence, bucket id, and station-item identity; registered via `registrar.menu_part` in lib.rs. Tick refusal for automation-inserted items is unchanged.
- Version bumped 0.2.3 to 0.2.4 after verifying 0.2.4 unused on registry main. Package: **0.2.4, 54,023 B, sha256 `c8730ea902c7c38a02b5a15cea5a50b41bf6d8ee62a82b7d510e7c6e6ab1287d`**, 32 entries, rebuilt byte-identical twice forwarded. Before: 0.2.3, 52,351 B, sha256 `ba8db84c2e5782d12bb96530dfa3157aeb43910d1298f345cafdf87791497299`.

### In-game proof (leg J, same run as A-I and CONTROL)

Evidence `ports/_shared/evidence/charginggadgets/insert-rules/e2e-default.log`, PASS plus EXIT:0, on a game built by the released launcher 0.2.110 with no override. Through the menu path on leg I's fresh station: dirt clicked into the charge slot is refused (parsed info charge empty, dirt count still 1 in inventory, buffer 0); stone clicked into the fuel slot is refused (fuel empty, buffer still 0 after 20 ticks); a bucket is accepted into the fuel slot and taken back out; coal clicked into the fuel slot is accepted and burns to exactly 20000 FE with the fuel slot empty. A-I values are unchanged in the same run, including the break-FE readback at 500000. Counterfactual `e2e-selftest-insert.log`: `SELFTEST_INSERT=1` (also armed by SELFTEST=1) expects 19375 after the coal burn and fails with `FAIL: the station holds 20000 FE, expected 19375` plus EXIT:1, after both refusals pass in the same run. Three earlier attempts are kept named (coal slot assertion raced burn consumption; assertions were corrected, never weakened).

Coverage: per-slot menu insert rules are now `tested` (leg J). Deviation 4 is closed for the menu path as recorded above; deviations 2, 3 and 5-10 remain as recorded.

### Ladder

Forwarded first per step: test red then green 30 passed, clippy 0 warnings, fmt clean, builds forwarded twice byte-identical, check forwarded exit 0 for 0.2.4, fits forwarded full-hash exit 0, verify forwarded attempt failed on the remote relative path then local 1/1 exit 0. Launcher: forwarded attempt exit 127, then released 0.2.110 scoped-local exit 0 (no override line in the log), game `native-7ec3f5b-2fc155274e26` with charginggadgets 0.2.4 and nothing left out. E2E forwarded attempts exit 127 for both legs; proof legs scoped-local on the released-launcher game.

### Changelog for 0.2.4

The charging station menu now enforces upstream's per-slot insert rules: the fuel slot takes only smelting fuel or a bucket, and the charge slot takes only the station item itself, so dirt, stone and coal can no longer be seated in the wrong slot through the menu. Breaking, burning, charging and all other behaviour are unchanged and re-proven in game in the same run.

### Next slice

The GUI texture and bars (deviation 3): upstream draws the carried charging_station.png panel with energy and burn bars, while the port's menu uses the plain panel with numeric readouts. Gate first whether the pin's screen draw surface can blit the carried GUI texture (or an equivalent texture region) from a native mod at 7ec3f5b, then a client-half slice with an offscreen screenshot assertion: open the station menu in a charged, burning state and assert the rendered frame shows the GUI background and a fill level matching the parsed FE and burn counter, against an empty-station differential; a SELFTEST flip of the expected fill must FAIL EXIT:1. If no texture blit surface exists, close as blocked with the exact missing symbol and keep deviation 3.

## GUI background and bars (version 0.2.5, 2026-12-15)

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-review

Gate first, logged before any edit in `ports/_shared/evidence/charginggadgets/guitexture/gate.log`. Ledger tier for this family is machines (server) plus a client GUI half (screen_draw is client-side); e2e legs are Tier L offscreen local, compile steps Tier R forwarded. Queue check first: local 5/5 running, 18 waiting, no charginggadgets orphan.

### Gate cites and fill formulas

Upstream at commit 5f6d7b63: `ChargingStationScreen.java:18` texture `charginggadgets:textures/gui/charging_station.png`; `:50` background blit at (leftPos, topPos) size 176x166; burn bar `:52-56` maxHeight 13, remaining = counter*13/maxBurn, blit src (176, 13-remaining) 14 wide by remaining+1 at (left+66, top+26+13-remaining); energy bar `:58-62` height 70, remaining = energy*70/maxPower, blit src (176, 84-remaining) 16 wide at (left+8, top+78-remaining); title label at (55,8) line 67; hover tooltip rect over the energy bar lines 33-39.

Pin surfaces at 7ec3f5b: `DrawContext::sprite` (atlas sub-rect blit) and `DrawContext::fill` (solid GUI rect) both present; campaign-proven gauge pattern is fill rects (mekanismgenerators, refinedtypes), and no port uses sprite() for GUI yet, so fills are the minimal proven route. `Screen.own_background` leaves the plain panel and slot frames to the mod's screen_draw. Offscreen screenshot route proven by the insert-rules slice; screenshots here are read-opened (vision) and pixel-counted (PIL), the counts being the fail-capable assertion.

Asset provenance: licence-gate reports MIT dispatchable (exit 0), so carrying upstream art would be licence-permissible and is stated here as the allowance considered. Instead the shipped GUI is procedural: the pre-existing carried jar png (2680 B, sha256 d6d1cfc0...ffc1e8, referenced by nothing) was deleted from the package and colours were sampled from it at the gate (panel C6C6C6, energy red FF0000, burn amber FFB600, slot frame 8B8B8B). Jar-derived GUI texture bytes in the 0.2.5 package: **0**. The slice-1 carried block/item textures are untouched by this slice.

### What landed

- Pure rules in runtime.rs: `energy_bar_height` (energy*70/capacity truncated, clamped 0..70, capacity 0 draws nothing) and `burn_bar_height` (counter*13/maxBurn truncated, clamped 0..13), with ENERGY_BAR_HEIGHT and BURN_BAR_HEIGHT constants. Two unit tests red first forwarded (30 passed, 2 failed), then green; unit total 32 passed.
- `screen_draw` redrawn: procedural panel (176x166), two slot frames at the slot pixels, dark bar troughs at upstream geometry, FE fill (16 wide at x+8, height from the pure rule, drawn only when the height is positive — upstream's 1px baseline is omitted so empty reads empty) and burn fill (14 wide at x+66), plus upstream-positioned title (55,8) and Inventory labels (own_labels set, so the engine title no longer overlaps the FE bar; the first screenshot attempt showed that overlap and is kept). Numeric text readouts removed. Menu test updated for own_background and own_labels.
- The jar GUI png deleted (package entries 32 to 31) and CONTENT.md updated.
- Version bumped 0.2.4 to 0.2.5 after verifying 0.2.5 unused. Package: **0.2.5, 52,757 B, sha256 `2b3ca10105fa42f066c5ffaadeb4f752c9568b6fc798d021a4e4df6f1c71c447`**, rebuilt byte-identical twice forwarded. Before: 0.2.4, 54,023 B, sha256 `c8730ea902c7c38a02b5a15cea5a50b41bf6d8ee62a82b7d510e7c6e6ab1287d`.

### In-game proof (leg K, offscreen, same run as A-J and CONTROL)

Evidence `ports/_shared/evidence/charginggadgets/guitexture/e2e-default.log` PASS plus EXIT:0 on a released-launcher 0.2.110 game (no override). Rig parsed exact before the shot: FE=1000000, counter=12/32 (burn frozen by the full buffer). Charged screenshot pixel counts: FE red 10035, burn amber 630, panel grey 237562. Empty differential (E2 station, 0 FE, counter 0): FE red 0, burn amber 0, panel grey 237562. Vision read-open of both PNGs agrees with the counts: charged frame shows the grey panel titled Charging Station clear of a full-height red FE bar at left, a small amber burn segment at the foot of its dark trough, and the two grey slot frames; empty frame shows only the dark troughs, no red and no amber, with the station item in the charge slot. The earlier label-overlap attempt is kept as `e2e-default-attempt1-label-overlap.log` with its screenshot. Counterfactual `e2e-selftest-gui.log`: `SELFTEST_GUI=1` expects zero FE pixels in the charged shot and fails with `FAIL: selftest-gui: charged FE fill pixels 10035, expected 0` plus EXIT:1. Note the charged PNGs on disk after the selftest run are that run's (counter 13/32, burn 756 px, preserved as gui-charged-selftest.png); the default run's counts above are from its own log line.

Coverage: GUI background, FE bar and burn bar are now `tested` (leg K, screenshots in evidence). Deviation 3 is closed as recorded above; deviations 2 and 5-10 remain (hover tooltip over the energy bar is part of deviation 3's remainder).

### Ladder

Forwarded first per step: test red then green 32 passed, clippy 0 warnings, fmt clean, builds forwarded twice byte-identical, check forwarded exit 0 for 0.2.5, fits forwarded full-hash exit 0, verify forwarded attempt failed on the remote relative path then local 1/1 exit 0. Launcher: forwarded attempt exit 127, then released 0.2.110 scoped-local exit 0 with no override line, game `native-7ec3f5b-320aa5423755` with charginggadgets 0.2.5 and nothing left out. E2E forwarded attempts exit 127 for both legs; proof legs scoped-local offscreen on the released game (vision read-opened as above).

### Changelog for 0.2.5

The charging station menu now draws its own background with upstream's bar geometry: a red energy bar that fills with the stored FE and an amber burn bar that fills with the burning steps, over a plain panel with framed slots. The numeric readouts are replaced by the bars, the unused carried GUI texture no longer ships, and all station behaviour is otherwise unchanged and re-proven in game in the same run.

### Next slice

The remaining deviation 5 item: a stack of more than one item in the charge slot is left alone by the tick (the engine's item-energy helpers act on one item, and the tick's count check leaves multi-stacks untouched), while upstream keeps one component for the whole stack and charges it. Gate first whether charging one item out of a counted stack (split-one charge, or stack-wide energy) is expressible with the pin's item-energy surface at 7ec3f5b without breaking the count-1 conservation proofs. Concrete assertion if expressible: seat a stack of 2 station items in the charge slot of a station holding 10000 FE, tick, and assert the parsed info line shows the charge slot holding exactly one item charged by exactly 2500 FE (or the stack charged by the gated rule) with the station debited by exactly the moved amount and no FE created; a stone stack differential takes nothing; a SELFTEST flip of the moved amount must FAIL EXIT:1. If only split-or-nothing is expressible, state that deviation precisely. After deviation 5, the remaining slice-1 gaps are the GUI hover tooltip (deviation 3 remainder), config file (6), particles/sounds/comparator (7) and the advancement carry (9).

## Multi-item charge slot (version 0.2.6, 2026-12-15)

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices,rust-review

Gate first, logged before any edit in `ports/_shared/evidence/charginggadgets/multiitemcharge/gate.log`. Ledger tier for this family is machines (server tick plus item-energy surface); menu placement legs run offscreen local, compile steps forwarded. Queue check first: local 5/5 running, 14 waiting, no charginggadgets orphan.

### Gate cites and move derivation

Upstream at commit 5f6d7b63: ticker `ChargingStationTile.java:91-93` charges whatever stack sits in CHARGE at any count; `chargeItem` lines 98-106 takes the stack's item-energy capability, receives min(stored, 2500), and debits exactly what was accepted. The capability backs onto the stack's single energy component, so the pool is stack-wide (one value for the whole stack, capped as one item's storage), never per-item. The occupancy clause (`ChargerItemHandler.java:34`, refused while the charge slot is occupied) binds automation inserts only; menu mayPlace (line 125) has no occupancy check, so a player menu merge is upstream's only path to a counted charge stack.

Landed port composition before this slice: the tick already rewrote the whole slot stack with the pool charge (clone plus component patch, count preserved), but `stack_charge` and `charged` both returned nothing for count != 1. The gated move is therefore stack-wide exactly as upstream: remove those two count guards behind a pure pool read. No split primitive is needed (the slot holds one stack; splitting would need a second home) and none is used.

Pin surfaces: ItemStack clone/apply_components/count already in use; Station::charge_step is count-agnostic (pool in, debit out); info readout prints count and pool (`x2 10000/1000000 FE`); menu merge mechanics proven by the insert-rules slice. New pure helper `runtime::stack_pool(count, stored)` (0 at count 0, else clamped stored) is the TDD seam.

### What landed

- `runtime::stack_pool` with one unit test red first forwarded (32 passed, 1 failed), then green; unit total 33 passed.
- Glue: `stack_charge` reads the pool at any positive count via stack_pool; `charged` grows the same pool preserving count (still refusing count 0). The capability-handler path (`/item` command) is unchanged and unclaimed for counted stacks.
- Version bumped 0.2.5 to 0.2.6 after verifying 0.2.6 unused. Package: **0.2.6, 52,994 B, sha256 `67a1bbdd54f208bb0846305d13f363885257b4179882d2f683d27e60fe0ce372`**, 31 entries, rebuilt byte-identical twice forwarded. Before: 0.2.5, 52,757 B, sha256 `2b3ca10105fa42f066c5ffaadeb4f752c9568b6fc798d021a4e4df6f1c71c447`.

### In-game proof (leg L, menu path, same run as A-K and CONTROL)

Evidence `ports/_shared/evidence/charginggadgets/multiitemcharge/e2e-default.log`, PASS plus EXIT:0 on a released-launcher 0.2.110 game (no override). Two single station items are menu-merged into the charge slot (screen count 2 parsed; a whole-stack pickup attempt is kept as attempt 1, where the second click grabbed leg I's carried drop instead). With the station set to exactly 10000 FE and no fuel burning, the tick window drains the station into the one pool: parsed info `charginggadgets:charging_station x2 10000/1000000 FE` with station 0 FE, total conserved-checked in the harness (station + pool = 10000 exact, no FE created). Differential: a two-stone charge stack (seated by block-container write as setup, since every insertion path now refuses stone at charge) takes nothing over 40 ticks — station still exactly 10000 FE, charge `minecraft:stone x2 no buffer`. Counterfactual `e2e-selftest-multi.log`: `SELFTEST_MULTI=1` expects a 9375 pool and fails with `FAIL: the charge slot's item holds 10000 FE, expected 9375` plus EXIT:1. A debug-traced attempt is kept (third container-helper merge exits 1 under the insert rules, which is why the differential seats by container write). K's GUI legs are green in the same run (charged FE red 10035, empty 0); no new screenshot claim is made for L (parsed proof only, stated), and the charged PNG on disk is the selftest-multi run's (preserved as gui-charged-selftest-multi.png).

Coverage: multi-item charge stacks are now `tested` (leg L). Deviation 5 is closed as recorded above; deviations 2, 6, 7, 9, 10 remain, plus deviation 3's hover-tooltip remainder.

### Ladder

Forwarded first per step: test red then green 33 passed, clippy 0 warnings, fmt clean, builds forwarded twice byte-identical, check forwarded exit 0 for 0.2.6, fits forwarded full-hash exit 0, verify forwarded attempt failed on the remote relative path then local 1/1 exit 0. Launcher: forwarded attempt exit 127, then released 0.2.110 scoped-local exit 0 with no override line, game `native-7ec3f5b-c1733611d0eb` with charginggadgets 0.2.6 and nothing left out. E2E forwarded attempts exit 127 for both legs; proof legs scoped-local offscreen on the released game.

### Changelog for 0.2.6

A stack of station items in the charge slot now charges as one pool: menu-merge two items into the charge slot and the station fills their shared charge at 2500 FE a tick, debited exactly, with the total conserved. Single-item charging, burning, breaking and all GUI behaviour are unchanged and re-proven in game in the same run.

### Next slice

The GUI hover tooltip (deviation 3 remainder): upstream shows the energy and burn-time lines when hovering the energy bar (ChargingStationScreen.java:33-39). Gate first whether the pin screen-draw surface can draw a tooltip at reading time and whether ctl guide-hover route exists offscreen. Concrete assertion if expressible: hover the charged station's energy bar and assert the parsed tooltip lines read the exact FE and remaining burn seconds at the frozen rig (1000000 FE, counter 12/32 at shot time), empty differential shows the no-fuel line, and a SELFTEST flip of the expected FE text must FAIL EXIT:1, with the tooltip frame screenshot read-opened. If no tooltip surface or hover route exists, close as blocked with the exact missing symbol and keep the deviation. After that, the remaining slice-1 gaps are config (6), particles/sounds/comparator (7) and the advancement carry (9).
