#!/usr/bin/env bash
# In-game check for Charging Gadgets slice 1: the charging station burns fuel
# into FE and fills the FE buffer of the item in its charge slot, on a real
# game, for the flat SDK package (`charginggadgets.hmod`).
#
# The package carries the block, its item and the data AND the Rust that runs
# it, so the game must be built against it by the launcher:
#
#   horizon-launcher native-build . --instance <instance> --trust-native-code
#
# and `GAME` must name that build's client. There is no `--dev-mod` leg: the
# package is compiled in, and a content half loaded beside it would be a second
# copy of the same block.
#
# Every mod command is typed with `ctl chat "/cmd"` so the command source is the
# player, which `/charginggadgets held` needs.
#
# The End, in the void at x=200 (away from the central island, its dragon egg
# and the ambient item entities of a generated level). Every station stands at
# x=202 on the stone floor, spaced 4 apart in z so a station never stands
# between the player and the next one's target face.
#
# Run:
#  A  an empty station placed from its item reads 0/1,000,000 FE;
#  B  a non-fuel item in the fuel slot makes no FE and is not used up;
#  C  an item in the charge slot of an empty station takes nothing;
#  D  a full buffer fills a 999,000 FE item to 1,000,000 and is debited exactly
#     1,000 (the item's capacity is the stop, not the 2,500 a tick);
#  E  one coal is 32 burn steps: exactly 20,000 FE;
#  E2 three coals beside a discharged item conserve their FE;
#  F  a fatter station charges a discharged item at 2,500 FE a tick: the item's
#     charge is exactly 2,500 x the ticks between the two reads, and the station
#     loses exactly what the item gained (FE is moved, never copied);
#  G  a non-chargeable item in the charge slot takes nothing;
#  H  a station item carrying a charge fills the block it is placed as
#     (upstream's `updateCustomBlockEntityTag`).
#
# Control leg (CONTROL=1, the default): the same registration checks on a
# launcher build WITHOUT this package — the block id must be unknown, the item
# must not arrive and `/charginggadgets` must not be a command, so the main
# run's station can only come from this package. Set PLAIN_GAME to that build's
# client; with PLAIN_GAME unset the leg is skipped with a note (CONTROL=0 does
# the same).
#
#  I  breaking a charged station in survival: its drop item carries the FE
#     (parsed from the Inventory data line), and placing that drop back
#     restores exactly that FE; a fresh item's station reads exactly 0 FE.
#
#  J  per-slot insert rules through the MENU path (offscreen launch, interact
#     opens the station menu, click-slot places): dirt into the charge slot is
#     refused (charge slot empty parsed, dirt unmoved), stone into the fuel
#     slot is refused, coal into the fuel slot is accepted and burns exactly
#     20,000 FE. The container-direct helper is not used here.
#
# SELFTEST=1 flips E's 20,000 assertion (it must FAIL), proving the scenario can
# fail. SELFTEST_BREAK=1 (or SELFTEST=1) flips I's 500,000 expectation to
# 499,375, so that run must FAIL at I naming the observed FE.
# SELFTEST_INSERT=1 (or SELFTEST=1) flips J's burned-buffer expectation to
# 19,375. SELFTEST_GUI=1 flips K's charged FE-fill expectation to zero pixels.
#  L  a two-item charge stack (seated by menu merge): the tick charges the
#     one stack pool at 2500 FE a tick until the station is drained, total
#     conserved; a two-stone stack takes nothing.
# SELFTEST_MULTI=1 flips L's moved-pool expectation.
#  N  the server config file: the game writes charginggadgets-server.toml
#     with chargerMaxEnergy = 1000000 (the default control reads 1000000);
#     rewriting it to 500000 is picked up by the config reload poll, and the
#     parsed info capacity, the /energy full-fill clamp and a coal burn all
#     stop at exactly 500000. SELFTEST_CONFIG=1 flips the expected capacity.
#  M  the energy-bar hover tooltip: scroll-at parks the cursor over the bar
#     on the frozen charged rig; tooltip box pixels present and the frame
#     read-opened (vision quotes both lines); empty station shows the
#     no-fuel form. SELFTEST_TOOLTIP=1 flips the charged expectation.
#  U  the carried recipe crafts in a real 3x3 crafting table (tools/
#     craft_check.py): one charging station from 4 iron ingots, 2 redstone,
#     2 lapis and 1 coal block through the four carried c: tags, every
#     ingredient consumed with an empty grid, and one non-member control per
#     tag key leaves the result empty. SELFTEST_RECIPE=1 (or SELFTEST=1)
#     flips the expected result count so the run must FAIL.
#  V  the carried ko_kr/pt_br lang files: the station menu's title is the
#     block's display name parsed span by span from the screen reply
#     (block.charginggadgets.charging_station). en_us reads "Charging
#     Station" (the differential), ko_kr reads its carried 충전소 and pt_br
#     its carried Estação de Carregamento; a locale falling back to en_us
#     fails the leg, and the title returns to English once en_us is set
#     again. SELFTEST_LANG=1 (or SELFTEST=1) flips the ko_kr expectation to
#     the English title so the run must FAIL.
# KEEP=1 keeps the scratch folder.
set -Eeuo pipefail
export LC_ALL=C
[ -z "${CG_DEBUG:-}" ] || set -x

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
CTL=${CTL:-$CLONE/ports/_shared/bin/horizon-7ec3f5b/horizon-ctl}   # pin-matched shared ctl (7ec3f5b re-cut)
GAME=${GAME:-}                       # a launcher build carrying this package
PLAIN_GAME=${PLAIN_GAME:-}           # a launcher build without it, for the control leg
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
SOCK=${SOCK:-/tmp/opencode/charginggadgets-e2e.sock}
SELFTEST=${SELFTEST:-0}
CONTROL=${CONTROL:-1}
KEEP=${KEEP:-0}
WORLD=ChargingGadgetsE2E
CONTROL_WORLD=ChargingGadgetsControl
# Where the arena stands: the End's void, far from the central island.
X0=200
SX=$((X0 + 2))
CAPACITY=1000000
CHARGE_PER_TICK=2500

command -v jq >/dev/null || { echo "missing jq (every assertion parses a ctl reply)" >&2; exit 1; }
[ -x "$CTL" ] || { echo "missing horizon-ctl: $CTL" >&2; exit 1; }
[ -n "$GAME" ] || {
    echo "set GAME to a launcher build carrying ports/charginggadgets:" >&2
    echo "  horizon-launcher native-build $PORT --instance <i> --trust-native-code" >&2
    exit 1
}
[ -x "$GAME" ] || { echo "missing horizon-client: $GAME" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }

SCRATCH=$(mktemp -d /tmp/opencode/charginggadgets-home.XXXXXX)
export HORIZON_HOME=$SCRATCH/game
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")" "$XDG_CONFIG_HOME"
rm -f "$SOCK"

ctl() { "$CTL" --socket "$SOCK" "$@"; }
say() { ctl chat "/$1" >/dev/null; }
fail() { echo "FAIL: $*" >&2; ctl logs --lines 60 >&2 || true; echo "FAIL: $*" >&2; exit 1; }
# The hosted workflow's inverted leg accepts only a failure that names the
# inversion it expected ("Inverted SELFTEST leg" in
# ports/_shared/github-actions/template-pipeline.yml): "(selftest, must fail)"
# for the generic SELFTEST=1 leg, "(selftest: must fail)" for a family flip.
# Only the flipped assertion's own fail call uses these; any other failure in a
# selftest run stays unmarked so the workflow retries it instead of accepting it.
flip_fail() { fail "$* (selftest: must fail)"; }
generic_fail() { fail "$* (selftest, must fail)"; }
on_error() { echo "FAIL: line $1: '$2' exited $?" >&2; ctl logs --lines 40 >&2 || true; echo "FAIL: line $1: '$2'" >&2; }
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

cleanup() {
    local status=$?
    ctl quit >/dev/null 2>&1 || true
    sleep 1
    if [ "$KEEP" = 1 ]; then
        echo "kept scratch: $SCRATCH" >&2
    else
        rm -rf "$SCRATCH" 2>/dev/null || true
    fi
    # Last line of every run: `check-e2e-logs.py` reads it as the verdict.
    echo "EXIT:$status"
}
trap cleanup EXIT

launch() { # launch GAME [WORLD]
    local game=$1 world=${2:-$WORLD}
    rm -f "$SOCK"
    cd "$SCRATCH"
    "$CTL" --socket "$SOCK" launch \
        --game "$game" --world "$world" --seed 20261105 --creative --offscreen \
        --wait --resources "$RES" >/dev/null
    ctl wait-ready 120
    ctl wait 40
}

block_name() { ctl block "$1" "$2" "$3" | jq -r '.name // .block // empty'; }

