//! The Charging Station's glue: the block entity Part, the block's container
//! and energy declarations, the station item's own charge, the saved state and
//! the `/charginggadgets` command bodies.
//!
//! Every rule lives in [`crate::runtime`] (the retired bundle's `runtime.rs`,
//! byte-identical); this file reads the game, calls it and writes the result
//! back. Its tests pin what it *declares* (two slots and the menu, an
//! insert-only buffer, the item's own buffer), that the saved compound reads
//! back, the item's charge key, and the exact line `/charginggadgets info`
//! prints.
use std::collections::HashMap;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{LazyLock, Mutex, OnceLock};

use mod_api::{
    self, AnalogOutputEvent, BlockEntityEvent, BlockEntityPart, BlockEntityTickEvent,
    BlockEntityTickReply, BlockEntityTicksEvent, BlockEntityTypeKey, BlockPart, CanPlaceItemEvent,
    ClientHost, Component, ComponentId, Compound, Direction, ENERGY, HasAnalogOutputEvent, Host,
    HostTransaction, ItemKey, ItemPart, ItemResource, ItemStack, LevelHost, LevelRef, LevelSide,
    MenuPart, MenuSlotRulesEvent, ModContainer, ModEnergyBuffer, NeighbourUpdate,
    OnBlockPlacedByEvent, Registrar, Screen, ScreenDrawEvent, ScreenEvent, ScreenTooltipEvent,
    ServerHost, Tag, Text, TooltipEvent,
};

use crate::runtime::{
    CAPACITY, FuelSlot, ItemBuffer, MAX_TRANSFER, SLOT_CHARGE, SLOT_FUEL, Station,
    advancement_criterion_done, advancement_done, burn_bar_height, comparator_signal,
    energy_bar_height, fill_to_target, parse_capacity, slot_accepts, stack_pool, tooltip_lines,
};

/// The configured buffer size (`general.chargerMaxEnergy` in the server
/// config): upstream's default until `config_loading` hands the file back,
/// then whatever the file holds. Read live by the tick, the commands, the
/// item handler and the tooltip; the `block_energy` declaration keeps the
/// default (it is snapshotted at registration, before a Server config loads
/// for a world), so an external insert above the configured cap is clamped
/// back on the next read.
static CONFIGURED_CAPACITY: AtomicI32 = AtomicI32::new(CAPACITY);

/// The capacity in force now.
pub(crate) fn configured_capacity() -> i32 {
    CONFIGURED_CAPACITY.load(Ordering::Relaxed).max(0)
}

/// `config_loading` / `config_reloading`: adopt the capacity the server
/// config file now holds.
pub(crate) fn apply_config_text(text: &str) {
    CONFIGURED_CAPACITY.store(parse_capacity(text), Ordering::Relaxed);
}

/// The last comparator strength each station reported, keyed by dimension id
/// and position. The pin's `analog_output` hook gets a `&dyn LevelHost`,
/// which cannot resolve a block entity from a position (only a `Host` can),
/// so the station's own tick mirrors its strength here and the Part reads the
/// mirror — the pattern the powah and actuallyadditions comparator slices
/// proved at this pin. A tick runs every server tick, so the mirror is at
/// most one tick old; a changed mirror publishes an `OutputSignal` neighbour
/// update, which is what makes a vanilla comparator beside the station
/// re-read it.
type AnalogCache = HashMap<(String, [i32; 3]), i32>;

static ANALOG: LazyLock<Mutex<AnalogCache>> = LazyLock::new(|| Mutex::new(HashMap::new()));

/// The strength a comparator reads at `pos` in `dimension`, or 0 for a
/// station that has not ticked here yet.
fn analog_at(dimension: &str, pos: [i32; 3]) -> i32 {
    ANALOG
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .get(&(dimension.to_owned(), pos))
        .copied()
        .unwrap_or(0)
        .clamp(0, 15)
}

/// The level the ticking block entity belongs to (the in-place level).
fn in_place_level(host: &dyn ServerHost) -> Option<LevelRef> {
    host.levels()
        .list_levels()
        .into_iter()
        .find(|level| level.in_place(host))
}

/// Mirror `station`'s comparator strength and, when it changed, tell the
/// comparators beside it to re-read (an equal value does nothing, so an idle
/// station costs no updates).
fn publish_analog(host: &mut dyn ServerHost, level: LevelRef, pos: [i32; 3], station: &Station) {
    let strength = comparator_signal(station.energy, station.cap());
    let dimension = level.dimension().id(&*host).unwrap_or_default();
    let changed = {
        let mut map = ANALOG
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        map.insert((dimension, pos), strength) != Some(strength)
    };
    if changed && let Some(state) = level.block_state(&*host, pos) {
        let _ = level.update_neighbors(host, pos, state, NeighbourUpdate::OutputSignal);
    }
}

/// The station block and its item (`BlockRegistry.CHARGING_STATION`).
pub(crate) const STATION: &str = "charginggadgets:charging_station";

/// The block entity type's path, in this mod's namespace.
const STATION_TYPE: &str = "charging_station";

/// The recipe-unlock advancement the content carries
/// (`data/charginggadgets/advancement/recipes/redstone/charging_station.json`).
pub(crate) const ADVANCEMENT_ID: &str = "charginggadgets:recipes/redstone/charging_station";

/// The menu type the content declares (`data/charginggadgets/horizon/menu/`).
pub(crate) const MENU: &str = "charginggadgets:charging_station_menu";

/// Upstream's slot order (`ChargingStationTile.Slots`).
const FUEL_SLOT: usize = 0;
const CHARGE_SLOT: usize = 1;
const SLOT_COUNT: usize = 2;

/// Upstream's saved keys (`saveAdditional`).
const KEY_ENERGY: &str = "energy";
const KEY_COUNTER: &str = "counter";
const KEY_MAX_BURN: &str = "maxburn";

/// Where the station item keeps its charge now: upstream's registered
/// persistent int component `charginggadgets:energy`
/// (`CGDataComponents.ENERGY` at 5f6d7b63), declared through
/// `Hooks::component_types`. Writes go there only.
pub(crate) const ENERGY_COMPONENT: &str = "charginggadgets:energy";

