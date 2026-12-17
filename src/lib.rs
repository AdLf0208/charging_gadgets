//! Charging Gadgets for Horizon — slice 1, the Charging Station.
//!
//! One flat SDK package (mod API 0.2): the carried block, its item, models,
//! textures, lang, loot table, recipe, advancement and tags are the `assets/`
//! and `data/` here, and the behaviour is the one `impl Hooks` below. The rules
//! themselves live in [`runtime`], byte-identical to the retired `.hnmod`
//! bundle's `runtime.rs`; [`station`] is the glue.
//!
//! What the retired bundle expressed as twelve injected helpers is here three
//! shapes: the block's block entity, its tick and its screen are a **Part**
//! (`station::StationPart`, attached to the type declared for the block), its
//! two slots, its FE buffer, the station item's own buffer and its tooltip and
//! placement are **declarations** and a second Part on the item key, and the
//! command is the typed `register_commands`/`run_mod_command` pair. Its
//! embedded-content helper has no successor: one `.hmod` carries the content
//! and the code, which is what that helper existed to work around.
use mod_api::{
    self, BlockDropsEvent, Command, CommandArgumentValue, CommandSource, ComponentTypesEvent,
    ConfigKind, ConfigLoadingEvent, ConfigReloadingEvent, Flow, Hooks, HostSide, LevelHost,
    RegisterCommandsEvent, RegisterConfigsEvent, Registrar, RegistrationContext,
    RunModCommandEvent, ServerHost, Tag, Text,
};

use crate::runtime::INFO_DENIED;

mod station;

pub mod runtime;

#[derive(Default)]
struct Mod;

#[mod_api::horizon_mod]
impl Hooks for Mod {
    /// Declare the station: one block with a block entity, two slots and its
    /// menu, an insert-only FE buffer, and one item carrying its own charge.
    ///
    /// The retired bundle wrote the buffer into the `block_entity_energy` hook's
    /// shared output and had to leave a foreign block's entry alone; a
    /// declaration is keyed by the block, so that hazard cannot recur.
    fn register(&self, registrar: &mut dyn Registrar, context: &RegistrationContext) {
        let block = registrar.block_key(station::STATION);
        registrar.block_container(&block, station::container());
        registrar.block_energy(&block, station::battery());
        let kind = station::declare(registrar);
        if let Err(error) = registrar.block_entity_part(&kind, station::StationPart) {
            context.refuse(&error.to_string());
        }
        registrar.menu_part(station::MENU, station::StationMenuPart);
        let item = registrar.item_key(station::STATION);
        station::remember_item(item);
        station::remember_bucket(registrar.item_key("minecraft:bucket"));
        registrar.item_part(item, station::StationItemPart);
    }

    /// Register the typed charge component (`CGDataComponents.ENERGY`:
    /// `charginggadgets:energy`, a persistent int) before content loads.
    fn component_types(&self, _context: &RegistrationContext, event: &mut ComponentTypesEvent<'_>) {
        event.types.push(station::ENERGY_COMPONENT.to_owned());
    }

    /// The server config (`Config.java`: `[general] chargerMaxEnergy`,
    /// default 1,000,000): the game writes `charginggadgets-server.toml`
    /// beside the world's `serverconfig/` copy when it is missing and hands
    /// the text back at `config_loading`.
    fn register_configs(&self, _host: HostSide, event: &mut RegisterConfigsEvent<'_>) {
        event.configs.push(mod_api::Config::new(
            "charginggadgets",
            ConfigKind::Server,
            runtime::DEFAULT_CONFIG_TEXT,
        ));
    }

    fn config_loading(&self, _host: HostSide, event: &mut ConfigLoadingEvent<'_>) {
        if event.config.mod_id == "charginggadgets" {
            station::apply_config_text(&event.config.text);
        }
    }

    /// A saved config file changed on disk: adopt its new capacity live, as
    /// NeoForge's `ModConfigEvent.Reloading` does upstream.
    fn config_reloading(&self, _host: HostSide, event: &mut ConfigReloadingEvent<'_>) {
        if event.config.mod_id == "charginggadgets" {
            station::apply_config_text(&event.config.text);
        }
    }

    /// `BlockDropsEvent`: a broken station's own item carries its stored FE, so
    /// placing the drop puts the charge back (upstream's `getDrops` sets its
    /// `energy` component on the first station-item drop; here the FE rides as
    /// vanilla `minecraft:block_entity_data` plus the item's charge key, the
    /// same value through both). An empty station's drop carries nothing, and
    /// the burn counter never rides: its fuel slot spilled on removal.
    fn block_drops(&self, level: &dyn LevelHost, event: &mut BlockDropsEvent<'_>) -> Flow {
        if level.state_block(event.state) != Some(station::STATION) {
            return Flow::Continue;
        }
        let Some(entity) = event.block_entity else {
            return Flow::Continue;
        };
        let Some(saved) = level.block_entity_data(entity) else {
            return Flow::Continue;
        };
        let energy = station::read(&Tag::Compound(saved)).energy;
        if energy <= 0 {
            return Flow::Continue;
        }
        let Some(item) = station::station_item() else {
            return Flow::Continue;
        };
        let patch = station::drop_patch(energy);
        if let Some(drop) = event
            .drops
            .iter_mut()
            .find(|drop| drop.stack.item() == item)
        {
            let _ = drop.stack.apply_components(&patch);
        }
        Flow::Continue
    }