# The End's void at X0: a stone floor and clear air above it. The player is
# teleported first, so the chunks the fills touch are loaded. The floor is laid
# before any station is placed: a player standing over the void falls.
arena() {
    ctl command "execute in minecraft:the_end run tp @s $X0.5 104 0.5" >/dev/null
    local loaded=false
    for _ in $(seq 1 120); do
        ctl wait 5 >/dev/null
        if [ "$(ctl block "$X0" 100 0 | jq -r '.loaded // false')" = true ]; then
            loaded=true
            break
        fi
    done
    [ "$loaded" = true ] || fail "the End arena chunk never loaded"
    ctl command "execute in minecraft:the_end run fill $((X0 - 2)) 100 -14 $((X0 + 4)) 100 14 minecraft:stone" >/dev/null
    ctl wait 6 >/dev/null
    ctl command "execute in minecraft:the_end run fill $((X0 - 2)) 101 -14 $((X0 + 4)) 108 14 minecraft:air" >/dev/null
    ctl wait 6 >/dev/null
    ctl command "execute in minecraft:the_end run kill @e[type=!player]" >/dev/null
    ctl command "execute in minecraft:the_end run tp @s $X0.5 101 0.5" >/dev/null
    ctl wait 20
    [ "$(block_name "$X0" 100 0)" = "minecraft:stone" ] || fail "the arena floor is not stone"
    [ "$(block_name "$X0" 101 0)" = "minecraft:air" ] || fail "the arena air above the floor is not air"
}

# `/charginggadgets info X Y Z`: the line, then the parsed fields in STATION,
# ITEM, T, COUNTER, MAXBURN, FUEL, CHARGE, BUFFER.
info() { # info X Y Z
    say "charginggadgets info $1 $2 $3"
    ctl wait 12 >/dev/null
    INFO_LINE=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'Charging Station at' || true)
    [ -n "$INFO_LINE" ] || fail "no /charginggadgets info reply"
    eval "$(python3 "$PORT/tools/parse_info.py" "$INFO_LINE")"
    [ "${ok:-0}" = 1 ] || fail "the info line did not parse: $INFO_LINE"
    echo "  $INFO_LINE" >&2
}

expect_station() { # expect_station AMOUNT
    [ "$STATION" = "$1" ] || fail "the station holds $STATION FE, expected $1"
}
expect_item() { # expect_item AMOUNT
    [ "$ITEM" = "$1" ] || fail "the charge slot's item holds $ITEM FE, expected $1"
}

# Put one station item in the player's first hotbar slot and select it: `give`
# may fill a main-inventory slot that `select ITEM` cannot reach.
hold_station() {
    ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station 1" >/dev/null
    ctl wait 4 >/dev/null
    ctl select 1 >/dev/null
    ctl wait 2 >/dev/null
}

# Place a station at X Y Z from the held item, and check the block appeared.
# `ctl place` places against a neighbour's visible face, so the player stands two
# blocks west and aims at the top face of the floor under the target.
place_station() { # place_station X Y Z
    local x=$1 y=$2 z=$3
    ctl command "execute in minecraft:the_end run tp @s $((x - 2)).5 $y $z.5" >/dev/null
    ctl wait 6 >/dev/null
    hold_station
    local aim reply
    aim=$(ctl look-at-block "$x" $((y - 1)) "$z" up 2>&1) \
        || fail "cannot aim at the floor under $x,$y,$z: $aim"
    reply=$(ctl place "$x" "$y" "$z" --item charginggadgets:charging_station 2>&1) \
        || fail "ctl place at $x,$y,$z failed: $(tr -d '\n' <<<"$reply" | cut -c1-300)"
    ctl wait 6 >/dev/null
    local name
    name=$(block_name "$x" "$y" "$z")
    [ "$name" = "charginggadgets:charging_station" ] || fail "the station did not place at $x,$y,$z (got '$name')"
}

# `ctl container X Y Z ITEM COUNT`: the container path fills the block's
# `inputs` in order (fuel slot 0 first, then the charge slot 1), so an item goes
# to the charge slot only when the fuel slot already holds something else.
give_to() { # give_to X Y Z ITEM
    ctl container "$1" "$2" "$3" "$4" 1 >/dev/null
    ctl wait 6 >/dev/null
}

# The control: an unmodified game must not know the block, its item or the
# command, so the main run's station can only come from this package.
control_leg() {
    echo "== control: an unmodified game without this package =="
    launch "$PLAIN_GAME" "$CONTROL_WORLD"
    arena
    local before
    before=$(ctl inventory | jq -c '[.hotbar[], .main[] | select(.item == "charginggadgets:charging_station")] | length')
    ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station 1" >/dev/null || true
    ctl wait 4 >/dev/null
    local after
    after=$(ctl inventory | jq -c '[.hotbar[], .main[] | select(.item == "charginggadgets:charging_station")] | length')
    [ "$before" = 0 ] && [ "$after" = 0 ] \
        || fail "the control game has the station item ($before -> $after), so it did not come from this package"
    ctl command "execute in minecraft:the_end run setblock $SX 101 0 charginggadgets:charging_station" >/dev/null || true
    ctl wait 4 >/dev/null
    local name
    name=$(block_name "$SX" 101 0)
    [ "$name" = "minecraft:air" ] || fail "the control game holds $name, so the block id was known"
    say "charginggadgets info $SX 101 0"
    ctl wait 8 >/dev/null
    if ctl messages 8 | jq -r '.chat[]' | grep -q 'Charging Station at'; then
        fail "the control game answered /charginggadgets, so the command did not come from this package"
    fi
    echo "  without the package: no station item, the block stayed $name, no /charginggadgets"
    ctl quit >/dev/null 2>&1 || true
}

echo "== launch (The End arena, the package carries content + code) =="
if [ "$CONTROL" = 1 ]; then
    if [ -n "$PLAIN_GAME" ]; then
        control_leg
    else
        echo "  control leg skipped: set PLAIN_GAME to a launcher build without this package" >&2
    fi
fi
launch "$GAME"
arena

ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station 1" >/dev/null
ctl wait 4 >/dev/null
ctl inventory | jq -e '[.hotbar[], .main[] | select(.item == "charginggadgets:charging_station")] | length >= 1' >/dev/null \
    || fail "the station item did not register: $(ctl inventory | jq -c '{hotbar,main}')"

echo "== A: a station placed from its item is empty =="
place_station "$SX" 101 0
info "$SX" 101 0
expect_station 0
echo "  block $(block_name "$SX" 101 0), $STATION/$CAPACITY FE"

echo "== B: a non-fuel item in the fuel slot makes no FE and is kept =="
give_to "$SX" 101 0 minecraft:dirt
info "$SX" 101 0
[ "$FUEL" = "minecraft:dirt x1" ] || fail "the fuel slot holds $FUEL, expected one dirt"
ctl wait 40 >/dev/null
info "$SX" 101 0
expect_station 0
[ "$FUEL" = "minecraft:dirt x1" ] || fail "the dirt was used up: $FUEL"
echo "  still $STATION FE after 40 ticks, fuel $FUEL"

echo "== C: an item in the charge slot of an empty station takes nothing =="
give_to "$SX" 101 0 charginggadgets:charging_station
info "$SX" 101 0
[ "$BUFFER" = 1 ] || fail "the station item declares no item energy buffer: $CHARGE"
[ "$ITEM_NAME" = "charginggadgets:charging_station" ] || fail "the charge slot holds $ITEM_NAME"
ctl wait 40 >/dev/null
info "$SX" 101 0
expect_station 0
expect_item 0
echo "  the empty station gave nothing: item $ITEM FE"

echo "== D: a full buffer fills a 999,000 FE item to its cap, debited 1,000 =="
say "charginggadgets item $SX 101 0 999000"
ctl wait 12 >/dev/null
info "$SX" 101 0
expect_item 999000
say "charginggadgets energy $SX 101 0 $CAPACITY"
ctl wait 12 >/dev/null
ctl wait 4 >/dev/null
info "$SX" 101 0
expect_item $CAPACITY
expect_station $((CAPACITY - 1000))
ctl wait 20 >/dev/null
info "$SX" 101 0
expect_item $CAPACITY
expect_station $((CAPACITY - 1000))
echo "  the item stopped at $ITEM/$ITEM_CAP, the station at $STATION FE"

echo "== E: one coal is 32 burn steps, exactly 20,000 FE =="
place_station "$SX" 101 4
ctl container "$SX" 101 4 minecraft:coal 1 >/dev/null
ctl wait 40 >/dev/null
info "$SX" 101 4
if [ "$SELFTEST" = 1 ]; then
    echo "(selftest: asserting the station holds 19,375)"
    [ "$STATION" = 19375 ] || generic_fail "the station holds $STATION FE, expected 19375"
else
    expect_station 20000
fi
[ "$COUNTER" = 0 ] || fail "the coal's counter is $COUNTER, expected 0 after 40 ticks"
echo "  one coal: $STATION FE, counter $COUNTER/$MAXBURN"

echo "== E2: three coals beside a discharged item conserve their FE =="
# Three coals keep the fuel slot occupied while the charge item is inserted, so
# the item lands in slot 1 (an empty fuel slot would take it: the first coal is
# consumed as soon as the counter loads). Whatever the station does not hold is
# in the item: 3 coal x 32 steps x 625 FE = 60,000 FE, moved between the two.
place_station "$SX" 101 -4
ctl container "$SX" 101 -4 minecraft:coal 3 >/dev/null
ctl wait 6 >/dev/null
give_to "$SX" 101 -4 charginggadgets:charging_station
ctl wait 160 >/dev/null
info "$SX" 101 -4
[ "$ITEM_NAME" = "charginggadgets:charging_station" ] || fail "the charge slot holds $ITEM_NAME, expected the station item"
[ "$ITEM" -gt 0 ] || fail "the item took no charge while the station burned"
[ $((STATION + ITEM)) -eq 60000 ] \
    || fail "the station ($STATION FE) and the item ($ITEM FE) hold $((STATION + ITEM)) FE together, expected 60,000"