/// The legacy charge key, read only: the int `horizon_energy` under
/// `minecraft:custom_data` (`native_item_energy`, API 307), so a charged item
/// made before the typed migration keeps its charge on read and is migrated
/// to the typed component on its next charge write.
const CUSTOM_DATA: &str = "minecraft:custom_data";
const ITEM_ENERGY_KEY: &str = "horizon_energy";

/// The vanilla component that moves a block entity's saved data on its item
/// (`BlockEntity.applyComponentsFromItemStack`); its payload `id` must name the
/// declared block entity type or placement ignores it.
const BLOCK_ENTITY_DATA: &str = "minecraft:block_entity_data";

/// The block entity type id a carried payload names: the declared type
/// (`block_entity_type("charging_station")`) in this mod's namespace.
const STATION_TYPE_ID: &str = "charginggadgets:charging_station";

/// `minecraft:cooking_fuel` as a component id, for presence reads.
fn cooking_fuel() -> ComponentId {
    ComponentId::new("minecraft:cooking_fuel")
        .expect("`minecraft:cooking_fuel` is a namespaced component id")
}

/// `charginggadgets:energy` as a component id, for presence reads.
fn energy_component_id() -> ComponentId {
    ComponentId::new(ENERGY_COMPONENT)
        .expect("`charginggadgets:energy` is a namespaced component id")
}

/// `minecraft:custom_data` as the component the item's charge lives in.
fn custom_data() -> ComponentId {
    ComponentId::new(CUSTOM_DATA).expect("`minecraft:custom_data` is a namespaced component id")
}

/// The block entity type declared for the station, built in `Hooks::register`.
/// The registry key of the station item, the one stack `charge_slot` may charge: the item is the
/// only one with an `ITEM_ENERGY` capability, and the block entity is out of the world during its
/// own tick, so the item's identity is the check (a stone in the charge slot must not be
/// "charged" with the station's FE).
static STATION_KEY: OnceLock<ItemKey> = OnceLock::new();

/// Remember the station item's registry key; registration runs before any tick.
pub(crate) fn remember_item(key: ItemKey) {
    let _ = STATION_KEY.set(key);
}

/// The bucket item's registry key, resolved at registration for
/// `can_place_item` (which has no host to look ids up with, matching upstream
/// ChargerItemHandler's explicit bucket exception in the fuel slot).
static BUCKET_KEY: OnceLock<ItemKey> = OnceLock::new();

/// Remember the bucket item's registry key; registration runs before any tick.
pub(crate) fn remember_bucket(key: ItemKey) {
    let _ = BUCKET_KEY.set(key);
}

/// Whether `stack` is a plain bucket.
fn is_bucket(stack: &ItemStack) -> bool {
    BUCKET_KEY.get().is_some_and(|key| stack.item() == *key)
}

/// `minecraft:cooking_fuel` as a component a stack can be asked for without a
/// host (`can_place_item` has none): presence is the fuel test upstream's
/// automation rule makes (`getBurnTime > 0` there, the component here).
struct CookingFuelTag;

impl Component for CookingFuelTag {
    type Value = Tag;

    fn id(&self) -> &str {
        "minecraft:cooking_fuel"
    }

    fn decode(&self, value: &Tag) -> Option<Tag> {
        Some(value.clone())
    }

    fn encode(&self, value: Tag) -> Tag {
        value
    }
}

/// Whether `stack` carries the cooking-fuel component (a smelting fuel).
fn is_fuel(stack: &ItemStack) -> bool {
    stack.get(&CookingFuelTag).is_some()
}

/// The station item's registry key, resolved at registration for `block_drops`
/// (which has no game host to look it up with).
pub(crate) fn station_item() -> Option<ItemKey> {
    STATION_KEY.get().cloned()
}

/// Whether `stack` is this mod's station item.
fn is_station_item(stack: &ItemStack) -> bool {
    STATION_KEY.get().is_some_and(|key| stack.item() == *key)
}

pub(crate) fn declare(registrar: &mut dyn Registrar) -> BlockEntityTypeKey {
    registrar
        .block_entity_type(STATION_TYPE)
        .blocks(&[STATION_TYPE])
        .build()
}

/// The station's container: two slots every face reaches — fuel 0, charge 1 —
/// and the station menu. Upstream's `ChargerItemHandler` is a plain
/// `ItemStackHandler`, so automation reaches both slots from every side; the
/// per-item rules live in `insertItem`, which a face list cannot express (the
/// tick refuses anything it cannot burn or charge).
pub(crate) fn container() -> ModContainer {
    ModContainer {
        slots: SLOT_COUNT,
        faces: std::array::from_fn(|_| vec![FUEL_SLOT, CHARGE_SLOT]),
        inputs: vec![FUEL_SLOT, CHARGE_SLOT],
        outputs: vec![FUEL_SLOT, CHARGE_SLOT],
        menu: Some(MENU.to_owned()),
    }
}

/// The station's FE buffer (`native_block_entity_energy`, API 142): 1,000,000
/// FE, any side may fill it up to a whole buffer a call, and nothing may drain
/// it (`ChargerEnergyStorage.canExtract` is false and `extractEnergy` answers 0).
/// The declaration is snapshotted at registration, before the Server config
/// loads, so its capacity is the default even when the config sets another;
/// the tick and every read clamp to the configured capacity (see
/// [`CONFIGURED_CAPACITY`]).
pub(crate) fn battery() -> ModEnergyBuffer {
    ModEnergyBuffer {
        capacity: CAPACITY,
        max_insert: MAX_TRANSFER,
        max_extract: 0,
        insert_faces: [true; 6],
        extract_faces: [false; 6],
    }
}

/// The station menu (`native_screen`, API 19): upstream's 176 x 166 panel
/// with its two slots at `ChargingStationContainer`'s pixels. The background
/// is the mod's own (procedural panel, slot frames and bars in `screen_draw`),
/// so Horizon leaves out its plain panel and slot frames.
pub(crate) fn menu() -> Screen {
    Screen {
        width: 176.0,
        height: 166.0,
        slots: vec![Some([65.0, 43.0]), Some([119.0, 43.0])],
        inventory_y: 84.0,
        inventory_x: 8.0,
        own_labels: true,
        own_background: true,
        ..Screen::default()
    }
}

