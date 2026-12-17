// Pure Charging Gadgets slice-1 arithmetic (standalone crate lib, injected as
// `crate::game::charginggadgets`). No game access lives here: the station's
// fuel burn, the FE a burn tick makes, the FE one charge tick moves into an
// item, and the four numbers the menu shows.
//
// Upstream (`ChargingStationTile.ticker`, read from Charging Gadgets 1.14.1)
// burns one `counter` step per server tick while the buffer has room for a
// whole burn tick, adds 625 FE per step, and loads `floor(burnTime / 50)`
// steps from one fuel item. It then charges the item in slot 1 with
// `min(stored, 2500)` FE through `Capabilities.Energy.ITEM` and keeps what the
// item accepted. `ChargerEnergyStorage` holds 1,000,000 FE (the config's
// `chargerMaxPower`), takes inserts of any size and gives nothing out.

/// `Config.GENERAL.chargerMaxPower`'s default: the station's FE buffer.
pub const CAPACITY: i32 = 1_000_000;
/// `ChargingStationTile.burn`: the FE one burning tick adds.
pub const FE_PER_BURN_TICK: i32 = 625;
/// `ChargingStationTile.chargeItem`: the most one tick moves into the item.
pub const CHARGE_PER_TICK: i32 = 2_500;
/// `ChargingStationTile.initBurn`: smelting ticks per burn step.
pub const SMELTING_TICKS_PER_BURN_STEP: u32 = 50;
/// `ChargerEnergyStorage.maxInOut`: the most one insert moves (a drain is
/// refused, `canExtract` is false upstream).
pub const MAX_TRANSFER: i32 = 1_000_000;

/// The server config file's default text (`Config.java`: `[general]`
/// `chargerMaxEnergy`, default 1,000,000): what `register_configs` writes to
/// `config/charginggadgets-server.toml` when the file is missing.
pub const DEFAULT_CONFIG_TEXT: &str = "[general]\nchargerMaxEnergy = 1000000\n";

/// The capacity a server config text carries: upstream's `chargerMaxEnergy`
/// (range 0..`Integer.MAX_VALUE`), or [`CAPACITY`] when the key is missing or
/// does not parse.
#[must_use]
pub fn parse_capacity(text: &str) -> i32 {
    for line in text.lines() {
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        if key.trim() != "chargerMaxEnergy" {
            continue;
        }
        let digits: String = value
            .trim()
            .chars()
            .take_while(|c| c.is_ascii_digit() || *c == '-')
            .collect();
        return digits
            .parse::<i64>()
            .map_or(CAPACITY, |n| n.clamp(0, i64::from(i32::MAX)) as i32);
    }
    CAPACITY
}

/// The fuel slot, as `ChargingStationTile.initBurn` reads it: the next item's
/// `getBurnTime(RecipeType.SMELTING)` without taking it, and the shrink (or
/// crafting remainder) that takes one.
pub trait FuelSlot {
    /// The next fuel item's smelting burn time in ticks, if the slot is not
    /// empty.
    fn peek(&self) -> Option<u32>;
    /// `ItemStack.shrink(1)`, or the crafting remainder in its place.
    fn take(&mut self);
}

/// What one tick of the burn did.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct BurnTick {
    /// FE added to the buffer (`0` or `FE_PER_BURN_TICK`).
    pub added: i32,
    /// Fuel items the tick took out of the slot.
    pub fuel_consumed: u32,
}

/// The item in the charge slot, as the engine's item-energy helpers answer it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ItemBuffer {
    /// What the item holds now (FE).
    pub energy: i32,
    /// Its buffer's size (FE).
    pub capacity: i32,
    /// The most one insert moves.
    pub max_insert: i32,
}

/// The station's saved state, under upstream's keys (`energy`, `counter`,
/// `maxburn`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Station {
    /// Stored FE.
    pub energy: i32,
    /// Burning steps left; upstream's `counter` is an int and can go negative
    /// for a fuel under 50 smelting ticks (see `burn_tick`).
    pub counter: i32,
    /// Steps the last loaded fuel item gave; upstream's `maxburn`.
    pub max_burn: i32,
    /// The buffer's size at read time: upstream reads `chargerMaxEnergy` when
    /// the tile is constructed, so a configured capacity binds the station
    /// (the saved compound carries no capacity of its own).
    pub capacity: i32,
}

impl Default for Station {
    fn default() -> Self {
        Self {
            energy: 0,
            counter: 0,
            max_burn: 0,
            capacity: CAPACITY,
        }
    }
}

impl Station {
    /// An empty station.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// The buffer size, clamped to the config's 0..MAX range.
    #[must_use]
    pub fn cap(&self) -> i32 {
        self.capacity.max(0)
    }