echo "  three coals: station $STATION FE + item $ITEM FE = $((STATION + ITEM)) FE"

echo "== F: 2,500 FE a tick, and the station loses exactly what the item gains =="
place_station "$SX" 101 8
give_to "$SX" 101 8 minecraft:dirt
give_to "$SX" 101 8 charginggadgets:charging_station
info "$SX" 101 8
[ "$BUFFER" = 1 ] || fail "the charge slot's item declares no buffer: $CHARGE"
[ "$ITEM" = 0 ] || fail "the discharged item reads $ITEM FE, expected 0"
say "charginggadgets energy $SX 101 8 $CAPACITY"
ctl wait 12 >/dev/null
info "$SX" 101 8
STATION_BEFORE=$STATION
ITEM_BEFORE=$ITEM
T_START=$T
ctl wait 60 >/dev/null
info "$SX" 101 8
TICKS=$((T - T_START))
[ "$TICKS" -gt 0 ] || fail "no ticks passed between the two reads"
GAIN=$((ITEM - ITEM_BEFORE))
SPENT=$((STATION_BEFORE - STATION))
[ "$GAIN" -gt 0 ] || fail "the item took nothing in $TICKS ticks"
[ "$GAIN" -eq $((CHARGE_PER_TICK * TICKS)) ] \
    || fail "the item took $GAIN FE in $TICKS ticks, expected $((CHARGE_PER_TICK * TICKS)) (2,500 a tick)"
[ "$SPENT" -eq "$GAIN" ] || fail "the station lost $SPENT FE but the item gained $GAIN"
echo "  $TICKS ticks: item $ITEM_BEFORE -> $ITEM (+$GAIN), station $STATION_BEFORE -> $STATION (-$SPENT)"

echo "== G: a non-chargeable item in the charge slot takes nothing =="
place_station "$SX" 101 -8
give_to "$SX" 101 -8 minecraft:dirt
give_to "$SX" 101 -8 minecraft:stone
say "charginggadgets energy $SX 101 -8 10000"
ctl wait 12 >/dev/null
info "$SX" 101 -8
[ "$BUFFER" = 0 ] || fail "a stone stack declared an item energy buffer: $CHARGE"
[ "$ITEM_NAME" = "minecraft:stone" ] || fail "the charge slot holds $ITEM_NAME, expected stone"
STATION_BEFORE=$STATION
[ "$STATION_BEFORE" = 10000 ] || fail "the harness did not set the station's FE (reads $STATION_BEFORE)"
ctl wait 40 >/dev/null
info "$SX" 101 -8
expect_station "$STATION_BEFORE"
echo "  a stone stack took nothing: the station still holds $STATION FE"

echo "== H: a charged station item fills the block it is placed as =="
hold_station
say "charginggadgets held 999000"
ctl wait 12 >/dev/null
HELD=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'held item' || true)
echo "  $HELD"
case "$HELD" in
    *"999000/1000000 FE"*) ;;
    *) fail "the held station item was not charged: $HELD" ;;
esac
ctl command "execute in minecraft:the_end run tp @s $X0.5 101 12.5" >/dev/null
ctl wait 6 >/dev/null
ctl look-at-block "$SX" 100 12 up >/dev/null
ctl wait 2 >/dev/null
ctl place "$SX" 101 12 --item charginggadgets:charging_station >/dev/null
ctl wait 6 >/dev/null
[ "$(block_name "$SX" 101 12)" = "charginggadgets:charging_station" ] \
    || fail "the charged station item did not place"
info "$SX" 101 12
expect_station 999000
echo "  the placed block took the item's $STATION FE (upstream's keep-on-place)"

echo "== I: breaking a charged station carries its FE on the drop =="
# Fresh-item control first (creative): a station from a fresh item reads exactly 0 FE.
place_station "$SX" 101 -12
info "$SX" 101 -12
expect_station 0
echo "  fresh control station at z=-12: $STATION FE (distinct from the carried drop below)"
# The main station is H's station at z=12 (in the arena floor's z range): set it to exactly 500000 FE.
say "charginggadgets energy $SX 101 12 500000"
ctl wait 12 >/dev/null
ENERGY_LINE=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 '500000/1000000 FE' || true)
[ -n "$ENERGY_LINE" ] || fail "the energy set reply did not contain 500000/1000000 FE: $ENERGY_LINE"
echo "  $ENERGY_LINE" >&2
info "$SX" 101 12
expect_station 500000
# Survival break with an iron pickaxe: loot drops only exist in survival.
ctl command "gamemode survival" >/dev/null
ctl wait 20 >/dev/null
ctl command "clear @s" >/dev/null
ctl wait 6 >/dev/null
ctl command "execute in minecraft:the_end run tp @s $((SX - 2)).5 101 12.5" >/dev/null
ctl wait 6 >/dev/null
ctl command "item replace entity @s hotbar.0 with minecraft:iron_pickaxe 1" >/dev/null
ctl wait 4 >/dev/null
ctl select 1 >/dev/null
ctl wait 2 >/dev/null
ctl break "$SX" 101 12 >/dev/null || fail "ctl break at $SX,101,20 failed"
ctl wait 10 >/dev/null
[ "$(block_name "$SX" 101 12)" = "minecraft:air" ] \
    || fail "the station at $SX,101,20 did not break (got '$(block_name "$SX" 101 12)')"
ctl collect 8 >/dev/null 2>&1 || true
ctl wait 10 >/dev/null
if ! ctl inventory | jq -e '[.hotbar[], .main[] | select(.item == "charginggadgets:charging_station")] | length >= 1' >/dev/null; then
    ctl command "execute in minecraft:the_end run tp @s $SX.5 101 12.5" >/dev/null
    ctl wait 20 >/dev/null
fi
ctl inventory | jq -e '[.hotbar[], .main[] | select(.item == "charginggadgets:charging_station")] | length >= 1' >/dev/null \
    || fail "the broken station's drop was not picked up: $(ctl inventory | jq -c '{hotbar,main}')"
# Parsed drop readback: the Inventory NBT line carries the item's components.
ctl command "data get entity @s Inventory" >/dev/null
ctl wait 6 >/dev/null
DROP_LINE=$(ctl messages 8 | jq -r '.chat[]' | grep -m1 'has the following entity data' || true)
[ -n "$DROP_LINE" ] || fail "no inventory data reply for the picked-up drop: $(ctl messages 8 | jq -c '.chat')"
echo "  $DROP_LINE" >&2
DROP_FLAT=$(tr -d ' ' <<<"$DROP_LINE")
case "$DROP_FLAT" in
    *'id:"charginggadgets:charging_station"'*) ;;
    *) fail "the drop line lacks the station item id: $DROP_LINE" ;;
esac
case "$DROP_FLAT" in
    *'minecraft:block_entity_data'*'energy:500000'*) ;;
    *) fail "the drop carries no block_entity_data energy:500000: $DROP_LINE" ;;
esac
case "$DROP_FLAT" in
    *'charginggadgets:energy":500000'*) ;;
    *) fail "the drop carries no typed charginggadgets:energy 500000: $DROP_LINE" ;;
esac
case "$DROP_FLAT" in
    *'horizon_energy'*) fail "the drop still carries the legacy horizon_energy key: $DROP_LINE" ;;
esac
echo "  drop readback: station item carrying block_entity_data energy:500000 and typed charginggadgets:energy 500000"
ctl command "gamemode creative" >/dev/null
ctl wait 10 >/dev/null
# Hold the carried drop itself (never a fresh item replace) and place it back.
if ! ctl inventory | jq -e '[.hotbar[] | select(.item == "charginggadgets:charging_station")] | length >= 1' >/dev/null; then
    SLOT=$(ctl inventory | jq -r '[.main[] | select(.item == "charginggadgets:charging_station")][0].slot // empty')
    [ -n "$SLOT" ] || fail "the carried drop is in no inventory slot: $(ctl inventory | jq -c '{hotbar,main}')"
    ctl command "item replace entity @s hotbar.8 with minecraft:air" >/dev/null
    ctl wait 4 >/dev/null
    ctl command "item replace entity @s hotbar.8 from entity @s container.$SLOT" >/dev/null
    ctl wait 6 >/dev/null
    ctl select 9 >/dev/null
    ctl wait 2 >/dev/null
fi
ctl inventory | jq -e '[.hotbar[] | select(.item == "charginggadgets:charging_station")] | length >= 1' >/dev/null \
    || fail "the carried drop did not reach the hotbar: $(ctl inventory | jq -c '{hotbar,main}')"