/// Procedural GUI colours, sampled from upstream's atlas at the gate: panel
/// grey, slot frame grey, bar trough dark, energy red, burn amber.
const GUI_PANEL: u32 = 0xFFC6_C6C6;
const GUI_SLOT_FRAME: u32 = 0xFF8B_8B8B;
const GUI_TROUGH: u32 = 0xFF37_3737;
const GUI_ENERGY: u32 = 0xFFFF_0000;
const GUI_BURN: u32 = 0xFFFF_B600;

/// The station saved in a block entity's compound; a fresh one is empty.
pub(crate) fn read(saved: &Tag) -> Station {
    let capacity = configured_capacity();
    Station {
        capacity,
        energy: int(saved, KEY_ENERGY).clamp(0, capacity),
        counter: int(saved, KEY_COUNTER),
        max_burn: int(saved, KEY_MAX_BURN),
    }
}

/// Write the tick's result back, under upstream's keys: the buffer's amount
/// (`energy`, the int the energy capability reads), the burning counter and the
/// steps the last fuel item gave.
pub(crate) fn write(saved: &mut Tag, state: &Station) {
    let Tag::Compound(nbt) = saved else {
        return;
    };
    nbt.insert(KEY_ENERGY.into(), Tag::Int(state.energy));
    nbt.insert(KEY_COUNTER.into(), Tag::Int(state.counter));
    nbt.insert(KEY_MAX_BURN.into(), Tag::Int(state.max_burn));
}

/// A saved int, 0 when absent or of another type.
fn int(saved: &Tag, key: &str) -> i32 {
    match saved.get(key) {
        Some(Tag::Int(value)) => *value,
        _ => 0,
    }
}

/// The charge the item at `data` keeps, 0 when it holds none.
pub(crate) fn item_energy_of(data: &Compound) -> i32 {
    match data.get(&ITEM_ENERGY_KEY.into()) {
        Some(Tag::Int(energy)) => (*energy).max(0),
        _ => 0,
    }
}

/// Keep `energy` as the item's charge; 0 removes it, so an empty item stacks
/// with a new one.
pub(crate) fn with_item_energy(data: &mut Compound, energy: i32) {
    if energy > 0 {
        data.insert(ITEM_ENERGY_KEY.into(), Tag::Int(energy));
    } else {
        data.remove(&ITEM_ENERGY_KEY.into());
    }
}

/// The component patch a broken station's drop carries: upstream's `getDrops`
/// puts only the stored FE on the dropped station item (its `energy` component),
/// and placement fills the new block from it. The patch carries that FE both as
/// vanilla `minecraft:block_entity_data` (`{id, energy}` only — never the burn
/// counter, whose fuel slot spilled) and as the typed
/// `charginggadgets:energy` component, the same value through both carriers;
/// placement merges are absolute-set clamped, so the two never add. An empty
/// station's drop carries nothing.
pub(crate) fn drop_patch(energy: i32) -> Compound {
    let energy = energy.clamp(0, configured_capacity());
    if energy == 0 {
        return Compound::new();
    }
    let mut payload = Compound::new();
    payload.insert("id".into(), Tag::String(STATION_TYPE_ID.into()));
    payload.insert(KEY_ENERGY.into(), Tag::Int(energy));
    let mut patch = Compound::new();
    patch.insert(BLOCK_ENTITY_DATA.into(), Tag::Compound(payload));
    patch.insert(ENERGY_COMPONENT.into(), Tag::Int(energy));
    patch
}

/// What `/charginggadgets info` prints about one block entity.
pub(crate) struct Sight {
    pub(crate) pos: [i32; 3],
    pub(crate) capacity: i32,
    pub(crate) energy: i32,
    pub(crate) counter: i32,
    pub(crate) max_burn: i32,
    pub(crate) fuel: Option<(String, u32)>,
    pub(crate) charge: Option<Charge>,
}

/// The item in the charge slot, as the readout prints it.
pub(crate) struct Charge {
    pub(crate) item: String,
    pub(crate) count: u32,
    pub(crate) buffer: Option<(i32, i32)>,
}

impl Sight {
    /// The report line, with the world time it was taken at: `t=` is what the
    /// in-game check uses to prove a reply is fresh.
    pub(crate) fn line(&self, t: i64) -> String {
        let fuel = match &self.fuel {
            Some((item, count)) => format!("{item} x{count}"),
            None => "empty".to_owned(),
        };
        let charge = match &self.charge {
            Some(Charge {
                item,
                count,
                buffer: Some((amount, capacity)),
            }) => format!("{item} x{count} {amount}/{capacity} FE"),
            Some(Charge {
                item,
                count,
                buffer: None,
            }) => format!("{item} x{count} no buffer"),
            None => "empty".to_owned(),
        };
        format!(
            "Charging Station at {:?}: {}/{} FE, burning {}/{} steps, fuel {fuel}, charge {charge}, \
             t={t}",
            self.pos, self.energy, self.capacity, self.counter, self.max_burn,
        )
    }
}

/// `/charginggadgets info <pos>`: the report line, or `None` when no charging
/// station stands there. The block id is the test, so a chest at that position
/// is "not a charging station", not a station at 0 FE.
pub(crate) fn info_line(host: &mut dyn ServerHost, pos: [i32; 3]) -> Option<String> {
    let level = host.level(host.dimension())?;
    if level.block(&*host, pos)?.id(&*host) != STATION {
        return None;
    }
    let entity = host.block_entity(level, pos)?;
    let saved = Tag::Compound(entity.data(&*host)?);
    let fuel = entity
        .item_slot(&*host, FUEL_SLOT as u32)
        .ok()
        .flatten()
        .map(|stack| (stack.item().id(&*host), stack.count()));
    let charge = entity
        .item_slot(&*host, CHARGE_SLOT as u32)
        .ok()
        .flatten()
        .map(|stack| Charge {
            item: stack.item().id(&*host),
            count: stack.count(),
            buffer: item_buffer_of(host, level, pos),
        });
    let station = read(&saved);
    let sight = Sight {
        pos,
        capacity: station.capacity,
        energy: station.energy,
        counter: station.counter,
        max_burn: station.max_burn,
        fuel,
        charge,
    };
    Some(sight.line(level.game_time(&*host).unwrap_or(0)))
}

