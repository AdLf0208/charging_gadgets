#!/usr/bin/env python3
"""Craft the charging station in a real crafting table and check the result.

Called by `tools/e2e.sh` with the open game's control socket. The crafting table
exposes the 3x3 grid as slots 100-108 (row-major) and the result as 200, and
reports them through `ctl screen` (`craft_size` 3). A slot click needs the
rendered screen layout, which is why the e2e launches `--offscreen`.

The recipe under test is `data/charginggadgets/recipe/charging_station.json`,
`iri / drd / ili` with four tag keys:

    i  #c:ingots/iron            -> minecraft:iron_ingot   (tl, tr, bl, br)
    r  #c:dusts/redstone        -> minecraft:redstone     (tm, mm)
    d  #c:gems/lapis           -> minecraft:lapis_lazuli (ml, mr)
    l  #c:storage_blocks/coal  -> minecraft:coal_block   (bm)

The phases:

  A  `recipe give @s charginggadgets:charging_station` unlocks exactly one
     recipe: the loader resolved every tag and kept the recipe (an empty tag
     drops the recipe at load).
  B  the pattern crafts one charging station, all nine items consumed, grid
     empty, and the leftover counts are exact (6-4 iron, 4-2 redstone,
     4-2 lapis, 2-1 coal block).
  C  each tag key is a tag, not a wildcard: one non-member per key on a fresh
     table leaves the result empty (gold ingot for iron, glowstone dust for
     redstone, diamond for lapis, coal for the coal block).
  D  `--selftest` asserts the wrong result count for phase B, so the run must
     fail: the assertion is fail-capable, not a print.

    python3 tools/craft_check.py SOCK CTL X Y Z [--selftest]

X Y Z is the crafting table position (the arena floor is one block below).
"""
import json
import subprocess
import sys

# The crafting table's grid, row-major, and its result slot (`ctl screen`).
GRID = {
    "tl": 100, "tm": 101, "tr": 102,
    "ml": 103, "mm": 104, "mr": 105,
    "bl": 106, "bm": 107, "br": 108,
}
RESULT = 200

# `iri / drd / ili` cell sets, one per recipe key.
IRON_CELLS = [GRID[c] for c in ("tl", "tr", "bl", "br")]
REDSTONE_CELLS = [GRID["tm"], GRID["mm"]]
LAPIS_CELLS = [GRID["ml"], GRID["mr"]]
COAL_BLOCK_CELL = GRID["bm"]

STATION = "charginggadgets:charging_station"