ctl command "execute in minecraft:the_end run tp @s $((SX - 2)).5 101 12.5" >/dev/null
ctl wait 6 >/dev/null
ctl select charginggadgets:charging_station >/dev/null 2>&1 || true
ctl wait 2 >/dev/null
ctl look-at-block "$SX" 100 12 up >/dev/null
ctl wait 2 >/dev/null
ctl place "$SX" 101 12 --item charginggadgets:charging_station >/dev/null
ctl wait 6 >/dev/null
[ "$(block_name "$SX" 101 12)" = "charginggadgets:charging_station" ] \
    || fail "the carried drop did not place back at $SX,101,20 (got '$(block_name "$SX" 101 12)')"
info "$SX" 101 12
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_BREAK:-0}" = 1 ]; then
    echo "(selftest-break: asserting the restored station holds 499375)"
    [ "$STATION" = 499375 ] || flip_fail "the restored station holds $STATION FE, expected 499375"
else
    expect_station 500000
fi
echo "  the re-placed station still holds $STATION FE (the drop carried it)"

echo "== J: the menu takes only fuel into fuel and only the station item into charge =="
# Leg I's fresh control station at z=-12 (buffer 0, slots empty) is the rig.
info "$SX" 101 -12
expect_station 0
[ "$FUEL" = "empty" ] && [ "$CHARGE" = "empty" ] \
    || fail "the J rig station is not empty: fuel=$FUEL charge=$CHARGE"

open_station_menu() { # x y z
    ctl command "execute in minecraft:the_end run tp @s $(($1 - 2)).5 $2 $3.5" >/dev/null
    ctl wait 6 >/dev/null
    ctl look-at-block "$1" "$2" "$3" up >/dev/null 2>&1 || true
    ctl wait 2 >/dev/null
    ctl interact "$1" "$2" "$3" >/dev/null || fail "the interact did not open the station menu"
    ctl wait-for screen container --timeout 10 >/dev/null \
        || fail "the station did not open a menu (screen=$(ctl state | jq -r '.screen // ""'))"
    echo "  menu screen slots: $(ctl screen | jq -c '[.slots[] | {slot, item, count}]')" >&2
    local n
    n=$(ctl screen | jq '[.slots[] | select(.slot >= 300)] | length')
    [ "$n" = 2 ] || fail "the station menu shows $n machine slots, expected 2: $(ctl screen | jq -c '.slots')"
    FUEL_SCREEN=$(ctl screen | jq -r '[.slots[] | select(.slot >= 300) | .slot] | sort | .[0]')
    CHARGE_SCREEN=$(ctl screen | jq -r '[.slots[] | select(.slot >= 300) | .slot] | sort | .[1]')
}

menu_pick_and_click() { # target-screen-slot item
    MENU_SRC=$(ctl screen | jq -r --arg i "$2" '[.slots[] | select(.slot < 300 and .item == $i) | .slot][0] // ""')
    [ -n "$MENU_SRC" ] || fail "$2 is not in the inventory screen: $(ctl screen | jq -c '.slots')"
    ctl click-slot "$MENU_SRC" >/dev/null || fail "cannot pick up $2 from slot $MENU_SRC"
    ctl wait 2 >/dev/null
    ctl click-slot "$1" >/dev/null || fail "cannot click $2 into slot $1"
    ctl wait 2 >/dev/null
}

menu_put_back() {
    ctl click-slot "$MENU_SRC" >/dev/null || true
    ctl wait 2 >/dev/null
    ctl close >/dev/null 2>&1 || true
    ctl wait 4 >/dev/null
}

inv_count() { ctl inventory | jq --arg i "$1" '[.hotbar[], .main[] | select(.item == $i)] | length'; }

# Dirt into the charge slot: refused; charge stays empty and the dirt unmoved.
ctl command "item replace entity @s hotbar.0 with minecraft:dirt 1" >/dev/null
ctl wait 4 >/dev/null
open_station_menu "$SX" 101 -12
menu_pick_and_click "$CHARGE_SCREEN" minecraft:dirt
menu_put_back
info "$SX" 101 -12
[ "$CHARGE" = "empty" ] || fail "dirt entered the charge slot through the menu: charge=$CHARGE"
expect_station 0
[ "$(inv_count minecraft:dirt)" = 1 ] \
    || fail "the dirt moved after the refused charge click: $(ctl inventory | jq -c '{hotbar,main}')"
echo "  dirt refused by the charge slot: charge empty, dirt unmoved, buffer $STATION FE"

# Stone into the fuel slot: refused (the differential against coal below).
ctl command "item replace entity @s hotbar.0 with minecraft:stone 1" >/dev/null
ctl wait 4 >/dev/null
open_station_menu "$SX" 101 -12
menu_pick_and_click "$FUEL_SCREEN" minecraft:stone
menu_put_back
info "$SX" 101 -12
[ "$FUEL" = "empty" ] || fail "stone entered the fuel slot through the menu: fuel=$FUEL"
expect_station 0
[ "$(inv_count minecraft:stone)" = 1 ] \
    || fail "the stone moved after the refused fuel click: $(ctl inventory | jq -c '{hotbar,main}')"
ctl wait 20 >/dev/null
info "$SX" 101 -12
expect_station 0
echo "  stone refused by the fuel slot: fuel empty, buffer still $STATION FE after 20 ticks"

# Bucket into the fuel slot: upstream's insertItem always accepts a bucket.
# (Also the discriminator for the coal leg below: the bucket clause is decided
# by item id alone, coal by its burn time.)
ctl command "item replace entity @s hotbar.0 with minecraft:bucket 1" >/dev/null
ctl wait 4 >/dev/null
open_station_menu "$SX" 101 -12
menu_pick_and_click "$FUEL_SCREEN" minecraft:bucket
[ "$(ctl screen | jq -r --argjson s "$FUEL_SCREEN" '.slots[] | select(.slot == $s) | .item // ""')" = "minecraft:bucket" ] \
    || fail "the bucket did not land in the fuel slot through the menu: $(ctl screen | jq -c '.slots')"
echo "  bucket accepted by the fuel slot through the menu"
ctl click-slot "$FUEL_SCREEN" >/dev/null
ctl wait 2 >/dev/null
ctl click-slot "$MENU_SRC" >/dev/null
ctl wait 2 >/dev/null
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
info "$SX" 101 -12
[ "$FUEL" = "empty" ] || fail "the bucket did not come back out of the fuel slot: fuel=$FUEL"
expect_station 0

# Coal into the fuel slot: accepted through the menu and burns exactly one coal.
ctl command "item replace entity @s hotbar.0 with minecraft:coal 1" >/dev/null
ctl wait 4 >/dev/null
open_station_menu "$SX" 101 -12
menu_pick_and_click "$FUEL_SCREEN" minecraft:coal
# A landed coal is consumed by the burn tick within a tick or two, so the
# fuel slot reads empty again; the carried stack being empty right after the
# click (and the exact 20,000 FE below) is the placement proof.
[ "$(ctl menu | jq -r '.carried.item // ""')" = "" ] \
    || fail "coal stayed on the cursor after the fuel click (refused): $(ctl menu | jq -c '.carried')"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
ctl wait 40 >/dev/null
info "$SX" 101 -12
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_INSERT:-0}" = 1 ]; then
    echo "(selftest-insert: asserting the burned buffer holds 19375)"
    [ "$STATION" = 19375 ] || flip_fail "the burned buffer holds $STATION FE, expected 19375"
else
    expect_station 20000
fi
[ "$FUEL" = "empty" ] || fail "the coal was not consumed burning: fuel=$FUEL"
echo "  coal accepted into the fuel slot through the menu and burned: buffer $STATION FE, fuel $FUEL"

echo "== K: the menu draws its background and bar fills =="
EV=$CLONE/ports/_shared/evidence/charginggadgets/guitexture
mkdir -p "$EV"
count_fills() { # count_fills PNG -> "FE BURN PANEL"
    python3 - "$1" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
w, h = im.size
fe = burn = panel = 0
px = im.load()
for yy in range(h):
    for xx in range(w):
        c = px[xx, yy]
        if c == (255, 0, 0):
            fe += 1
        elif c == (255, 182, 0):
            burn += 1
        elif c == (198, 198, 198):
            panel += 1
print(fe, burn, panel)
PY
}
# Rig the J station charged and burning, then freeze the counter by filling
# the buffer (a full buffer pauses the burn with steps remaining).
give_to "$SX" 101 -12 minecraft:coal
ctl wait 12 >/dev/null
say "charginggadgets energy $SX 101 -12 1000000"
ctl wait 12 >/dev/null
ctl wait 6 >/dev/null
info "$SX" 101 -12
expect_station 1000000
[ "$COUNTER" -gt 0 ] || fail "the K rig is not burning after the coal load: counter=$COUNTER"
[ "$MAXBURN" = 32 ] || fail "the K rig maxburn is $MAXBURN, expected 32"
K_COUNTER=$COUNTER
echo "  charged+burning rig parsed exact: FE=$STATION counter=$COUNTER/$MAXBURN"
open_station_menu "$SX" 101 -12
ctl wait 20 >/dev/null
ctl screenshot "$EV/gui-charged.png" >/dev/null || fail "charged screenshot failed"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
info "$SX" 101 -12
expect_station 1000000
[ "$COUNTER" = "$K_COUNTER" ] || fail "the counter moved while full: $K_COUNTER -> $COUNTER"
read FE_PX BURN_PX PANEL_PX <<<"$(count_fills "$EV/gui-charged.png")"
echo "  charged shot pixels: FE red=$FE_PX burn amber=$BURN_PX panel grey=$PANEL_PX (FE=$STATION counter=$K_COUNTER/$MAXBURN)"
[ "$PANEL_PX" -gt 0 ] || fail "charged shot has no panel background pixels"
if [ "${SELFTEST_GUI:-0}" = 1 ]; then
    echo "(selftest-gui: asserting the charged FE fill is absent)"
    [ "$FE_PX" = 0 ] || flip_fail "selftest-gui: charged FE fill pixels $FE_PX, expected 0"