/// The charge slot's item buffer: its amount and capacity, read directly
/// from the slot stack (the station item declares no item-energy capability,
/// matching upstream), or `None` for an item without a buffer.
fn item_buffer_of(
    host: &mut dyn ServerHost,
    level: mod_api::LevelRef,
    pos: [i32; 3],
) -> Option<(i32, i32)> {
    let entity = host.block_entity(level, pos)?;
    let stack = entity
        .item_slot(&*host, CHARGE_SLOT as u32)
        .ok()
        .flatten()?;
    if !is_station_item(&stack) {
        return None;
    }
    let capacity = configured_capacity();
    Some((raw_charge(&stack).clamp(0, capacity), capacity))
}

/// `/charginggadgets energy <pos> <amount>`: set the buffer's amount, the
/// harness control the in-game check uses. Answers with the amount it stored,
/// or `None` when no charging station stands there (a foreign block entity is
/// left alone: writing `energy` into a chest's saved data would be a foreign key
/// in someone else's compound).
pub(crate) fn set_energy(host: &mut dyn ServerHost, pos: [i32; 3], amount: i32) -> Option<i32> {
    let level = host.level(host.dimension())?;
    if level.block(&*host, pos)?.id(&*host) != STATION {
        return None;
    }
    let entity = host.block_entity(level, pos)?;
    let energy = amount.clamp(0, configured_capacity());
    let mut patch = Compound::new();
    patch.insert(KEY_ENERGY.into(), Tag::Int(energy));
    // `merge_data` is `/data merge block`: it loads the patch and marks the chunk
    // changed, which is the `setChanged` the retired bundle had to fake.
    entity.merge_data(host, patch).ok().map(|_| energy)
}

/// `/charginggadgets insert <pos> <amount>`: offer `amount` FE to the
/// station at `pos` through its block-energy declaration (`ENERGY`
/// capability, east face — the route a foreign machine's insert takes),
/// answering how much the declaration accepted. The declaration's capacity
/// is the registration-time snapshot (the 1,000,000 default), so an insert
/// can store above a lowered configured cap in the raw compound; every
/// read/tick clamps it back (the 0.2.8 declared remainder, exercised by
/// leg S). `None` when no charging station stands there.
pub(crate) fn insert_energy(host: &mut dyn ServerHost, pos: [i32; 3], amount: i32) -> Option<u32> {
    let level = host.level(host.dimension())?;
    if level.block(&*host, pos)?.id(&*host) != STATION {
        return None;
    }
    let handler = level.capability(host, &ENERGY, pos, Some(Direction::East))?;
    let offer = u32::try_from(amount.max(0)).unwrap_or(u32::MAX);
    let accepted = host
        .transaction(|host, tx| {
            Ok::<u32, std::convert::Infallible>(handler.insert(host, tx, offer))
        })
        .unwrap_or(0);
    Some(accepted)
}

/// `/charginggadgets item <pos> <amount>`: charge the item in the station's
/// charge slot up to `target` FE by a direct stack write (the station item
/// declares no item-energy capability, matching upstream), or `None` when
/// the slot holds no station item. Only a fill is possible: the station
/// item's buffer has no extract limit (`canExtract` is false upstream), so
/// `Some(stored)` means the item reached the fill target.
pub(crate) fn set_item_energy(
    host: &mut dyn ServerHost,
    pos: [i32; 3],
    target: i32,
) -> Option<i32> {
    let level = host.level(host.dimension())?;
    if level.block(&*host, pos)?.id(&*host) != STATION {
        return None;
    }
    let entity = host.block_entity(level, pos)?;
    let mut stack = entity
        .item_slot(&*host, CHARGE_SLOT as u32)
        .ok()
        .flatten()?;
    if !is_station_item(&stack) {
        return None;
    }
    let wanted = fill_to_target(
        raw_charge(&stack),
        target,
        configured_capacity(),
        MAX_TRANSFER,
    );
    let stored = charge_stack(&mut stack, wanted);
    let _ = host.transaction(|host, tx| {
        Ok::<bool, std::convert::Infallible>(
            entity
                .set_item_slot(host, tx, CHARGE_SLOT as u32, Some(stack))
                .is_ok(),
        )
    });
    Some(stored)
}

/// `/charginggadgets held <amount>`: fill the station item in the acting player's main hand, the
/// harness's way to make a charged station item. The hand's stack is edited as a whole
/// (`ItemPlace::edit`, journaled in the transaction): the item capability's own exchange moves the
/// stack out and back, which a command source's hand does not carry through at this pin.
pub(crate) fn set_held_energy(host: &mut dyn ServerHost, player: u128, target: i32) -> Option<i32> {
    // The stack is rewritten through the player's own inventory slot: the same write a
    // component edit of a carried item takes, and the one the in-game check can observe.
    let held = host.player(player)?;
    let slot = u32::try_from(held.selected_slot(host)?).ok()?;
    let mut stack = held
        .inventory_slots(host)?
        .into_iter()
        .find(|(at, _)| *at == slot)
        .map(|(_, stack)| stack)?;
    if !is_station_item(&stack) {
        return None;
    }
    let stored = charge_stack(&mut stack, target.clamp(0, configured_capacity()));
    held.set_inventory_slot(host, slot, Some(stack)).ok()?;
    Some(stored)
}

/// `/charginggadgets advancement`: the acting player's progress on the
/// carried recipe-unlock advancement, read live through
/// `PlayerRef::advancements` (the save-format JSON the pin renders now, no
/// file flush needed) and parsed by the runtime helpers.
pub(crate) fn advancement_line(host: &mut dyn ServerHost, player: u128) -> String {
    let id = ADVANCEMENT_ID;
    let Some(player) = host.player(player) else {
        return format!("Advancement {id}: unavailable");
    };
    let Some(json) = player.advancements(&*host) else {
        return format!("Advancement {id}: unavailable");
    };
    if !json.contains(&format!("\"{id}\":")) {
        return format!("Advancement {id}: absent");
    }
    format!(
        "Advancement {id}: done={} has_the_recipe={} has_diamonds={}",
        advancement_done(&json, id),
        advancement_criterion_done(&json, id, "has_the_recipe"),
        advancement_criterion_done(&json, id, "has_diamonds"),
    )
}

/// `minecraft:custom_data` as a component a stack can be handed (`ItemStack::set`), so the
/// hand's stack is rewritten in place.
struct CustomDataComponent;

impl Component for CustomDataComponent {
    type Value = Tag;

    fn id(&self) -> &str {
        CUSTOM_DATA
    }