    /// `/charginggadgets info|energy|item|held`: the harness controls the
    /// in-game check uses. Upstream has none of its own (its config and GUI are
    /// the only controls); precedent `/powah info|set`, `/mininggadgets energy`.
    fn register_commands(&self, _host: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event
            .commands
            .push(Command::new("charginggadgets info <pos:block_pos>"));
        event.commands.push(Command::op(
            "charginggadgets energy <pos:block_pos> <amount:integer>",
            2,
        ));
        event.commands.push(Command::op(
            "charginggadgets item <pos:block_pos> <amount:integer>",
            2,
        ));
        event
            .commands
            .push(Command::op("charginggadgets held <amount:integer>", 2));
        event
            .commands
            .push(Command::new("charginggadgets advancement"));
        event.commands.push(Command::op(
            "charginggadgets insert <pos:block_pos> <amount:integer>",
            2,
        ));
    }

    /// The command bodies: the arguments are parsed and resolved by the
    /// server's dispatcher, so this only reads the station and answers.
    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        let literals: Vec<&str> = event.command.literals.iter().map(String::as_str).collect();
        let pos = station::block_pos(event.command.argument("pos"));
        let amount = match event.command.argument("amount") {
            Some(CommandArgumentValue::Integer(amount)) => Some(*amount),
            _ => None,
        };
        let line = match (literals.as_slice(), pos, amount) {
            (["charginggadgets", "info"], Some(pos), _) => {
                // The readout reports the station's slots and the charged item's energy, so
                // it is not a remote probe: its source needs reach or an operator's
                // permission (the review finding).
                let (permission, distance) = match event.source {
                    CommandSource::Player { player, .. } => {
                        let permission = player.permission_level(&*host);
                        let distance = player
                            .entity()
                            .distance_to_sqr(
                                &*host,
                                [f64::from(pos[0]), f64::from(pos[1]), f64::from(pos[2])],
                            )
                            .map(f64::sqrt);
                        (permission, distance)
                    }
                    _ => (None, None),
                };
                if !runtime::info_permitted(permission, distance) {
                    let _ = host.commands().feedback(Text::literal(INFO_DENIED));
                    return Flow::Cancel;
                }
                station::info_line(host, pos)
                    .unwrap_or_else(|| format!("{pos:?} is not a charging station."))
            }
            (["charginggadgets", "energy"], Some(pos), Some(amount)) => {
                let capacity = station::configured_capacity();
                let amount = amount.clamp(0, capacity);
                match station::set_energy(host, pos, amount) {
                    Some(after) => {
                        format!("Charging Station at {pos:?}: {after}/{capacity} FE.")
                    }
                    None => format!("{pos:?} is not a charging station."),
                }
            }
            (["charginggadgets", "item"], Some(pos), Some(amount)) => {
                let capacity = station::configured_capacity();
                let target = amount.clamp(0, capacity);
                match station::set_item_energy(host, pos, target) {
                    Some(energy) => format!(
                        "Charging Station at {pos:?}: the charge slot holds {energy}/{capacity} FE."
                    ),
                    None => format!("{pos:?} has no chargeable item in its charge slot."),
                }
            }
            (["charginggadgets", "held"], _, Some(amount)) => {
                let capacity = station::configured_capacity();
                let target = amount.clamp(0, capacity);
                let player = match event.source {
                    CommandSource::Player { player, .. } => Some(player.uuid()),
                    _ => None,
                };
                match player.and_then(|player| station::set_held_energy(host, player, target)) {
                    Some(energy) => {
                        format!("Charging Station held item: {energy}/{capacity} FE.")
                    }
                    None => "Hold a Charging Station item first.".to_owned(),
                }
            }
            (["charginggadgets", "insert"], Some(pos), Some(amount)) => {
                let capacity = station::configured_capacity();
                match station::insert_energy(host, pos, amount) {
                    Some(accepted) => {
                        format!("Charging Station at {pos:?}: inserted {accepted}/{capacity} FE.")
                    }
                    None => format!("{pos:?} is not a charging station."),
                }
            }
            (["charginggadgets", "advancement"], _, _) => {
                let player = match event.source {
                    CommandSource::Player { player, .. } => Some(player.uuid()),
                    _ => None,
                };
                match player.map(|player| station::advancement_line(host, player)) {
                    Some(line) => line,
                    None => format!("Advancement {}: unavailable", station::ADVANCEMENT_ID),
                }
            }
            _ => return Flow::Continue,
        };
        let _ = host.commands().feedback(Text::literal(line));
        Flow::Cancel
    }
}