else
    [ "$FE_PX" -gt 0 ] || fail "charged shot has no FE fill pixels (counter=$K_COUNTER)"
    [ "$BURN_PX" -gt 0 ] || fail "charged shot has no burn fill pixels (counter=$K_COUNTER)"
fi
# Empty differential: the E2 station (0 FE, spent counter) fills absent.
info "$SX" 101 -4
expect_station 0
[ "$COUNTER" = 0 ] || fail "the empty differential is burning: counter=$COUNTER"
open_station_menu "$SX" 101 -4
ctl wait 20 >/dev/null
ctl screenshot "$EV/gui-empty.png" >/dev/null || fail "empty screenshot failed"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
read FE_PX BURN_PX PANEL_PX <<<"$(count_fills "$EV/gui-empty.png")"
echo "  empty shot pixels: FE red=$FE_PX burn amber=$BURN_PX panel grey=$PANEL_PX"
[ "$FE_PX" = 0 ] || fail "empty shot shows FE fill pixels: $FE_PX"
[ "$BURN_PX" = 0 ] || fail "empty shot shows burn fill pixels: $BURN_PX"
[ "$PANEL_PX" -gt 0 ] || fail "empty shot has no panel background pixels"
echo "== L: a two-item charge stack charges as one pool =="
place_station "$SX" 101 13
# Two single station items in two hotbar slots: a left-click pickup carries a
# whole count-2 stack at once, so the merge is seated one item at a time.
ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station 1" >/dev/null
ctl wait 4 >/dev/null
ctl command "item replace entity @s hotbar.1 with charginggadgets:charging_station 1" >/dev/null
ctl wait 4 >/dev/null
open_station_menu "$SX" 101 13
menu_pick_and_click "$CHARGE_SCREEN" charginggadgets:charging_station
menu_pick_and_click "$CHARGE_SCREEN" charginggadgets:charging_station
[ "$(ctl screen | jq -r --argjson s "$CHARGE_SCREEN" '.slots[] | select(.slot == $s) | .count // 0')" = 2 ] \
    || fail "the charge slot is not a two-item stack after the menu merges: $(ctl screen | jq -c '.slots')"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
say "charginggadgets energy $SX 101 13 10000"
ctl wait 12 >/dev/null
info "$SX" 101 13
case "$CHARGE" in
    *"x2"*) ;;
    *) fail "the charge slot is not a two-item stack in the info line: charge=$CHARGE" ;;
esac
# Four ticks at 2500 FE drain the 10000 buffer into the one stack pool; the
# reads below run at least 12 ticks after the set, when the move is complete
# and stable (no fuel in slot 0, so nothing burns).
[ $((STATION + ITEM)) -eq 10000 ] \
    || fail "the two-item move did not conserve: station $STATION + pool $ITEM != 10000 (charge=$CHARGE)"
if [ "${SELFTEST_MULTI:-0}" = 1 ]; then
    echo "(selftest-multi: asserting the pool holds 9375)"
    [ "$ITEM" = 9375 ] || flip_fail "the pool holds $ITEM FE, expected 9375"
else
    expect_item 10000
    expect_station 0
fi
echo "  two-item stack charged as one pool: station $STATION FE + pool $ITEM FE = $((STATION + ITEM)) FE conserved (charge=$CHARGE)"

echo "== L2: a two-stone charge stack takes nothing =="
place_station "$SX" 101 -13
# Seating only (the gated proof above is the menu path): every insertion path
# now refuses a second stone at charge (insert rules), so the differential
# stack is written straight into the block container slot 1.
ctl command "execute in minecraft:the_end run item replace block $SX 101 -13 container.1 with minecraft:stone 2" >/dev/null
ctl wait 6 >/dev/null
info "$SX" 101 -13
case "$CHARGE" in
    "minecraft:stone x2 no buffer") ;;
    *) fail "the charge slot is not a two-stone stack after seating: charge=$CHARGE" ;;
esac
say "charginggadgets energy $SX 101 -13 10000"
ctl wait 12 >/dev/null
ctl wait 40 >/dev/null
info "$SX" 101 -13
expect_station 10000
[ "$BUFFER" = 0 ] || fail "the stone stack declared a buffer: charge=$CHARGE"
case "$CHARGE" in
    "minecraft:stone x2 no buffer") ;;
    *) fail "the charge slot is not the two-stone stack: charge=$CHARGE" ;;
esac
echo "  two-stone stack took nothing: station still holds $STATION FE (charge=$CHARGE)"

echo "== M: the energy-bar hover tooltip =="
tooltip_dark() { # tooltip_dark PNG GOX GOY GW GH -> dark tooltip-box pixels right of the bar
    python3 - "$1" "$2" "$3" "$4" "$5" <<'PY'
import sys
from PIL import Image
path, gox, goy, gw, gh = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
im = Image.open(path).convert("RGB")
w, h = im.size
scale = w / gw if gw else 1.0
x0, x1 = int((gox + 26) * scale), int((gox + 240) * scale)
y0, y1 = int((goy + 30) * scale), int((goy + 100) * scale)
px = im.load()
dark = 0
for yy in range(max(y0, 0), min(y1, h)):
    for xx in range(max(x0, 0), min(x1, w)):
        r, g, b = px[xx, yy]
        if r < 90 and g < 90 and b < 90:
            dark += 1
print(dark)
PY
}
panel_origin() {
    local ui
    ui=$(ctl ui)
    GW=$(jq -r '.gui_size[0] | floor' <<<"$ui")
    GH=$(jq -r '.gui_size[1] | floor' <<<"$ui")
    [ -n "$GW" ] && [ "$GW" != "null" ] || fail "no GUI size to place the hover: $ui"
    GOX=$(( (GW - 176) / 2 ))
    GOY=$(( (GH - 166) / 2 ))
    echo "  panel origin GUI $GOX,$GOY (window $GW x $GH)" >&2
}
# K's frozen rig at z=-12: full buffer pauses the burn with steps remaining.
info "$SX" 101 -12
expect_station 1000000
[ "$COUNTER" -gt 0 ] || fail "the M rig is not burning: counter=$COUNTER"
M_COUNTER=$COUNTER
echo "  charged rig parsed exact before hover: FE=$STATION counter=$COUNTER/$MAXBURN"
open_station_menu "$SX" 101 -12
panel_origin
HOVER_REPLY=$(ctl scroll-at $((GOX + 16)) $((GOY + 40)) 0 2>&1) || fail "hover scroll-at failed: $HOVER_REPLY"
case "$HOVER_REPLY" in
    *'"ok":true'*) ;;
    *) fail "hover reply is not ok: $HOVER_REPLY" ;;
esac
echo "  hover reply: $HOVER_REPLY at GUI $((GOX + 16)),$((GOY + 40))" >&2
ctl wait 20 >/dev/null
ctl screenshot "$EV/gui-tooltip-charged.png" >/dev/null || fail "charged tooltip screenshot failed"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
info "$SX" 101 -12
expect_station 1000000
[ "$COUNTER" = "$M_COUNTER" ] || fail "the counter moved under the full buffer: $M_COUNTER -> $COUNTER"
TIP_DARK=$(tooltip_dark "$EV/gui-tooltip-charged.png" "$GOX" "$GOY" "$GW" "$GH")
echo "  charged tooltip dark pixels right of bar: $TIP_DARK (FE=$STATION counter=$M_COUNTER/$MAXBURN)"
if [ "${SELFTEST_TOOLTIP:-0}" = 1 ]; then
    echo "(selftest-tooltip: asserting the charged tooltip box is absent)"
    [ "$TIP_DARK" = 0 ] || flip_fail "selftest-tooltip: charged tooltip pixels $TIP_DARK, expected 0"
else
    [ "$TIP_DARK" -gt 0 ] || fail "charged hover shows no tooltip box pixels"
fi
# Empty differential: the E2 station (0 FE, spent counter) shows the no-fuel form.
info "$SX" 101 -4
expect_station 0
[ "$COUNTER" = 0 ] || fail "the empty differential is burning: counter=$COUNTER"
open_station_menu "$SX" 101 -4
panel_origin
ctl scroll-at $((GOX + 16)) $((GOY + 40)) 0 >/dev/null || fail "empty hover scroll-at failed"
ctl wait 20 >/dev/null
ctl screenshot "$EV/gui-tooltip-empty.png" >/dev/null || fail "empty tooltip screenshot failed"
ctl close >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
TIP_DARK=$(tooltip_dark "$EV/gui-tooltip-empty.png" "$GOX" "$GOY" "$GW" "$GH")
echo "  empty tooltip dark pixels right of bar: $TIP_DARK (no-fuel form, vision distinguishes the text)"
[ "$TIP_DARK" -gt 0 ] || fail "empty hover shows no tooltip box pixels"