    fn decode(&self, value: &Tag) -> Option<Tag> {
        matches!(value, Tag::Compound(_)).then(|| value.clone())
    }

    fn encode(&self, value: Tag) -> Tag {
        value
    }
}

/// `charginggadgets:energy` as a component a stack can be handed
/// (`ItemStack::set`): the typed int the charge lives in since 0.2.11.
struct EnergyComponent;

impl Component for EnergyComponent {
    type Value = Tag;

    fn id(&self) -> &str {
        ENERGY_COMPONENT
    }

    fn decode(&self, value: &Tag) -> Option<Tag> {
        matches!(value, Tag::Int(_)).then(|| value.clone())
    }

    fn encode(&self, value: Tag) -> Tag {
        value
    }
}

/// The charge `stack` carries raw (no pool rule): the typed component when
/// present, else the legacy `custom_data.horizon_energy` for saves made
/// before the typed migration.
fn raw_charge(stack: &ItemStack) -> i32 {
    if let Some(patch) = stack.components()
        && let Some(Tag::Int(value)) = patch.as_nbt().get(&ENERGY_COMPONENT.into())
    {
        return (*value).max(0);
    }
    match custom_data_of(stack) {
        Some(data) => item_energy_of(&data),
        None => 0,
    }
}

/// Remove the legacy charge key from `stack`'s custom_data, if it has one:
/// the typed component is the only carrier after a write.
fn strip_legacy_charge(stack: &mut ItemStack) {
    if let Some(mut data) = custom_data_of(stack)
        && data.contains_key(&ITEM_ENERGY_KEY.into())
    {
        with_item_energy(&mut data, 0);
        let _ = stack.set(&CustomDataComponent, Tag::Compound(data));
    }
}

/// Set `stack`'s stored charge to `target` (never below what it holds), answering the charge it
/// carries afterwards. Writes the typed component only and strips the legacy key.
fn charge_stack(stack: &mut ItemStack, target: i32) -> i32 {
    let capacity = configured_capacity();
    let held = raw_charge(stack).clamp(0, capacity);
    let wanted = target.max(held).clamp(0, capacity);
    if wanted > 0 {
        let _ = stack.set(&EnergyComponent, Tag::Int(wanted));
    } else {
        stack.remove(&EnergyComponent);
    }
    strip_legacy_charge(stack);
    wanted
}

/// The station's behaviour: a block entity, ticked on the server, with a menu.
pub(crate) struct StationPart;

#[mod_api::horizon_part]
impl BlockPart for StationPart {
    /// A comparator beside the station reads its buffer: the station declares
    /// it has an analogue output. Answered from the block state alone, as the
    /// hook asks.
    fn has_analog_output(&self, level: &dyn LevelHost, event: &mut HasAnalogOutputEvent) {
        if level.state_block(event.state) == Some(STATION) {
            event.output = true;
        }
    }

    /// The comparator reading: the strength the station's tick last mirrored
    /// ([`publish_analog`]), the vanilla container formula over its energy
    /// and configured capacity. The game clamps the answer to 0..=15.
    fn analog_output(&self, level: &dyn LevelHost, event: &mut AnalogOutputEvent) {
        if level.state_block(event.state) == Some(STATION) {
            event.output = analog_at(
                event.dimension.key().id(),
                [event.pos.x, event.pos.y, event.pos.z],
            );
        }
    }
}

#[mod_api::horizon_part]
impl BlockEntityPart for StationPart {
    /// `EntityBlock.newBlockEntity`: an empty saved compound; the tick fills it.
    fn block_entity(
        &self,
        _level: LevelSide,
        _event: &mut BlockEntityEvent<'_>,
    ) -> Option<Compound> {
        Some(Compound::new())
    }

    /// `EntityBlock.getTicker`: it ticks. Never clear a value an earlier mod set.
    fn block_entity_ticks(&self, _host: &dyn Host, event: &mut BlockEntityTicksEvent<'_>) {
        event.ticks = true;
    }

    /// Automation inserts (hopper/dropper/loot/capability paths) into this
    /// station's slots, upstream `ChargerItemHandler.insertItem`'s per-slot
    /// rules: the fuel slot takes a bucket or a smelting fuel, the charge
    /// slot takes the station item (the one item this port's tick charges —
    /// upstream gates on the item-energy capability the station item does
    /// not answer there, recorded in deviation 4). The event carries no
    /// host, so the fuel read is host-free and partial (measured in game,
    /// run 49730590824: a plain coal stack's patch carries no cooking-fuel
    /// component, so presence-on-patch alone refuses real fuel): the fuel
    /// slot refuses the station item explicitly and accepts bucket or
    /// patch-fuel explicitly, everything else keeps the engine's answer
    /// (`None`) — a non-fuel item then sits inert in the fuel slot and the
    /// tick refuses it, where upstream's handler refuses it at the slot.
    /// Other slots keep the engine's answer (`None`).
    fn can_place_item(&self, event: &mut CanPlaceItemEvent<'_>) -> Option<bool> {
        let slot = event.slot as usize;
        if slot == SLOT_CHARGE {
            return Some(is_station_item(event.stack));
        }
        if slot != SLOT_FUEL {
            return None;
        }
        if is_station_item(event.stack) {
            return Some(false);
        }
        if is_bucket(event.stack) || is_fuel(event.stack) {
            return Some(true);
        }
        None
    }

    /// One server tick: burn (`tryBurn` + `burn` + `initBurn`), then charge the
    /// item in the charge slot, then the menu's data slots. The payload is left
    /// `Changed` only when something moved, so an idle station does not dirty
    /// its chunk every tick (the retired bundle marked it every tick).
    fn block_entity_tick(&self, host: &mut dyn ServerHost, event: &mut BlockEntityTickEvent<'_>) {
        let resized = event.entity.items.len() != SLOT_COUNT;
        if resized {
            event.entity.items.resize(SLOT_COUNT, None);
        }
        let mut saved = Tag::Compound(std::mem::take(&mut event.entity.nbt));
        let before = read(&saved);
        let mut station = before;
        {
            let mut fuel = SlotFuel {
                host: &*host,
                entity: &mut event.entity,
            };
            station.burn_tick(&mut fuel);
        }
        charge_slot(&mut station, &mut event.entity.items[CHARGE_SLOT]);
        write(&mut saved, &station);
        if let Tag::Compound(nbt) = saved {
            event.entity.nbt = nbt;
        }
        let data = station.data_slots().to_vec();
        let data_changed = event.entity.data != data;
        if data_changed {
            event.entity.data = data;
        }
        // Mirror the comparator strength and wake a neighbouring comparator
        // when it moved (the energy command's writes land here next tick).
        if let Some(level) = in_place_level(host) {
            publish_analog(host, level, event.pos, &station);
        }
        if !resized && !data_changed && station == before {
            *event.reply = BlockEntityTickReply::Unchanged;
        }
    }