def main() -> int:
    argv = sys.argv[1:]
    selftest = "--selftest" in argv
    argv = [a for a in argv if a != "--selftest"]
    if len(argv) != 5:
        raise SystemExit(__doc__)
    sock, ctl, x, y, z = argv
    x, y, z = int(x), int(y), int(z)

    def run(*args: str):
        out = subprocess.run([ctl, "--socket", sock, *args], text=True, capture_output=True)
        try:
            return json.loads(out.stdout)
        except json.JSONDecodeError:
            raise SystemExit(f"ctl {' '.join(args)}: {out.stdout}{out.stderr}")

    def wait(ticks: int = 4) -> None:
        run("wait", str(ticks))

    def slots() -> list:
        screen = run("screen")
        if "slots" not in screen:
            raise SystemExit(f"FAIL: no menu is open: {json.dumps(screen)[:300]}")
        return screen["slots"]

    def find(item: str) -> int:
        # The grid and the result are written by this script; a pickup must
        # come from the player inventory or the remainder left there.
        for slot in slots():
            n = slot["slot"]
            if 100 <= n <= 108 or n == RESULT:
                continue
            if slot.get("item") == item and slot.get("count", 0) > 0:
                return n
        raise SystemExit(f"FAIL: the inventory holds no {item} for the grid")

    def result():
        for slot in slots():
            if slot["slot"] == RESULT and slot.get("item"):
                return slot
        return None

    def grid_empty() -> bool:
        return all(not s.get("item") for s in slots() if 100 <= s["slot"] <= 108)

    def count(item: str) -> int:
        return run("inventory").get("counts", {}).get(item, 0)

    def say(line: str) -> None:
        print(line, flush=True)

    failures: list[str] = []

    def setup(ingredients: list[tuple[str, int]]) -> None:
        """A fresh table (new block entity, empty grid), the ingredients, the open menu."""
        try:
            run("close")
        except SystemExit:
            pass
        wait(4)
        run("setblock", str(x), str(y), str(z), "minecraft:air")
        run("setblock", str(x), str(y), str(z), "minecraft:crafting_table")
        wait(2)
        run("command", f"tp @s {float(x) - 2.5} {float(y)} {float(z) + 0.5}")
        wait(3)
        run("command", "clear @s")
        for item, n in ingredients:
            run("give", item, str(n))
        wait(3)
        run("look-at-block", str(x), str(y), str(z), "up")
        wait(2)
        clicked = run("interact", str(x), str(y), str(z))
        say(f"  interact {x},{y},{z}: {json.dumps(clicked)}")
        wait(5)
        screen = run("screen")
        if screen.get("craft_size") != 3:
            raise SystemExit(
                "FAIL: the crafting table did not open a 3x3 grid "
                f"(screen {screen.get('screen')!r}): {json.dumps(screen)[:300]}"
            )

    def place(item: str, targets: list[int]) -> None:
        """One pickup per target: right-click places exactly one item per cell."""
        for target in targets:
            origin = find(item)
            run("click-slot", str(origin))
            wait(1)
            run("click-slot", str(target), "right")
            wait(1)
            run("click-slot", str(origin))
            wait(1)

    def craft(label: str, ingredients, placements, left: dict[str, int]) -> None:
        setup(ingredients)
        for item, cells in placements:
            place(item, cells)
        got = result()
        say(f"  {label}: result {json.dumps(got)}")
        want_count = 2 if selftest else 1
        if selftest:
            say("  (selftest: asserting the result count is 2, which must fail)")
        if not got or got.get("item") != STATION or got.get("count") != want_count:
            grid = [s for s in slots() if 100 <= s["slot"] <= 108]
            failures.append(
                f"{label}: expected {want_count} {STATION}, got {got} (grid {json.dumps(grid)})"
            )
            return
        run("click-slot", str(RESULT), "shift")
        wait(5)
        say(f"  {label}: inventory after the craft {json.dumps({k: count(k) for k in left})}")
        if not grid_empty():
            failures.append(f"{label}: the grid still holds ingredients after the craft")
        for item, want in left.items():
            got_count = count(item)
            if got_count != want:
                failures.append(
                    f"{label}: {item} is {got_count} after the craft, expected {want} "
                    "(the ingredients must be consumed)"
                )

    def empty_control(label: str, ingredients, placements) -> None:
        setup(ingredients)
        for item, cells in placements:
            place(item, cells)
        got = result()
        say(f"  {label}: result {json.dumps(got)}")
        if got is not None:
            failures.append(f"{label}: the control crafted {got.get('item')} x{got.get('count')}")

    # A: the recipe book knows the recipe and every tag resolved. Leg P already
    # gave this recipe in the same world, so take it first: `recipe give` on a
    # known recipe answers "No new recipes were learned", which proves nothing.
    taken = run("command", f"recipe take @s {STATION}")
    say(f"  recipe take {STATION} -> {json.dumps(taken)}")
    wait(3)
    unlock = run("command", f"recipe give @s {STATION}")
    say(f"  recipe give {STATION} -> {json.dumps(unlock)}")
    if "Unlocked 1 recipe" not in " ".join(unlock.get("chat", [])):
        failures.append(
            "`recipe give @s charginggadgets:charging_station` did not unlock one recipe "
            f"(the recipe is absent or one of its c: tags resolved to nothing): {json.dumps(unlock)}"
        )

    # B: the deliverable craft.
    craft(
        "charging station (4 iron + 2 redstone + 2 lapis + 1 coal block)",
        [("minecraft:iron_ingot", 6), ("minecraft:redstone", 4),
         ("minecraft:lapis_lazuli", 4), ("minecraft:coal_block", 2)],
        [
            ("minecraft:iron_ingot", IRON_CELLS),
            ("minecraft:redstone", REDSTONE_CELLS),
            ("minecraft:lapis_lazuli", LAPIS_CELLS),
            ("minecraft:coal_block", [COAL_BLOCK_CELL]),
        ],
        {
            "minecraft:iron_ingot": 2,
            "minecraft:redstone": 2,
            "minecraft:lapis_lazuli": 2,
            "minecraft:coal_block": 1,
            STATION: 1,
        },
    )

    # C: one non-member per tag key, each on a fresh table.
    empty_control(
        "control: gold ingots where #c:ingots/iron goes (not a member)",
        [("minecraft:gold_ingot", 6), ("minecraft:redstone", 4),
         ("minecraft:lapis_lazuli", 4), ("minecraft:coal_block", 2)],
        [
            ("minecraft:gold_ingot", IRON_CELLS),
            ("minecraft:redstone", REDSTONE_CELLS),
            ("minecraft:lapis_lazuli", LAPIS_CELLS),
            ("minecraft:coal_block", [COAL_BLOCK_CELL]),
        ],
    )
    empty_control(
        "control: glowstone dust where #c:dusts/redstone goes (not a member)",
        [("minecraft:iron_ingot", 6), ("minecraft:glowstone_dust", 4),
         ("minecraft:lapis_lazuli", 4), ("minecraft:coal_block", 2)],
        [
            ("minecraft:iron_ingot", IRON_CELLS),
            ("minecraft:glowstone_dust", REDSTONE_CELLS),
            ("minecraft:lapis_lazuli", LAPIS_CELLS),
            ("minecraft:coal_block", [COAL_BLOCK_CELL]),
        ],
    )
    empty_control(
        "control: diamonds where #c:gems/lapis goes (not a member)",
        [("minecraft:iron_ingot", 6), ("minecraft:redstone", 4),
         ("minecraft:diamond", 4), ("minecraft:coal_block", 2)],
        [
            ("minecraft:iron_ingot", IRON_CELLS),
            ("minecraft:redstone", REDSTONE_CELLS),
            ("minecraft:diamond", LAPIS_CELLS),
            ("minecraft:coal_block", [COAL_BLOCK_CELL]),
        ],
    )
    empty_control(
        "control: coal where #c:storage_blocks/coal goes (not a member)",
        [("minecraft:iron_ingot", 6), ("minecraft:redstone", 4),
         ("minecraft:lapis_lazuli", 4), ("minecraft:coal", 2)],
        [
            ("minecraft:iron_ingot", IRON_CELLS),
            ("minecraft:redstone", REDSTONE_CELLS),
            ("minecraft:lapis_lazuli", LAPIS_CELLS),
            ("minecraft:coal", [COAL_BLOCK_CELL]),
        ],
    )

    try:
        run("close")
    except SystemExit:
        pass
    wait(3)

    for failure in failures:
        print(f"FAIL: {failure}", file=sys.stderr)
    if failures:
        return 1
    print(
        "recipe PASS: the charging station's carried recipe unlocks and crafts exactly one "
        "charginggadgets:charging_station from 4 iron ingots (#c:ingots/iron), 2 redstone "
        "(#c:dusts/redstone), 2 lapis (#c:gems/lapis) and 1 coal block "
        "(#c:storage_blocks/coal), all nine consumed with an empty grid, and stays empty "
        "when any one tag key holds a non-member"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