echo "== O: a comparator beside the station reads its fill =="
# The energy-handler redstone convention at this pin (vanilla container
# formula): 0 empty, 1 + floor(14 * amount / capacity) between, 15 full.
# At this pin a comparator has no block entity (`data get block` cannot read
# it), so its output is measured where the game uses it: a redstone wire in
# front of the comparator carries exactly the comparator's signal as its
# `power` (the powah slice-14 rig). The rig station is leg I's at z=12, set
# to exactly 500000 FE there and untouched since.
block_prop() { # block_prop X Y Z NAME
    ctl block "$1" "$2" "$3" | jq -r --arg s "$4" '
        ((.state // "") | [scan("([a-z_]+)=([a-z0-9_]+)")] | map({key: .[0], value: .[1]}) | from_entries | .[$s]) // ""'
}
cmp_rig() { # cmp_rig X Y Z: comparator on the station's north face (facing south) + wire + nudge
    ctl command "setblock $1 $2 $(($3 - 1)) minecraft:comparator[facing=south]" >/dev/null
    ctl command "setblock $1 $2 $(($3 - 2)) minecraft:redstone_wire" >/dev/null
    ctl wait 3 >/dev/null
    ctl command "setblock $1 $(($2 + 1)) $(($3 - 1)) minecraft:redstone_block" >/dev/null
    ctl wait 3 >/dev/null
    ctl command "setblock $1 $(($2 + 1)) $(($3 - 1)) minecraft:air" >/dev/null
    ctl wait 10 >/dev/null
    [ "$(ctl block "$1" "$2" "$(($3 - 1))" | jq -r '.name // .block // empty')" = "minecraft:comparator" ] \
        || fail "the comparator did not place at $1,$2,$(($3 - 1))"
    [ "$(ctl block "$1" "$2" "$(($3 - 2))" | jq -r '.name // .block // empty')" = "minecraft:redstone_wire" ] \
        || fail "the wire did not stay in front of the comparator at $1,$2,$(($3 - 2))"
}
cmp_signal() { block_prop "$SX" 101 10 power; }       # the wire at z=10, in front of the comparator at z=11
cmp_powered() { block_prop "$SX" 101 11 powered; }    # the comparator at z=11
info "$SX" 101 12
expect_station 500000
[ "$CAPACITY" = 1000000 ] || fail "the O rig capacity reads $CAPACITY, expected the 1000000 default before leg N"
cmp_rig "$SX" 101 12
CMP_SIG=$(cmp_signal)
CMP_POW=$(cmp_powered)
echo "  comparator at z=11 beside the 500000 FE station: powered=$CMP_POW, wire power=$CMP_SIG (expected 8 = 1 + floor(14*500000/1000000))"
if [ "${SELFTEST_COMPARATOR:-0}" = 1 ] || [ "$SELFTEST" = 1 ]; then
    echo "(selftest-comparator: asserting the half-full signal reads 7)"
    [ "$CMP_SIG" = 7 ] || flip_fail "selftest-comparator: the half-full comparator reads $CMP_SIG, expected 7"
else
    [ "$CMP_POW" = true ] || fail "a comparator beside a half-full station must be powered, got '$CMP_POW'"
    [ "$CMP_SIG" = 8 ] || fail "a comparator beside a 500000/1000000 station must read 8, got $CMP_SIG"
fi
# Empty differential: the same station at exactly 0 FE reads nothing.
say "charginggadgets energy $SX 101 12 0"
ctl wait 12 >/dev/null
info "$SX" 101 12
expect_station 0
ctl wait 20 >/dev/null
CMP_SIG=$(cmp_signal)
CMP_POW=$(cmp_powered)
echo "  empty station: powered=$CMP_POW, wire power=$CMP_SIG (expected 0)"
[ "$CMP_SIG" = 0 ] || fail "a comparator beside an empty station must read 0, got $CMP_SIG"
[ "$CMP_POW" = false ] || fail "a comparator beside an empty station must not be powered, got '$CMP_POW'"
# Full: exactly the capacity reads 15.
say "charginggadgets energy $SX 101 12 1000000"
ctl wait 12 >/dev/null
info "$SX" 101 12
expect_station 1000000
ctl wait 20 >/dev/null
CMP_SIG=$(cmp_signal)
echo "  full station: wire power=$CMP_SIG (expected 15)"
[ "$CMP_SIG" = 15 ] || fail "a comparator beside a full station must read 15, got $CMP_SIG"

echo "== N: the server config file sets the capacity =="
CFG=$(find "$SCRATCH" -name 'charginggadgets-server.toml' -print -quit)
[ -n "$CFG" ] || fail "no charginggadgets-server.toml was written under the scratch home"
grep -q 'chargerMaxEnergy = 1000000' "$CFG" \
    || fail "the written config does not hold the default 1000000: $(cat "$CFG")"
echo "  config file: $CFG"
place_station "$SX" 101 14
info "$SX" 101 14
[ "$CAPACITY" = 1000000 ] || fail "the default capacity reads $CAPACITY, expected 1000000"
printf '[general]\nchargerMaxEnergy = 500000\n' > "$CFG.tmp"
mv "$CFG.tmp" "$CFG"
# The game polls config mtimes once a second on the server tick and fires
# config_reloading with the new text; poll the parsed capacity until it lands.
N_CAP=
for _ in $(seq 1 30); do
    ctl wait 20 >/dev/null
    info "$SX" 101 14
    if [ "$CAPACITY" = 500000 ]; then N_CAP=500000; break; fi
done
[ -n "$N_CAP" ] || fail "after rewriting the config to 500000 the capacity still reads $CAPACITY"
if [ "${SELFTEST_CONFIG:-0}" = 1 ]; then
    echo "(selftest-config: asserting the capacity reads 499375)"
    [ "$CAPACITY" = 499375 ] || flip_fail "selftest-config: the configured capacity reads $CAPACITY, expected 499375"
else
    [ "$CAPACITY" = 500000 ] || fail "the configured capacity reads $CAPACITY, expected 500000"
fi
# A full-fill debit stops at exactly the configured capacity.
say "charginggadgets energy $SX 101 14 999999"
ctl wait 12 >/dev/null
info "$SX" 101 14
expect_station 500000
[ "$CAPACITY" = 500000 ] || fail "the capacity moved under the fill: $CAPACITY"
# A coal from 480000 burns 20,000 FE and stops exactly at the configured cap.
say "charginggadgets energy $SX 101 14 480000"
ctl wait 12 >/dev/null
ctl container "$SX" 101 14 minecraft:coal 1 >/dev/null
ctl wait 80 >/dev/null
info "$SX" 101 14
expect_station 500000
# The charge slot's item buffer answers the configured capacity too.
ctl command "execute in minecraft:the_end run item replace block $SX 101 14 container.1 with charginggadgets:charging_station 1" >/dev/null
ctl wait 10 >/dev/null
info "$SX" 101 14
[ "$ITEM_CAP" = 500000 ] || fail "the charge item's capacity reads $ITEM_CAP, expected 500000 (charge=$CHARGE)"
echo "  configured capacity proven: parsed capacity $CAPACITY, full-fill and coal burn stopped at 500000, item capacity $ITEM_CAP"

echo "== P: the recipe-unlock advancement awards on recipe and on diamond =="
# The carried advancement is vanilla's recipe-unlock shape (no display, so no
# toast/chat): criteria has_the_recipe (recipe_unlocked) OR has_diamonds
# (inventory_changed, #c:gems/diamond), reward unlocks the station recipe.
# Progress is read live through the harness command, which renders the pin's
# PlayerRef::advancements save-format JSON (no file flush is involved).
# Sequence: nothing done -> recipe give awards has_the_recipe -> revoke
# clears it -> a diamond awards has_diamonds. SELFTEST_ADVANCEMENT=1 flips
# the diamond expectation to false.
ADV_ID="charginggadgets:recipes/redstone/charging_station"
adv_report() {
    say "charginggadgets advancement"
    ctl wait 12 >/dev/null
    ADV_LINE=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'Advancement charginggadgets:recipes' || true)
    [ -n "$ADV_LINE" ] || fail "no /charginggadgets advancement reply: $(ctl messages 12 | jq -c '.chat')"
    echo "  $ADV_LINE" >&2
}
adv_has() { case "$ADV_LINE" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
adv_not_done() {
    if adv_has "done=true" || adv_has "has_the_recipe=true" || adv_has "has_diamonds=true"; then
        fail "expected no criterion done, report is '$ADV_LINE'"
    fi
}
[ "$(inv_count minecraft:diamond)" = 0 ] \
    || fail "the P rig already holds a diamond before any trigger: $(ctl inventory | jq -c '{hotbar,main}')"
adv_report
adv_not_done
echo "  differential: nothing done before any trigger ('$ADV_LINE')"
RECIPE_TAKE=$(ctl command "recipe take @s charginggadgets:charging_station" 2>&1)
echo "  recipe take reply: $RECIPE_TAKE" >&2
ctl wait 10 >/dev/null
RECIPE_GIVE=$(ctl command "recipe give @s charginggadgets:charging_station" 2>&1)
echo "  recipe give reply: $RECIPE_GIVE" >&2
ctl wait 20 >/dev/null
adv_report
adv_has "has_the_recipe=true" \
    || fail "has_the_recipe is not done after recipe give, report is '$ADV_LINE'"
adv_has "done=true" \
    || fail "the advancement is not done after recipe give, report is '$ADV_LINE'"
echo "  recipe give awarded has_the_recipe for $ADV_ID"
ctl command "advancement revoke @s only $ADV_ID" >/dev/null
ctl wait 10 >/dev/null
adv_report
adv_not_done
echo "  revoke cleared $ADV_ID ('$ADV_LINE')"
ctl command "item replace entity @s hotbar.0 with minecraft:diamond 1" >/dev/null
ctl wait 20 >/dev/null
adv_report
if [ "${SELFTEST_ADVANCEMENT:-0}" = 1 ]; then
    echo "(selftest-advancement: asserting has_diamonds is false)"
    adv_has "has_diamonds=false" \
        || flip_fail "selftest-advancement: report is '$ADV_LINE', expected has_diamonds=false"
else
    adv_has "has_diamonds=true" \
        || fail "has_diamonds is not done after receiving a diamond, report is '$ADV_LINE'"
    adv_has "done=true" \
        || fail "the advancement is not done after the diamond, report is '$ADV_LINE'"
    echo "  diamond awarded has_diamonds for $ADV_ID"
fi

echo "== Q: the station item charge rides the registered component =="
# Upstream keeps the item charge in the persistent charginggadgets:energy
# component (CGDataComponents.ENERGY, int). The port registers that typed
# component and writes charge there only; the legacy
# minecraft:custom_data.horizon_energy key is read for old saves but never
# written. Readback is the Inventory data line, parsed exact.
inventory_line() {
    ctl command "data get entity @s Inventory" >/dev/null
    ctl wait 6 >/dev/null
    INV_LINE=$(ctl messages 8 | jq -r '.chat[]' | grep -m1 'has the following entity data' || true)
    [ -n "$INV_LINE" ] || fail "no inventory data reply: $(ctl messages 8 | jq -c '.chat')"
    INV_FLAT=$(tr -d ' ' <<<"$INV_LINE")
    echo "  $INV_LINE" >&2
}
ctl command "clear @s" >/dev/null
ctl wait 6 >/dev/null
ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station 1" >/dev/null
ctl wait 6 >/dev/null
inventory_line
case "$INV_FLAT" in
    *'charginggadgets:energy'*) fail "an uncharged station item already carries the energy component: $INV_LINE" ;;
esac
case "$INV_FLAT" in
    *'horizon_energy'*) fail "an uncharged station item already carries the legacy key: $INV_LINE" ;;