    /// The station menu's layout.
    fn screen(&self, _host: &dyn Host, _event: &mut ScreenEvent<'_>) -> Option<Screen> {
        Some(menu())
    }

    /// The station menu's own background and bars (`native_screen_draw`,
    /// API 19), from the menu's data slots `[energy/32, capacity/32, counter,
    /// maxburn]`: the procedural panel, slot frames and bar troughs upstream's
    /// texture atlas draws, with the energy fill (70px at x+8) and burn fill
    /// (13px at x+66) at upstream's geometry and heights. An empty bar draws
    /// no fill pixels (upstream's 1px baseline line is omitted so empty reads
    /// empty). Numeric readouts are gone; the bars carry the values.
    fn screen_draw(&self, _host: &dyn ClientHost, event: &mut ScreenDrawEvent<'_>) {
        let energy = event.data.first().copied().unwrap_or(0) * 32;
        let capacity = event.data.get(1).copied().unwrap_or(0) * 32;
        let counter = event.data.get(2).copied().unwrap_or(0);
        let max_burn = event.data.get(3).copied().unwrap_or(0);
        let [x, y] = event.origin;
        let draw = &mut event.draw;
        draw.fill([x, y, 176.0, 166.0], GUI_PANEL);
        for slot_x in [64.0, 118.0] {
            draw.fill([x + slot_x, y + 42.0, 20.0, 20.0], GUI_SLOT_FRAME);
        }
        draw.fill([x + 8.0, y + 8.0, 16.0, 71.0], GUI_TROUGH);
        draw.fill([x + 66.0, y + 26.0, 14.0, 14.0], GUI_TROUGH);
        let energy_height = energy_bar_height(energy, capacity);
        if energy_height > 0 {
            let remaining = energy_height as f32;
            draw.fill(
                [x + 8.0, y + 78.0 - remaining, 16.0, remaining + 1.0],
                GUI_ENERGY,
            );
        }
        let burn_height = burn_bar_height(counter, max_burn);
        if burn_height > 0 {
            let remaining = burn_height as f32;
            draw.fill(
                [x + 66.0, y + 39.0 - remaining, 14.0, remaining + 1.0],
                GUI_BURN,
            );
        }
        // Upstream renderLabels: the block name at (55, 8) in dark gray,
        // clear of the energy bar; the inventory label above the grid.
        draw.text("Charging Station", [x + 55.0, y + 8.0], 0xFF40_4040, false);
        draw.text("Inventory", [x + 8.0, y + 74.0], 0xFF40_4040, false);
    }

    /// The energy-bar hover tooltip (`screen_tooltip`): over the bar's hit
    /// region (upstream `(7,25) x (7,80)` from the panel origin, as
    /// `ChargingStationScreen.render` tests the mouse) it pushes upstream's
    /// two lines — the energy line and the no-fuel or burn-time line — from
    /// the same data slots the bars draw from.
    fn screen_tooltip(&self, _host: &dyn ClientHost, event: &mut ScreenTooltipEvent<'_>) {
        let [x, y] = event.at;
        if !(x > 7.0 && x < 25.0 && y > 7.0 && y < 80.0) {
            return;
        }
        let energy = event.data.first().copied().unwrap_or(0) * 32;
        let capacity = event.data.get(1).copied().unwrap_or(0) * 32;
        let counter = event.data.get(2).copied().unwrap_or(0);
        let (line1, line2) = tooltip_lines(energy, capacity, counter);
        event.lines.push(line1);
        event.lines.push(line2);
    }
}

/// The station menu's per-slot insert rules (`RestrictedSlot.mayPlace`):
/// the fuel slot takes fuel (or a bucket) and the charge slot only the
/// station item, the one item answering the item-energy capability here.
/// Other menus and the player slots keep the engine's own answer.
pub(crate) struct StationMenuPart;

#[mod_api::horizon_part]
impl MenuPart for StationMenuPart {
    fn menu_slot_rules(&self, host: &dyn Host, event: &mut MenuSlotRulesEvent<'_>) {
        if event.menu != MENU {
            return;
        }
        if event.slot != SLOT_FUEL && event.slot != SLOT_CHARGE {
            return;
        }
        let stack = event.stack;
        // Fuel is read live from the answering host: its resolved burn time,
        // or the cooking_fuel component's presence where resolving is not
        // available (both reads measured working on the lent menu host).
        let item_id = stack.item().id(host);
        let is_fuel = burn_time(host, stack) > 0
            || ItemResource::of(stack)
                .value(host, &cooking_fuel())
                .is_some();
        event.may_place = slot_accepts(
            event.slot,
            is_fuel,
            item_id == "minecraft:bucket",
            is_station_item(stack),
        );
    }
}

/// The charge slot: `min(stored, 2,500)` FE into the item there, debited by what
/// it accepted. Nothing moves for a non-chargeable item, a full item or an empty
/// station.
///
/// The block entity is **out of the world during its own tick** (the hook's
/// own doc says so), so the item is read and rewritten here rather than through
/// `ItemPlace::BlockEntity`'s capability: the retired bundle's
/// `native_item_energy` worked on the stack for the same reason. Only this
/// mod's item carries a buffer, which is the same set API 307 answered for.
fn charge_slot(station: &mut Station, slot: &mut Option<ItemStack>) {
    if station.energy <= 0 {
        return;
    }
    let Some(stack) = slot.as_ref() else {
        return;
    };
    // Only the station item carries an energy buffer. Another item must not be charged: it would
    // have no capability to read the FE back from, so the station's buffer would simply drain
    // (the in-game check's G phase found a stone stack emptying it).
    if !is_station_item(stack) {
        return;
    }
    let moved = station.charge_step(Some(ItemBuffer {
        energy: stack_charge(stack),
        capacity: station.cap(),
        max_insert: MAX_TRANSFER,
    }));
    if moved <= 0 {
        return;
    }
    match charged(stack, moved) {
        Some((took, charged)) => {
            // The charge step already debited `moved`; hand back what the item
            // did not take so no FE is lost.
            station.energy += moved - took;
            *slot = Some(charged);
        }
        // Nothing could be written: the station keeps its FE.
        None => station.energy += moved,
    }
}