    /// The FE the buffer can still take.
    #[must_use]
    pub fn room(&self) -> i32 {
        self.cap().saturating_sub(self.energy).max(0)
    }

    /// `ChargingStationTile.tryBurn` + `burn` + `initBurn`, in one tick: add a
    /// burn step while the buffer has room for a whole one, spend a counter
    /// step, and load the next fuel item when the counter reaches zero (which
    /// upstream does inside the same `burn`, so two items back to back burn
    /// without a gap).
    pub fn burn_tick(&mut self, fuel: &mut impl FuelSlot) -> BurnTick {
        let mut tick = BurnTick::default();
        if self.room() < FE_PER_BURN_TICK {
            return tick;
        }
        if self.counter > 0 || self.load_fuel(fuel, &mut tick) {
            self.burn_step(fuel, &mut tick);
        }
        tick
    }

    /// `ChargingStationTile.burn`: one step of FE, one counter step, and the
    /// next item loaded when the counter runs out.
    fn burn_step(&mut self, fuel: &mut impl FuelSlot, tick: &mut BurnTick) {
        self.energy = (self.energy + FE_PER_BURN_TICK).min(self.cap());
        tick.added += FE_PER_BURN_TICK;
        self.counter -= 1;
        if self.counter == 0 {
            self.max_burn = 0;
            self.load_fuel(fuel, tick);
        }
    }

    /// `ChargingStationTile.initBurn`: take one fuel item whose smelting burn
    /// time is positive and turn it into `floor(burnTime / 50)` steps. An item
    /// with no burn time stays where it is, as upstream's `shrink` only runs
    /// inside the `burnTime > 0` branch.
    fn load_fuel(&mut self, fuel: &mut impl FuelSlot, tick: &mut BurnTick) -> bool {
        let Some(burn_time) = fuel.peek().filter(|burn| *burn > 0) else {
            return false;
        };
        fuel.take();
        tick.fuel_consumed += 1;
        self.counter = burn_steps(burn_time);
        self.max_burn = self.counter;
        true
    }

    /// `ChargingStationTile.chargeItem`: the FE that moves from the buffer into
    /// one item this tick, which the station pays. Nothing moves for an item
    /// without a buffer, a full item, or an empty station.
    pub fn charge_step(&mut self, item: Option<ItemBuffer>) -> i32 {
        let Some(item) = item else {
            return 0;
        };
        let room = item.capacity.saturating_sub(item.energy).max(0);
        let moved = self
            .energy
            .clamp(0, CHARGE_PER_TICK)
            .min(room)
            .min(item.max_insert)
            .max(0);
        self.energy -= moved;
        moved
    }

    /// The menu's four data slots, as upstream's `ContainerData` builds them:
    /// the buffer and its size in 32-FE units (so both fit a 16-bit network
    /// value), then the burning counter and the last fuel's step count.
    #[must_use]
    pub fn data_slots(&self) -> [i32; 4] {
        [
            self.energy / 32,
            self.cap() / 32,
            self.counter,
            self.max_burn,
        ]
    }
}

/// `initBurn`'s `counter = floor(burnTime) / 50`.
#[must_use]
pub fn burn_steps(burn_time: u32) -> i32 {
    i32::try_from(burn_time / SMELTING_TICKS_PER_BURN_STEP).unwrap_or(i32::MAX)
}

/// `Commands.LEVEL_GAMEMASTERS`: an operator may read a station anywhere.
pub const DIAGNOSTIC_PERMISSION: u8 = 2;

/// The server's block-interaction reach, rounded up (4.5 blocks standing, 5 in creative). A
/// readout within it is the ordinary interaction path: the distance the player could open
/// the station's menu from.
pub const INFO_REACH: f64 = 6.0;

/// The refusal `/charginggadgets info` answers a source without reach or permission.
pub const INFO_DENIED: &str =
    "charginggadgets info: too far away; stand within 6 blocks of the station or ask an operator";

/// Whether a source may read `/charginggadgets info`: an operator anywhere, everyone else
/// only where they could open the station themselves. An unreadable distance is not close.
#[must_use]
pub fn info_permitted(permission: Option<u8>, distance: Option<f64>) -> bool {
    match permission {
        // No player behind the source: the console (and a command block) may read anywhere,
        // as the vanilla data commands do.
        None => true,
        Some(level) if level >= DIAGNOSTIC_PERMISSION => true,
        Some(_) => distance.is_some_and(|distance| distance.is_finite() && distance <= INFO_REACH),
    }
}

/// Upstream's slot indices (`ChargingStationTile.Slots`): fuel first, charge second.
pub const SLOT_FUEL: usize = 0;
/// Upstream's slot indices (`ChargingStationTile.Slots`): fuel first, charge second.
pub const SLOT_CHARGE: usize = 1;