esac
echo "  uncharged differential: neither the typed component nor the legacy key present"
hold_station
say "charginggadgets held 500000"
ctl wait 12 >/dev/null
HELD=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'held item' || true)
echo "  $HELD"
case "$HELD" in
    *"500000/"*) ;;
    *) fail "the held station item was not charged to 500000: $HELD" ;;
esac
inventory_line
if [ "${SELFTEST_COMPONENT:-0}" = 1 ] || [ "$SELFTEST" = 1 ]; then
    echo "(selftest-component: asserting the typed component carries 499375)"
    case "$INV_FLAT" in
        *'charginggadgets:energy":499375'*) ;;
        *) flip_fail "selftest-component: the typed component does not carry 499375 in: $INV_LINE" ;;
    esac
else
    case "$INV_FLAT" in
        *'charginggadgets:energy":500000'*) ;;
        *) fail "the held item's Inventory line carries no typed energy 500000: $INV_LINE" ;;
    esac
    case "$INV_FLAT" in
        *'horizon_energy'*) fail "the held item still carries the legacy horizon_energy key: $INV_LINE" ;;
    esac
    echo "  typed component carries exactly 500000, legacy key absent"
fi
# Legacy-save differential: an item charged the pre-0.2.11 way (custom_data
# horizon_energy) still reads its charge, and the next write migrates it to
# the typed component without the legacy key.
ctl command "item replace entity @s hotbar.0 with charginggadgets:charging_station[minecraft:custom_data={horizon_energy:500000}] 1" >/dev/null
ctl wait 6 >/dev/null
inventory_line
case "$INV_FLAT" in
    *'horizon_energy:500000'*) ;;
    *) fail "the legacy-seated item does not carry horizon_energy:500000: $INV_LINE" ;;
esac
say "charginggadgets held 500000"
ctl wait 12 >/dev/null
inventory_line
case "$INV_FLAT" in
    *'charginggadgets:energy":500000'*) ;;
    *) fail "the migrated legacy item carries no typed energy 500000: $INV_LINE" ;;
esac
case "$INV_FLAT" in
    *'horizon_energy'*) fail "the migrated item still carries the legacy key: $INV_LINE" ;;
esac
echo "  legacy item read 500000 and migrated: typed component present, legacy key gone"

echo "== R: /item fills the charge slot by direct write, info reads it back =="
# Deviation 2 removed: the station item declares no ITEM energy capability
# (upstream registers none), so /item is a direct slot-stack write and the
# info readout reads the slot stack itself. Rig is leg N's station at z=14
# (configured capacity 500000); seat a fresh discharged station item there
# (the item leg N seated has tick-charged by now), with the buffer drained
# first so the fresh item stays at 0 for the differential read.
say "charginggadgets energy $SX 101 14 0"
ctl wait 6 >/dev/null
ctl command "execute in minecraft:the_end run item replace block $SX 101 14 container.1 with charginggadgets:charging_station 1" >/dev/null
ctl wait 4 >/dev/null
info "$SX" 101 14
[ "$BUFFER" = 1 ] || fail "the R rig charge item declares no buffer readback: charge=$CHARGE"
[ "$ITEM_CAP" = 500000 ] || fail "the R rig item capacity reads $ITEM_CAP, expected the configured 500000 (charge=$CHARGE)"
expect_item 0
say "charginggadgets item $SX 101 14 125000"
ctl wait 12 >/dev/null
ITEM_LINE=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'charge slot holds' || true)
echo "  $ITEM_LINE"
case "$ITEM_LINE" in
    *"holds 125000/500000 FE"*) ;;
    *) fail "the /item fill reply is not 125000/500000: $ITEM_LINE" ;;
esac
info "$SX" 101 14
[ "$BUFFER" = 1 ] || fail "the charge item lost its buffer readback after /item: charge=$CHARGE"
if [ "${SELFTEST_CAPABILITY:-0}" = 1 ] || [ "$SELFTEST" = 1 ]; then
    echo "(selftest-capability: asserting the charge slot holds 124375)"
    [ "$ITEM" = 124375 ] || flip_fail "the charge slot's item holds $ITEM FE, expected 124375"
else
    expect_item 125000
fi
echo "  /item direct fill proven: info reports ITEM=$ITEM BUFFER=$BUFFER CAP=$ITEM_CAP"

echo "== S: an external block-energy insert above the configured cap clamps on read =="
# Rig is leg N/R's station at z=14 (configured capacity 500000, declaration
# capacity the 1,000,000 snapshot). Empty its charge slot so no tick charge
# can drain the buffer during the reads, set 400000, insert 200000 through
# the block-energy declaration, and assert the parsed info reads exactly the
# configured 500000 (raw storage may hold 600000 until the next tick
# truncates it — the 0.2.8 declared remainder).
ctl command "execute in minecraft:the_end run item replace block $SX 101 14 container.1 with minecraft:air" >/dev/null
ctl wait 4 >/dev/null
say "charginggadgets energy $SX 101 14 400000"
ctl wait 12 >/dev/null
info "$SX" 101 14
expect_station 400000
[ "$CAPACITY" = 500000 ] || fail "the S rig capacity reads $CAPACITY, expected the configured 500000 from leg N"
say "charginggadgets insert $SX 101 14 200000"
ctl wait 12 >/dev/null
INSERT_LINE=$(ctl messages 12 | jq -r '.chat[]' | grep -m1 'inserted' || true)
echo "  $INSERT_LINE"
case "$INSERT_LINE" in
    *"inserted 200000"*) ;;
    *) fail "the block-energy insert reply is not 'inserted 200000': $INSERT_LINE (all chat: $(ctl messages 12 | jq -c '.chat'))" ;;
esac
info "$SX" 101 14
if [ "${SELFTEST_BLOCKINSERT:-0}" = 1 ] || [ "$SELFTEST" = 1 ]; then
    echo "(selftest-blockinsert: asserting the clamped read holds 499375)"
    [ "$STATION" = 499375 ] || flip_fail "the clamped read holds $STATION FE, expected 499375"
else
    expect_station 500000
fi
echo "  external insert clamped on read: station $STATION FE at configured capacity $CAPACITY"