/// The charge pool `stack` carries: one component for the whole stack
/// (upstream's stack-wide energy), whatever its count.
fn stack_charge(stack: &ItemStack) -> i32 {
    stack_pool(stack.count(), raw_charge(stack))
}

/// `stack`'s `minecraft:custom_data`, if it has one.
fn custom_data_of(stack: &ItemStack) -> Option<Compound> {
    let patch = stack.components()?.as_nbt();
    match patch.get(&CUSTOM_DATA.into()) {
        Some(Tag::Compound(data)) => Some(data.clone()),
        _ => None,
    }
}

/// `stack` holding `amount` more FE in its one pool: what it took and the
/// stack it becomes (count preserved), or `None` when it can take nothing.
fn charged(stack: &ItemStack, amount: i32) -> Option<(i32, ItemStack)> {
    if stack.count() == 0 {
        return None;
    }
    let held = stack_pool(stack.count(), raw_charge(stack));
    let room = configured_capacity().saturating_sub(held).max(0);
    let took = amount.clamp(0, MAX_TRANSFER).min(room);
    if took == 0 {
        return None;
    }
    let mut charged = stack.clone();
    let mut patch = Compound::new();
    patch.insert(ENERGY_COMPONENT.into(), Tag::Int(held + took));
    // A legacy-keyed stack migrates on this write: the patch also rewrites
    // its custom_data without the legacy key.
    if let Some(mut data) = custom_data_of(&charged)
        && data.contains_key(&ITEM_ENERGY_KEY.into())
    {
        with_item_energy(&mut data, 0);
        patch.insert(CUSTOM_DATA.into(), Tag::Compound(data));
    }
    charged.apply_components(&patch).ok()?;
    Some((took, charged))
}

/// The fuel slot, as `ChargingStationTile.initBurn` reads it: the item's
/// smelting burn time and the shrink (or the crafting remainder) that takes it.
struct SlotFuel<'a, 'g> {
    host: &'a dyn ServerHost,
    entity: &'a mut mod_api::ModBlockEntityView<'g>,
}

impl FuelSlot for SlotFuel<'_, '_> {
    fn peek(&self) -> Option<u32> {
        let stack = self.entity.items.first()?.as_ref()?;
        (stack.count() > 0).then(|| burn_time(self.host, stack))
    }

    fn take(&mut self) {
        let Some(Some(stack)) = self.entity.items.first_mut() else {
            return;
        };
        let left = stack.clone().shrink(1);
        self.entity.items[FUEL_SLOT] = left.or_else(|| remaining(self.host, stack));
    }
}

/// The engine's fuel value (`minecraft:cooking_fuel.burn_time`), 0 if none.
fn burn_time(host: &dyn Host, stack: &ItemStack) -> u32 {
    host.item_burn_time(stack.item()).unwrap_or(0).max(0) as u32
}

/// `ItemStack.getCraftingRemainingItem`: the bucket a lava bucket leaves.
fn remaining(host: &dyn Host, stack: &ItemStack) -> Option<ItemStack> {
    host.item_crafting_remainder(stack)
}

/// The station item's behaviour: its charge line in the tooltip and the charge
/// it hands the block it is placed as.
pub(crate) struct StationItemPart;

#[mod_api::horizon_part]
impl ItemPart for StationItemPart {
    /// The item's tooltip (`native_tooltip`, API 12): upstream's
    /// `screen.charginggadgets.energy` line, drawn only when it holds a charge.
    fn tooltip(&self, host: &dyn ClientHost, event: &mut TooltipEvent<'_>) {
        let energy = item_energy(host, event.stack);
        if energy == 0 {
            return;
        }
        event.lines.push((
            Text::translate(
                "screen.charginggadgets.energy",
                vec![
                    Text::literal(energy.to_string()),
                    Text::literal(configured_capacity().to_string()),
                ],
            ),
            0xFF55FF55,
        ));
    }

    /// A charged station item fills the block it becomes
    /// (`ChargingStationItem.updateCustomBlockEntityTag`), API 14's
    /// `place_block` at the retired pin.
    fn on_block_placed_by(&self, host: &mut dyn ServerHost, event: &mut OnBlockPlacedByEvent<'_>) {
        let amount = item_energy(host, event.stack).clamp(0, configured_capacity());
        if amount == 0 {
            return;
        }
        let Some(level) = host.level(host.dimension()) else {
            return;
        };
        if level.block(&*host, event.pos).map(|block| block.id(&*host)) != Some(STATION.to_owned())
        {
            return;
        }
        let Some(entity) = host.block_entity(level, event.pos) else {
            return;
        };
        let mut patch = Compound::new();
        patch.insert(KEY_ENERGY.into(), Tag::Int(amount));
        let _ = entity.merge_data(host, patch);
    }
}

/// The charge the item `stack` keeps, 0 when it has none: its typed
/// `charginggadgets:energy` int, falling back to the legacy
/// `minecraft:custom_data.horizon_energy` for pre-migration saves.
fn item_energy(host: &dyn Host, stack: &ItemStack) -> i32 {
    match ItemResource::of(stack).value(host, &energy_component_id()) {
        Some(Tag::Int(value)) => value.max(0),
        _ => match ItemResource::of(stack).value(host, &custom_data()) {
            Some(Tag::Compound(data)) => item_energy_of(&data),
            _ => 0,
        },
    }
}