/// Whether the named station slot takes a stack, upstream's per-slot rules
/// (`ChargerItemHandler.insertItem` and `RestrictedSlot.mayPlace`): the fuel
/// slot takes a smelting fuel (or a bucket, which upstream always accepts),
/// the charge slot takes only an item answering the item-energy capability —
/// in this game's ports that is the station item itself. Slots outside the
/// station keep the engine's own answer. `is_fuel` is the caller's resolved
/// smelting-fuel answer (burn time or fuel component; the menu lent host
/// cannot resolve burn times, measured in game).
#[must_use]
pub fn slot_accepts(slot: usize, is_fuel: bool, is_bucket: bool, is_station_item: bool) -> bool {
    match slot {
        SLOT_FUEL => is_bucket || is_fuel,
        SLOT_CHARGE => is_station_item,
        _ => true,
    }
}

/// Whether the save-format advancements JSON (`PlayerRef::advancements` at
/// this pin: each started advancement's `criteria` dates and `done`) records
/// `criterion` of advancement `id` as obtained. Absent advancement or
/// criterion reads as not obtained.
#[must_use]
pub fn advancement_criterion_done(json: &str, id: &str, criterion: &str) -> bool {
    let Some(entry) = advancement_entry(json, id) else {
        return false;
    };
    json_value_is_string(entry, criterion)
}

/// Whether the save-format advancements JSON records advancement `id` done.
#[must_use]
pub fn advancement_done(json: &str, id: &str) -> bool {
    let Some(entry) = advancement_entry(json, id) else {
        return false;
    };
    json_value_is_true(entry, "done")
}

/// The `{...}` object saved for advancement `id` in the advancements JSON:
/// the entry's own brace-balanced slice, so a criterion or `done` belonging
/// to another advancement cannot be read as this one's.
fn advancement_entry<'a>(json: &'a str, id: &str) -> Option<&'a str> {
    let needle = format!("\"{id}\":");
    let mut i = json.find(&needle)? + needle.len();
    let bytes = json.as_bytes();
    while bytes.get(i).is_some_and(|b| b.is_ascii_whitespace()) {
        i += 1;
    }
    if bytes.get(i) != Some(&b'{') {
        return None;
    }
    let start = i;
    let mut depth = 0i32;
    let mut in_string = false;
    let mut escaped = false;
    while i < bytes.len() {
        let byte = bytes[i];
        if in_string {
            if escaped {
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else if byte == b'"' {
                in_string = false;
            }
        } else if byte == b'"' {
            in_string = true;
        } else if byte == b'{' {
            depth += 1;
        } else if byte == b'}' {
            depth -= 1;
            if depth == 0 {
                return Some(&json[start..=i]);
            }
        }
        i += 1;
    }
    None
}

/// Whether `object` (a JSON object slice) maps `key` to a string value: the
/// save format's criterion grant dates are strings.
fn json_value_is_string(object: &str, key: &str) -> bool {
    json_value_at(object, key).is_some_and(|at| object[at..].starts_with('"'))
}

/// Whether `object` maps `key` to the literal `true`.
fn json_value_is_true(object: &str, key: &str) -> bool {
    json_value_at(object, key).is_some_and(|at| object[at..].starts_with("true"))
}

/// The offset just past `"<key>":` (and any whitespace) in `object`, if the
/// key is present as an object key.
fn json_value_at(object: &str, key: &str) -> Option<usize> {
    let needle = format!("\"{key}\"");
    let mut at = object.find(&needle)? + needle.len();
    let bytes = object.as_bytes();
    while bytes.get(at).is_some_and(|b| b.is_ascii_whitespace()) {
        at += 1;
    }
    if bytes.get(at) != Some(&b':') {
        return None;
    }
    at += 1;
    while bytes.get(at).is_some_and(|b| b.is_ascii_whitespace()) {
        at += 1;
    }
    Some(at)
}

/// The charge a fill-to-`target` write stores in an item buffer: fill-only
/// (never drains below what it holds), clamped to the buffer capacity and to
/// one insert's maximum. This is the direct-write replacement for the old
/// capability `insert` amount computation.
#[must_use]
pub fn fill_to_target(held: i32, target: i32, capacity: i32, max_insert: i32) -> i32 {
    let held = held.clamp(0, capacity.max(0));
    if target <= held {
        return held;
    }
    let room = capacity.max(0) - held;
    held + (target - held).clamp(0, room).min(max_insert.max(0))
}

/// Upstream's energy bar height in GUI pixels (`ChargingStationScreen`
/// renderBg: `height = 70`).
pub const ENERGY_BAR_HEIGHT: i32 = 70;
/// Upstream's burn bar height in GUI pixels (`maxHeight = 13`).
pub const BURN_BAR_HEIGHT: i32 = 13;

