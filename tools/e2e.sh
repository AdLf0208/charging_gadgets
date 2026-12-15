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
# SELFTEST_MULTI=1 flips L's moved-pool expectation. KEEP=1 keeps the scratch folder.
set -Eeuo pipefail
export LC_ALL=C
[ -z "${CG_DEBUG:-}" ] || set -x

CLONE=/home/adlf/Desktop/all_the_mods_10_rust_rewrite
PORT=$CLONE/ports/charginggadgets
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
    expect_station 19375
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
    *'horizon_energy:500000'*) ;;
    *) fail "the drop carries no custom_data horizon_energy:500000: $DROP_LINE" ;;
esac
echo "  drop readback: station item carrying block_entity_data energy:500000 and horizon_energy:500000"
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
    expect_station 499375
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
    expect_station 19375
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
    [ "$FE_PX" = 0 ] || fail "selftest-gui: charged FE fill pixels $FE_PX, expected 0"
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
    expect_item 9375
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

echo "PASS: an empty station charges nothing, a non-fuel item makes no FE, one coal is exactly 20,000 FE, a full buffer fills a 999,000 FE item to its cap for exactly 1,000 FE, the charge slot takes exactly 2,500 FE a tick with no FE created or lost, a non-chargeable item and an empty buffer do nothing, a charged item fills the block it is placed as, a broken charged station drops an item carrying its FE which placing back restores exactly, the menu refuses dirt in the charge slot and stone in the fuel slot while coal placed through the menu burns exactly 20,000 FE, the menu draws its background with FE and burn fills matching the parsed buffer and counter, and a two-item charge stack charges as one conserved pool while a two-stone stack takes nothing"