/// The command bodies' argument reader: the block position `/charginggadgets`
/// names.
pub(crate) fn block_pos(argument: Option<&mod_api::CommandArgumentValue>) -> Option<[i32; 3]> {
    match argument? {
        mod_api::CommandArgumentValue::BlockPos(pos) => Some(*pos),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_station_declares_two_slots_and_its_menu() {
        let container = container();
        assert_eq!(container.slots, SLOT_COUNT, "fuel and charge");
        assert_eq!(container.inputs, vec![FUEL_SLOT, CHARGE_SLOT]);
        assert_eq!(container.outputs, vec![FUEL_SLOT, CHARGE_SLOT]);
        assert_eq!(
            container.faces,
            std::array::from_fn(|_| vec![FUEL_SLOT, CHARGE_SLOT]),
            "automation reaches both slots from every face"
        );
        assert_eq!(container.menu.as_deref(), Some(MENU));
    }

    #[test]
    fn the_station_declares_an_insert_only_buffer() {
        let buffer = battery();
        assert_eq!(buffer.capacity, CAPACITY, "the config's chargerMaxPower");
        assert_eq!(
            buffer.max_insert, MAX_TRANSFER,
            "a whole buffer a call, as ChargerEnergyStorage's maxInOut"
        );
        assert_eq!(buffer.max_extract, 0, "nothing may drain it");
        assert_eq!(buffer.insert_faces, [true; 6]);
        assert_eq!(buffer.extract_faces, [false; 6]);
    }

    #[test]
    fn a_fresh_compound_is_an_empty_station() {
        assert_eq!(read(&Tag::Compound(Compound::new())), Station::new());
    }

    #[test]
    fn the_tick_s_state_reads_back_from_the_compound_it_wrote() {
        let mut saved = Tag::Compound(Compound::new());
        let state = Station {
            capacity: CAPACITY,
            energy: 20_000,
            counter: 12,
            max_burn: 32,
        };
        write(&mut saved, &state);
        assert_eq!(read(&saved), state);
        assert_eq!(
            saved.get(KEY_ENERGY),
            Some(&Tag::Int(20_000)),
            "the buffer is the int `energy` the energy capability reads"
        );
        assert_eq!(saved.get(KEY_COUNTER), Some(&Tag::Int(12)));
        assert_eq!(saved.get(KEY_MAX_BURN), Some(&Tag::Int(32)));
    }

    #[test]
    fn the_item_s_charge_is_the_zero_point_one_key() {
        let mut data = Compound::new();
        assert_eq!(item_energy_of(&data), 0, "an uncharged item reads empty");
        with_item_energy(&mut data, 999_000);
        assert_eq!(item_energy_of(&data), 999_000);
        assert_eq!(
            Tag::Compound(data.clone()).get(ITEM_ENERGY_KEY),
            Some(&Tag::Int(999_000)),
            "the retired bundle's `minecraft:custom_data.horizon_energy` int"
        );
        with_item_energy(&mut data, 0);
        assert_eq!(
            item_energy_of(&data),
            0,
            "an emptied item carries nothing, so it stacks with a new one"
        );
        assert!(
            Tag::Compound(data.clone()).get(ITEM_ENERGY_KEY).is_none(),
            "the key is removed, not written as 0"
        );
    }

    #[test]
    fn the_info_line_is_the_one_the_e2e_asserts() {
        let sight = Sight {
            capacity: CAPACITY,
            pos: [202, 101, 0],
            energy: 20_000,
            counter: 0,
            max_burn: 0,
            fuel: None,
            charge: Some(Charge {
                item: STATION.to_owned(),
                count: 1,
                buffer: Some((35_000, CAPACITY)),
            }),
        };
        assert_eq!(
            sight.line(527),
            "Charging Station at [202, 101, 0]: 20000/1000000 FE, burning 0/0 steps, fuel empty, \
             charge charginggadgets:charging_station x1 35000/1000000 FE, t=527"
        );
        let with_fuel = Sight {
            fuel: Some(("minecraft:coal".to_owned(), 3)),
            ..sight
        };
        assert!(
            with_fuel
                .line(1119)
                .starts_with("Charging Station at [202, 101, 0]: 20000/1000000 FE, burning 0/0 steps, fuel minecraft:coal x3, charge "),
            "a loaded fuel slot prints its item and count"
        );
    }

    #[test]
    fn a_broken_station_drop_carries_only_its_fe() {
        let patch = Tag::Compound(drop_patch(500_000));
        let Some(Tag::Compound(payload)) = patch.get(BLOCK_ENTITY_DATA) else {
            panic!("the drop carries no block_entity_data: {patch:?}");
        };
        let payload = Tag::Compound(payload.clone());
        assert_eq!(
            payload.get("id"),
            Some(&Tag::String(STATION_TYPE_ID.into())),
            "the payload names this station's block entity type"
        );
        assert_eq!(
            payload.get(KEY_ENERGY),
            Some(&Tag::Int(500_000)),
            "the payload carries exactly the stored FE"
        );
        assert!(
            payload.get(KEY_COUNTER).is_none() && payload.get(KEY_MAX_BURN).is_none(),
            "upstream carries only FE: no burn counter rides the drop (its fuel slot spilled)"
        );
        assert_eq!(
            patch.get(ENERGY_COMPONENT),
            Some(&Tag::Int(500_000)),
            "the typed charginggadgets:energy component carries the same FE for tooltip and placement"
        );
        assert!(
            patch.get(CUSTOM_DATA).is_none(),
            "the drop never writes the legacy custom_data charge key: {patch:?}"
        );
    }

    #[test]
    fn a_broken_station_drop_patch_clamps_and_empty_carries_nothing() {
        let over = Tag::Compound(drop_patch(CAPACITY + 500_000));
        let Some(Tag::Compound(payload)) = over.get(BLOCK_ENTITY_DATA) else {
            panic!("an over-capacity drop carries nothing: {over:?}");
        };
        assert_eq!(
            Tag::Compound(payload.clone()).get(KEY_ENERGY),
            Some(&Tag::Int(CAPACITY)),
            "carried FE clamps to the buffer capacity"
        );
        assert!(
            drop_patch(0).is_empty(),
            "an empty station's drop carries no components"
        );
        assert!(drop_patch(-5).is_empty(), "a negative read carries nothing");
    }

    #[test]
    fn the_menu_is_upstream_s_panel_with_its_two_slots() {
        let screen = menu();
        assert_eq!([screen.width, screen.height], [176.0, 166.0]);
        assert_eq!(
            screen.slots,
            vec![Some([65.0, 43.0]), Some([119.0, 43.0])],
            "ChargingStationContainer's fuel and charge slots"
        );
        assert_eq!([screen.inventory_x, screen.inventory_y], [8.0, 84.0]);
        assert!(
            screen.own_labels && screen.own_background,
            "the mod draws its own labels and procedural background"
        );
    }
}