/// The filled height of the energy bar: upstream's truncating
/// `energy * 70 / maxPower`, clamped to the bar.
#[must_use]
pub fn energy_bar_height(energy: i32, capacity: i32) -> i32 {
    if capacity <= 0 {
        return 0;
    }
    let filled = i64::from(energy) * i64::from(ENERGY_BAR_HEIGHT) / i64::from(capacity);
    filled.clamp(0, i64::from(ENERGY_BAR_HEIGHT)) as i32
}

/// The filled height of the burn bar: upstream's truncating
/// `counter * 13 / maxBurn`, clamped to the bar; no fuel loaded draws nothing.
#[must_use]
pub fn burn_bar_height(counter: i32, max_burn: i32) -> i32 {
    if max_burn <= 0 {
        return 0;
    }
    let filled = i64::from(counter) * i64::from(BURN_BAR_HEIGHT) / i64::from(max_burn);
    filled.clamp(0, i64::from(BURN_BAR_HEIGHT)) as i32
}

/// The signal a comparator beside the station reads: the vanilla container
/// formula (`EnergyHandler::comparator_signal` at this pin, NeoForge's
/// `getRedstoneSignalFromEnergyHandler`): 0 when empty (or the capacity is
/// 0), else `1 + floor(14 * amount / capacity)`, clamped so a full buffer
/// reads 15.
#[must_use]
pub fn comparator_signal(energy: i32, capacity: i32) -> i32 {
    if energy <= 0 || capacity <= 0 {
        return 0;
    }
    let amount = i64::from(energy).min(i64::from(capacity));
    (1 + 14 * amount / i64::from(capacity)) as i32
}

/// The charge pool a charge-slot stack carries: upstream keeps one energy
/// component for the whole stack, so any positive count reads the same pool
/// (never per-item), and an empty stack carries nothing.
#[must_use]
pub fn stack_pool(count: u32, stored: i32) -> i32 {
    if count == 0 { 0 } else { stored.max(0) }
}

/// Upstream's `MagicHelpers.withSuffix`: plain below 1000, else one decimal
/// at the largest 1000^(exp-1) suffix (k, M, G, T, P, E).
#[must_use]
pub fn with_suffix(count: i32) -> String {
    if count < 1000 {
        return count.to_string();
    }
    let mut divisor: i64 = 1000;
    let mut exp: usize = 1;
    while i64::from(count) / divisor >= 1000 {
        divisor *= 1000;
        exp += 1;
    }
    let tenths = (i64::from(count) * 10 + divisor / 2) / divisor;
    let suffix = "kMGTPE".as_bytes()[exp - 1] as char;
    format!("{}.{}{}", tenths / 10, tenths % 10, suffix)
}

/// Upstream's `MagicHelpers.ticksInSeconds`: ticks/20 to one decimal,
/// HALF_UP (the container's remaining value is counter steps, upstream's
/// own unit quirk preserved).
#[must_use]
pub fn ticks_in_seconds(ticks: i32) -> String {
    let tenths = ((i64::from(ticks.max(0)) + 1) / 2).max(0);
    format!("{}.{}", tenths / 10, tenths % 10)
}