echo "== T: a hopper above feeds fuel and charge slots by the automation rules =="
# Vanilla hopper over a fresh station at z=7: coal must land in the fuel
# slot and burn exactly 20,000 FE; a station item must land in the charge
# slot and tick-charge the buffer into its pool conserved; dirt must not
# burn (refused by the automation rules, or inert in the fuel slot).
place_station "$SX" 101 7
info "$SX" 101 7
expect_station 0
ctl command "setblock $SX 102 7 minecraft:hopper" >/dev/null
ctl wait 6 >/dev/null
[ "$(block_name "$SX" 102 7)" = "minecraft:hopper" ] || fail "the hopper did not place at $SX,102,7 (got '$(block_name "$SX" 102 7)')"
ctl command "item replace block $SX 102 7 container.0 with minecraft:coal 1" >/dev/null
ctl wait 160 >/dev/null
info "$SX" 101 7
if [ "${SELFTEST_HOPPER:-0}" = 1 ]; then
    echo "(selftest-hopper: asserting the hopper-fed coal burned 19375)"
    [ "$STATION" = 19375 ] || flip_fail "the hopper-fed coal burned $STATION FE, expected 19375"
else
    expect_station 20000
fi
[ "$FUEL" = "empty" ] || fail "the hopper-fed coal did not burn out of the fuel slot: fuel=$FUEL"
echo "  hopper-fed coal burned: buffer $STATION FE, fuel $FUEL"
# Charge phase: exactly 10000 FE in the buffer, station item fed by hopper.
say "charginggadgets energy $SX 101 7 10000"
ctl wait 12 >/dev/null
info "$SX" 101 7
expect_station 10000
ctl command "item replace block $SX 102 7 container.0 with charginggadgets:charging_station 1" >/dev/null
ctl wait 160 >/dev/null
info "$SX" 101 7
[ $((STATION + ITEM)) -eq 10000 ] \
    || fail "the hopper-fed charge move did not conserve: station $STATION + item $ITEM != 10000 (fuel=$FUEL charge=$CHARGE)"
expect_station 0
expect_item 10000
echo "  hopper-fed station item charged conserved: station $STATION FE + item $ITEM FE (fuel=$FUEL charge=$CHARGE)"
# Dirt differential: clear both slots and the buffer, feed dirt from the
# hopper; it must not burn (refused stays in the hopper, or inert fuel).
ctl command "execute in minecraft:the_end run item replace block $SX 101 7 container.0 with minecraft:air" >/dev/null
ctl command "execute in minecraft:the_end run item replace block $SX 101 7 container.1 with minecraft:air" >/dev/null
ctl wait 6 >/dev/null
say "charginggadgets energy $SX 101 7 0"
ctl wait 6 >/dev/null
ctl command "item replace block $SX 102 7 container.0 with minecraft:dirt 1" >/dev/null
ctl wait 120 >/dev/null
info "$SX" 101 7
expect_station 0
ctl command "data get block $SX 102 7 Items" >/dev/null
ctl wait 6 >/dev/null
HOPPER_LINE=$(ctl messages 8 | jq -r '.chat[]' | grep -m1 'Items' || true)
echo "  hopper Items after dirt feed: $HOPPER_LINE" >&2
if [ "$FUEL" = "minecraft:dirt x1" ]; then
    echo "  dirt inert in the fuel slot: fuel=$FUEL buffer $STATION FE"
elif [ "$FUEL" = "empty" ]; then
    case "$HOPPER_LINE" in
        *'minecraft:dirt'*) echo "  dirt refused by automation rules, still in the hopper: $HOPPER_LINE" ;;
        *) fail "the dirt vanished: fuel=$FUEL hopper=[$HOPPER_LINE] buffer=$STATION" ;;
    esac
else
    fail "the dirt ended somewhere unexpected: fuel=$FUEL charge=$CHARGE buffer=$STATION"
fi

echo "== U: the carried recipe crafts the station in a vanilla crafting table =="
# The recipe `iri/drd/ili` keys four carried c: tags; craft_check.py seats it
# through the menu click path in a real 3x3 table and checks the result, the
# consumption and one non-member control per tag key. The table stands at z=2,
# clear of every station rig above.
CRAFT_FLAG=""
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_RECIPE:-0}" = 1 ]; then CRAFT_FLAG="--selftest"; fi
if ! python3 "$PORT/tools/craft_check.py" "$SOCK" "$CTL" "$SX" 101 2 $CRAFT_FLAG; then
    if [ -n "$CRAFT_FLAG" ]; then flip_fail "the recipe craft leg failed"; else fail "the recipe craft leg failed"; fi
fi

echo "== V: the carried ko_kr/pt_br lang files serve translated strings =="
# A block's menu title is its display name (block.charginggadgets.charging_station
# for a mod block), resolved through the loaded language when the menu packet
# arrives and parsed span by span from the `screen` reply. The ko_kr and pt_br
# values exist only in the package's own carried lang files; a locale without
# them falls back to en_us, which the differential below catches (the red run
# on the bytes before the carry failed exactly here).
place_station "$SX" 101 -10
menu_title() { ctl screen | jq -r '[.title[]?.text] | join("")'; }
read_menu_title() { # read_menu_title -> TITLE
    open_station_menu "$SX" 101 -10
    TITLE=$(menu_title)
    ctl close >/dev/null 2>&1 || true
    ctl wait 4 >/dev/null
}
set_lang() { # set_lang CODE
    local reply get
    reply=$(ctl options-set lang "$1") || fail "options-set lang $1 errored: $reply"
    [ "$(jq -r '.ok // false' <<<"$reply")" = true ] || fail "options-set lang $1 refused: $reply"
    [ "$(jq -r '.option.value // ""' <<<"$reply")" = "$1" ] || fail "options-set lang $1 did not apply: $reply"
    get=$(ctl options-get lang | jq -r '.options.lang.value // ""')
    [ "$get" = "$1" ] || fail "options-get lang reads '$get' after setting '$1'"
    ctl wait 6 >/dev/null
}
set_lang en_us
read_menu_title
EN_TITLE=$TITLE
[ "$EN_TITLE" = "Charging Station" ] \
    || fail "the en_us menu title is '$EN_TITLE', expected 'Charging Station'"
set_lang ko_kr
read_menu_title
KO_TITLE=$TITLE
# The non-fallback differential: an unloaded ko_kr reads exactly the en_us text.
[ "$KO_TITLE" != "$EN_TITLE" ] \
    || fail "the ko_kr title '$KO_TITLE' equals en_us, so ko_kr.json did not load (fallback)"
EXPECT_KO="충전소"
if [ "${SELFTEST_LANG:-0}" = 1 ] || [ "$SELFTEST" = 1 ]; then
    EXPECT_KO="Charging Station"
    [ "$KO_TITLE" = "$EXPECT_KO" ] \
        || flip_fail "the ko_kr menu title is '$KO_TITLE', expected '$EXPECT_KO'"
else
    [ "$KO_TITLE" = "$EXPECT_KO" ] \
        || fail "the ko_kr menu title is '$KO_TITLE', expected '$EXPECT_KO'"
fi
set_lang pt_br
read_menu_title
PT_TITLE=$TITLE
[ "$PT_TITLE" = "Estação de Carregamento" ] \
    || fail "the pt_br menu title is '$PT_TITLE', expected 'Estação de Carregamento'"
set_lang en_us
read_menu_title
[ "$TITLE" = "Charging Station" ] \
    || fail "the title did not return to en_us ('$TITLE'), so the locale reads were not language-dependent"
echo "  menu title by locale: en_us '$EN_TITLE', ko_kr '$KO_TITLE', pt_br '$PT_TITLE', restored '$TITLE'"

echo "PASS: an empty station charges nothing, a non-fuel item makes no FE, one coal is exactly 20,000 FE, a full buffer fills a 999,000 FE item to its cap for exactly 1,000 FE, the charge slot takes exactly 2,500 FE a tick with no FE created or lost, a non-chargeable item and an empty buffer do nothing, a charged item fills the block it is placed as, a broken charged station drops an item carrying its FE which placing back restores exactly, the menu refuses dirt in the charge slot and stone in the fuel slot while coal placed through the menu burns exactly 20,000 FE, the menu draws its background with FE and burn fills matching the parsed buffer and counter, a two-item charge stack charges as one conserved pool while a two-stone stack takes nothing, hovering the energy bar shows its FE and burn-time tooltip, a comparator beside the station reads 8 at half FE, 0 empty and 15 full, the server config file sets the capacity the station, its fill clamp and its item buffer stop at, the recipe-unlock advancement awards on recipe give and on diamond, the station item charge rides the registered charginggadgets:energy component with the legacy key read-only, /item fills the charge slot by direct write with no item energy capability declared, an external block-energy insert above the configured cap clamps to exactly the cap on read, and a hopper above feeds coal to burn 20,000 FE and a station item to charge conserved, the carried charging-station recipe crafts one station in a real crafting table with every ingredient consumed and stays empty for a non-member of each tag key, and the carried ko_kr/pt_br lang files serve the station menu title translated (ko_kr 충전소, pt_br Estação de Carregamento) against the en_us title, with the title returning to English when en_us is set again"