/// The energy-bar hover tooltip's two lines, upstream's forms: the energy
/// line always, then the no-fuel line at counter 0 or the burn-time line.
#[must_use]
pub fn tooltip_lines(energy: i32, capacity: i32, counter: i32) -> (String, String) {
    let line1 = format!(
        "Energy: {}/{} FE",
        with_suffix(energy),
        with_suffix(capacity)
    );
    let line2 = if counter <= 0 {
        "Fuel source empty".to_owned()
    } else {
        format!("Burn time left: {}s", ticks_in_seconds(counter))
    };
    (line1, line2)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A fuel slot over a list of smelting burn times.
    struct FakeFuel {
        items: Vec<u32>,
    }

    impl FakeFuel {
        fn of(items: &[u32]) -> Self {
            Self {
                items: items.to_vec(),
            }
        }
    }

    impl FuelSlot for FakeFuel {
        fn peek(&self) -> Option<u32> {
            self.items.first().copied()
        }

        fn take(&mut self) {
            if !self.items.is_empty() {
                self.items.remove(0);
            }
        }
    }

    /// A discharged item with a 1,000,000 FE buffer and no per-call limit.
    fn buffer(energy: i32, capacity: i32, max_insert: i32) -> ItemBuffer {
        ItemBuffer {
            energy,
            capacity,
            max_insert,
        }
    }

    #[test]
    fn a_burn_tick_adds_625_fe_and_spends_one_step() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 0,
            counter: 32,
            max_burn: 32,
        };
        let mut fuel = FakeFuel::of(&[1600]);
        let tick = station.burn_tick(&mut fuel);
        assert_eq!(tick.added, FE_PER_BURN_TICK);
        assert_eq!(tick.fuel_consumed, 0);
        assert_eq!(station.energy, 625);
        assert_eq!(station.counter, 31);
        assert_eq!(station.max_burn, 32);
    }

    #[test]
    fn one_coal_is_32_steps_and_20000_fe() {
        let mut station = Station::new();
        let mut fuel = FakeFuel::of(&[1600, 1600]);
        let mut total = 0;
        for _ in 0..32 {
            total += station.burn_tick(&mut fuel).added;
        }
        assert_eq!(total, 20_000);
        assert_eq!(station.energy, 20_000);
        // The 32nd step loads the next coal in the same tick (upstream's
        // `initBurn` inside `burn`), so burning continues without a gap: both
        // coals are out of the slot and the next 32 steps are already loaded.
        assert_eq!(station.counter, 32);
        assert_eq!(station.max_burn, 32);
        assert!(fuel.items.is_empty());
    }

    #[test]
    fn a_loaded_item_burns_its_steps_and_then_stops() {
        let mut station = Station::new();
        let mut fuel = FakeFuel::of(&[1600]);
        station.burn_tick(&mut fuel);
        // The first tick loads the coal (32 steps) and spends one of them.
        assert!(fuel.items.is_empty());
        assert_eq!(station.counter, 31);
        assert_eq!(station.max_burn, 32);
        for _ in 0..31 {
            station.burn_tick(&mut fuel);
        }
        // One coal is exactly 32 steps: the next tick finds no fuel.
        assert_eq!(station.energy, 20_000);
        assert_eq!(station.counter, 0);
        assert_eq!(station.max_burn, 0);
        let tick = station.burn_tick(&mut fuel);
        assert_eq!(tick, BurnTick::default());
        assert_eq!(station.energy, 20_000);
    }

    #[test]
    fn a_buffer_without_room_for_a_whole_tick_does_not_burn() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: CAPACITY - 624,
            counter: 32,
            max_burn: 32,
        };
        let mut fuel = FakeFuel::of(&[1600]);
        let tick = station.burn_tick(&mut fuel);
        assert_eq!(tick, BurnTick::default());
        assert_eq!(station.energy, CAPACITY - 624);
        assert_eq!(station.counter, 32);
        assert_eq!(fuel.items.len(), 1);
    }

    #[test]
    fn a_full_buffer_never_takes_a_fuel_item() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: CAPACITY,
            counter: 0,
            max_burn: 0,
        };
        let mut fuel = FakeFuel::of(&[1600]);
        for _ in 0..40 {
            station.burn_tick(&mut fuel);
        }
        assert_eq!(station.energy, CAPACITY);
        assert_eq!(fuel.items.len(), 1);
        assert_eq!(station.counter, 0);
    }

    #[test]
    fn a_fuel_without_burn_time_is_not_taken() {
        let mut station = Station::new();
        let mut fuel = FakeFuel::of(&[0, 1600]);
        assert_eq!(station.burn_tick(&mut fuel), BurnTick::default());
        assert_eq!(fuel.items.len(), 2);
        assert_eq!(station.counter, 0);
    }

    #[test]
    fn a_fuel_under_fifty_smelting_ticks_burns_one_item_a_step() {
        // 49 / 50 rounds down to 0 steps, and upstream still shrinks the item:
        // the counter goes to -1 and the next tick loads another. Preserved,
        // not fixed (ARCHITECTURE.md: keep upstream's quirks, record them).
        let mut station = Station::new();
        let mut fuel = FakeFuel::of(&[49, 49]);
        assert_eq!(station.burn_tick(&mut fuel).fuel_consumed, 1);
        assert_eq!(station.energy, 625);
        assert_eq!(station.counter, -1);
        assert_eq!(station.burn_tick(&mut fuel).fuel_consumed, 1);
        assert_eq!(station.energy, 1250);
        assert!(fuel.items.is_empty());
    }

    #[test]
    fn a_charge_tick_moves_at_most_2500_fe() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 100_000,
            counter: 0,
            max_burn: 0,
        };
        let moved = station.charge_step(Some(buffer(0, 1_000_000, 1_000_000)));
        assert_eq!(moved, CHARGE_PER_TICK);
        assert_eq!(station.energy, 100_000 - CHARGE_PER_TICK);
    }

    #[test]
    fn a_charge_tick_stops_at_the_items_capacity() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: CAPACITY,
            counter: 0,
            max_burn: 0,
        };
        let moved = station.charge_step(Some(buffer(999_000, 1_000_000, 1_000_000)));
        assert_eq!(moved, 1_000);
        assert_eq!(station.energy, CAPACITY - 1_000);
        // A full item takes nothing more, and the station keeps its FE.
        assert_eq!(
            station.charge_step(Some(buffer(1_000_000, 1_000_000, 1_000_000))),
            0
        );
        assert_eq!(station.energy, CAPACITY - 1_000);
    }

    #[test]
    fn a_charge_tick_stops_at_the_stations_energy() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 3_000,
            counter: 0,
            max_burn: 0,
        };
        assert_eq!(
            station.charge_step(Some(buffer(0, 1_000_000, 1_000_000))),
            2_500
        );
        assert_eq!(station.energy, 500);
        assert_eq!(
            station.charge_step(Some(buffer(0, 1_000_000, 1_000_000))),
            500
        );
        assert_eq!(station.energy, 0);
        assert_eq!(
            station.charge_step(Some(buffer(0, 1_000_000, 1_000_000))),
            0
        );
    }

    #[test]
    fn the_items_own_limit_per_insert_caps_the_move() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 100_000,
            counter: 0,
            max_burn: 0,
        };
        assert_eq!(station.charge_step(Some(buffer(0, 1_000_000, 300))), 300);
        assert_eq!(station.energy, 100_000 - 300);
    }

    #[test]
    fn an_item_without_a_buffer_takes_nothing() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 5_000,
            counter: 0,
            max_burn: 0,
        };
        assert_eq!(station.charge_step(None), 0);
        assert_eq!(station.energy, 5_000);
    }

    #[test]
    fn an_item_holding_more_than_its_capacity_takes_nothing() {
        let mut station = Station {
            capacity: CAPACITY,
            energy: 5_000,
            counter: 0,
            max_burn: 0,
        };
        assert_eq!(station.charge_step(Some(buffer(900, 500, 500))), 0);
        assert_eq!(station.energy, 5_000);
    }

    #[test]
    fn the_menu_data_slots_are_thirty_fe_units() {
        let station = Station {
            capacity: CAPACITY,
            energy: 640,
            counter: 12,
            max_burn: 32,
        };
        assert_eq!(station.data_slots(), [20, 31_250, 12, 32]);
        assert_eq!(Station::new().data_slots(), [0, 31_250, 0, 0]);
    }

    #[test]
    fn burn_steps_round_the_smelting_time_down() {
        assert_eq!(burn_steps(1600), 32);
        assert_eq!(burn_steps(200), 4);
        assert_eq!(burn_steps(50), 1);
        assert_eq!(burn_steps(49), 0);
        assert_eq!(burn_steps(0), 0);
    }

    #[test]
    fn the_room_is_never_negative() {
        assert_eq!(Station::new().room(), CAPACITY);
        assert_eq!(
            Station {
                capacity: CAPACITY,
                energy: CAPACITY,
                ..Station::new()
            }
            .room(),
            0
        );
        assert_eq!(
            Station {
                capacity: CAPACITY,
                energy: CAPACITY + 1,
                ..Station::new()
            }
            .room(),
            0
        );
    }

    #[test]
    fn the_fuel_slot_takes_only_fuel_and_buckets() {
        // Coal is a smelting fuel; a lava bucket is fuel and a bucket; an
        // empty bucket is the explicit upstream exception (ChargerItemHandler
        // insertItem) even with no burn time.
        assert!(slot_accepts(SLOT_FUEL, true, false, false), "coal is fuel");
        assert!(slot_accepts(SLOT_FUEL, true, true, false), "lava bucket");
        assert!(slot_accepts(SLOT_FUEL, false, true, false), "empty bucket");
        assert!(
            !slot_accepts(SLOT_FUEL, false, false, false),
            "dirt is not fuel"
        );
        assert!(
            !slot_accepts(SLOT_FUEL, false, false, true),
            "a station item with no burn time is not fuel"
        );
    }

    #[test]
    fn the_charge_slot_takes_only_the_station_item() {
        assert!(
            slot_accepts(SLOT_CHARGE, false, false, true),
            "the station item answers the item-energy capability"
        );
        assert!(
            !slot_accepts(SLOT_CHARGE, false, false, false),
            "dirt answers no item-energy capability"
        );
        assert!(
            !slot_accepts(SLOT_CHARGE, true, false, false),
            "coal burns but cannot be charged"
        );
        assert!(
            !slot_accepts(SLOT_CHARGE, false, true, false),
            "a bucket cannot be charged"
        );
    }

    #[test]
    fn slots_outside_the_station_keep_the_engines_answer() {
        assert!(slot_accepts(2, false, false, false));
        assert!(slot_accepts(36, false, false, false));
    }

    #[test]
    fn the_energy_bar_fill_is_the_truncated_fraction_of_full() {
        assert_eq!(energy_bar_height(0, CAPACITY), 0, "empty draws nothing");
        assert_eq!(
            energy_bar_height(500_000, CAPACITY),
            35,
            "half full is half of 70px"
        );
        assert_eq!(energy_bar_height(CAPACITY, CAPACITY), 70, "full is 70px");
        assert_eq!(
            energy_bar_height(CAPACITY + 1, CAPACITY),
            70,
            "over capacity clamps to the bar"
        );
        assert_eq!(
            energy_bar_height(-5, CAPACITY),
            0,
            "negative clamps to empty"
        );
        assert_eq!(
            energy_bar_height(500_000, 0),
            0,
            "no capacity draws nothing"
        );
        assert_eq!(
            energy_bar_height(1, CAPACITY),
            0,
            "one FE truncates to zero pixels"
        );
    }

    #[test]
    fn the_burn_bar_fill_is_the_truncated_fraction_of_the_load() {
        assert_eq!(burn_bar_height(32, 32), 13, "a fresh load is full");
        assert_eq!(
            burn_bar_height(16, 32),
            6,
            "half a load truncates 16*13/32 to 6px"
        );
        assert_eq!(burn_bar_height(0, 32), 0, "spent draws nothing");
        assert_eq!(burn_bar_height(10, 0), 0, "no load draws nothing");
        assert_eq!(
            burn_bar_height(-1, 32),
            0,
            "negative counter clamps to empty"
        );
        assert_eq!(
            burn_bar_height(99, 32),
            13,
            "over the load clamps to the bar"
        );
    }

    #[test]
    fn a_stack_carries_one_pool_whatever_its_count() {
        assert_eq!(stack_pool(1, 5000), 5000, "one item pool");
        assert_eq!(
            stack_pool(2, 5000),
            5000,
            "two items share the one stack pool, not double"
        );
        assert_eq!(stack_pool(64, 5000), 5000, "a full stack still one pool");
        assert_eq!(stack_pool(0, 5000), 0, "an empty stack carries nothing");
        assert_eq!(stack_pool(2, -5), 0, "a negative read clamps to empty");
        assert_eq!(stack_pool(2, 0), 0);
    }

    #[test]
    fn tooltip_text_follows_upstreams_suffix_and_seconds_forms() {
        assert_eq!(with_suffix(0), "0");
        assert_eq!(with_suffix(999), "999");
        assert_eq!(with_suffix(1000), "1.0k");
        assert_eq!(with_suffix(500_000), "500.0k");
        assert_eq!(with_suffix(1_000_000), "1.0M");
        assert_eq!(with_suffix(1_500_000), "1.5M");
        assert_eq!(ticks_in_seconds(0), "0.0");
        assert_eq!(ticks_in_seconds(12), "0.6");
        assert_eq!(ticks_in_seconds(13), "0.7", "0.65 rounds half up");
        assert_eq!(ticks_in_seconds(20), "1.0");
        assert_eq!(ticks_in_seconds(25), "1.3", "1.25 rounds half up");
        assert_eq!(
            tooltip_lines(1_000_000, CAPACITY, 12),
            (
                "Energy: 1.0M/1.0M FE".to_owned(),
                "Burn time left: 0.6s".to_owned()
            )
        );
        assert_eq!(
            tooltip_lines(0, CAPACITY, 0),
            (
                "Energy: 0/1.0M FE".to_owned(),
                "Fuel source empty".to_owned()
            )
        );
        assert_eq!(
            tooltip_lines(500, CAPACITY, -1).1,
            "Fuel source empty",
            "a spent counter reads no fuel"
        );
    }

    /// The review finding: `/charginggadgets info` reports a station's slots and the charged
    /// item's energy, so it is not a remote probe. A source with reach (or an operator's
    /// permission) may read it; anyone else may not, and an unreadable distance is refused.
    #[test]
    fn the_station_readout_needs_reach_or_permission() {
        assert!(
            !info_permitted(Some(0), Some(INFO_REACH + 1.0)),
            "far, no op"
        );
        assert!(info_permitted(Some(0), Some(INFO_REACH)), "at reach");
        assert!(info_permitted(Some(0), Some(1.5)), "beside the station");
        assert!(info_permitted(None, Some(1000.0)), "the console");
        assert!(
            info_permitted(Some(DIAGNOSTIC_PERMISSION), Some(500.0)),
            "op"
        );
        assert!(!info_permitted(Some(0), None), "unreadable is refused");
        assert!(!info_permitted(Some(1), Some(f64::NAN)), "not a distance");
    }

    #[test]
    fn the_config_capacity_parses_upstreams_key_with_the_default_fallback() {
        assert_eq!(parse_capacity(DEFAULT_CONFIG_TEXT), CAPACITY, "the default");
        assert_eq!(
            parse_capacity("[general]\nchargerMaxEnergy = 500000\n"),
            500_000,
            "a configured capacity"
        );
        assert_eq!(parse_capacity("[general]\nchargerMaxEnergy = 0\n"), 0);
        assert_eq!(
            parse_capacity("chargerMaxEnergy = -5\n"),
            0,
            "below the range clamps to 0"
        );
        assert_eq!(
            parse_capacity("chargerMaxEnergy = 99999999999\n"),
            i32::MAX,
            "above the range clamps to Integer.MAX_VALUE"
        );
        assert_eq!(
            parse_capacity(""),
            CAPACITY,
            "missing key keeps the default"
        );
        assert_eq!(
            parse_capacity("chargerMaxEnergy = soon\n"),
            CAPACITY,
            "an unparsable value keeps the default"
        );
        assert_eq!(
            parse_capacity("other = 500000\n"),
            CAPACITY,
            "another key is not ours"
        );
    }

    #[test]
    fn the_comparator_reads_the_vanilla_container_formula() {
        assert_eq!(comparator_signal(0, CAPACITY), 0, "empty reads nothing");
        assert_eq!(comparator_signal(1, CAPACITY), 1, "one FE still reads 1");
        assert_eq!(
            comparator_signal(500_000, CAPACITY),
            8,
            "half full: 1 + floor(14 * 500000 / 1000000)"
        );
        assert_eq!(comparator_signal(CAPACITY, CAPACITY), 15, "full reads 15");
        assert_eq!(
            comparator_signal(CAPACITY + 1, CAPACITY),
            15,
            "over capacity clamps to full"
        );
        assert_eq!(comparator_signal(-5, CAPACITY), 0, "negative reads empty");
        assert_eq!(
            comparator_signal(500_000, 0),
            0,
            "a zero capacity reads nothing"
        );
    }

    #[test]
    fn advancement_progress_reads_the_save_format_json() {
        let json = r#"{"charginggadgets:recipes/redstone/charging_station":{"criteria":{"has_the_recipe":"2026-12-16 02:00:00 +0000"},"done":true},"minecraft:recipes/root":{"criteria":{},"done":false},"DataVersion":1}"#;
        assert!(
            advancement_criterion_done(
                json,
                "charginggadgets:recipes/redstone/charging_station",
                "has_the_recipe"
            ),
            "the granted criterion reads obtained"
        );
        assert!(
            !advancement_criterion_done(
                json,
                "charginggadgets:recipes/redstone/charging_station",
                "has_diamonds"
            ),
            "an ungranted criterion of the same advancement does not"
        );
        assert!(
            advancement_done(json, "charginggadgets:recipes/redstone/charging_station"),
            "the advancement reads done"
        );
        assert!(
            !advancement_done(json, "minecraft:recipes/root"),
            "an unfinished advancement does not read done"
        );
        assert!(
            !advancement_done(json, "charginggadgets:recipes/redstone/absent"),
            "an absent advancement does not read done"
        );
        let partial = r#"{"charginggadgets:recipes/redstone/charging_station":{"criteria":{"has_diamonds":"2026-12-16 02:00:00 +0000"},"done":false}}"#;
        assert!(
            advancement_criterion_done(
                partial,
                "charginggadgets:recipes/redstone/charging_station",
                "has_diamonds"
            ),
            "the diamond criterion reads obtained in a partial entry"
        );
        assert!(
            !advancement_done(partial, "charginggadgets:recipes/redstone/charging_station"),
            "a partial entry is not done"
        );
    }

    #[test]
    fn a_fill_to_target_only_fills_and_clamps() {
        assert_eq!(
            fill_to_target(0, 125_000, 500_000, MAX_TRANSFER),
            125_000,
            "an empty buffer fills to the target"
        );
        assert_eq!(
            fill_to_target(100_000, 50_000, 500_000, MAX_TRANSFER),
            100_000,
            "a lower target never drains"
        );
        assert_eq!(
            fill_to_target(0, 999_999, 500_000, MAX_TRANSFER),
            500_000,
            "the capacity clamps the fill"
        );
        assert_eq!(
            fill_to_target(0, 500_000, 500_000, 300),
            300,
            "one insert's maximum clamps the fill"
        );
        assert_eq!(
            fill_to_target(499_999, 500_000, 500_000, MAX_TRANSFER),
            500_000,
            "the last FE of room fills"
        );
    }

    #[test]
    fn a_station_at_a_configured_capacity_stops_there() {
        let mut station = Station {
            capacity: 1_250,
            energy: 0,
            counter: 0,
            max_burn: 0,
        };
        assert_eq!(station.room(), 1_250);
        assert_eq!(
            station.data_slots()[1],
            1_250 / 32,
            "menu slot 1 is capacity/32"
        );
        let mut fuel = FakeFuel::of(&[1600]);
        station.burn_tick(&mut fuel);
        assert_eq!(station.energy, 625, "one burn step");
        station.burn_tick(&mut fuel);
        assert_eq!(
            station.energy, 1_250,
            "the burn stops at the configured capacity"
        );
        station.burn_tick(&mut fuel);
        assert_eq!(station.energy, 1_250, "and stays there");
    }
}
