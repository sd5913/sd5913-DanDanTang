"""Play the isolated Windows release using only its ordinary mouse and keys."""

import argparse
import math
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from window_play import Play, user32


SPAWN = (31, 122)
CAMP_APPROACH = (36, 122)
SIEGE_BUFFER = (31, 120)
WEST_ROUTES = {
    12: (23, 25, 22, 25),
    2047782746: (24, 27, 23, 27),
    3061686969: (23, 25, 22, 25),
    4075591192: (24, 26, 23, 26),
}
SOUTH_BANKS = ((31, 122), (33, 122), (31, 120), (29, 122), (31, 118), (33, 118))
COST = {"tower": 5, "base": 20, "wall": 5}
BUILD_KEY = {"tower": "T", "base": "U", "wall": "Y"}
ESC = 0x1B
TECH_PLAN = (
    (1, 50, "快速装填", "reload"),
    (2, 50, "开采收益", "mining_reward"),
    (0, 50, "塔攻速", "speed"),
    (1, 100, "快速装填", "reload"),
    (2, 100, "基地生产", "production"),
    (0, 100, "塔攻速", "speed"),
    (0, 150, "塔攻速", "speed"),
)


class Campaign(Play):
    def fresh(self, previous, timeout=5):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            current = self.state()
            if current["sequence"] > previous["sequence"]:
                return current
            time.sleep(0.035)
        raise RuntimeError("No new state from the isolated native window")

    def field(self):
        state = self.state()
        if state["phase"] != "FIELD" or state["paused"] or not state["focus"]:
            raise RuntimeError(f"Field input stopped at {state['phase']}: {state.get('summary') or state.get('message')}")
        return state

    def press(self, key, duration=.065):
        before = self.field()
        self.key(key, duration)
        time.sleep(.058)
        return self.fresh(before)

    def deploy(self, seed=12, resume=False):
        state = self.start()
        if resume:
            self.button("继续存档", True)
        else:
            self.button("随机", True)
            for digit in str(seed):
                self.key(digit)
            self.button("出击   →", True)
        state = self.wait(lambda s: s["phase"] == "FIELD" and not s["paused"] and not s.get("held"),
                          "deployed or restored native field", 35)
        if not resume:
            assert state["tier"] == 1 and state["gold"] == 0 and state["world_seed"] == seed
        return state

    @staticmethod
    def cells(state):
        return {tuple(cell["c"]): cell for cell in state["cells"]}

    @staticmethod
    def field_point(screen, state):
        if len(screen) != 2:
            return False
        x, y = screen
        width, height = state["viewport"]
        return 28 < x < width - 28 and 24 < y < height - 124 and not (
            (x < 612 and y < 123) or (x > width - 218 and y < 308)
        )

    def visible_target(self, cell, state):
        entry = self.cells(state).get(cell)
        if entry is None or entry["aims_at"] != entry["c"] or not self.field_point(entry["screen"], state):
            return None
        return entry

    def mine_cell(self, cell):
        state = self.field()
        entry = self.visible_target(cell, state)
        if entry is None or entry["kind"] != "soil":
            return False
        if state["mode"] != "fire":
            self.press(ESC)
        self.click(entry["screen"], state, min(3.4, .22 + .19 * math.ceil(entry["hp"])))
        state = self.fresh(state)
        after = self.cells(state).get(cell, {})
        return after.get("kind") == "ground" or after.get("hp", math.inf) < entry["hp"]

    def axis(self, target, coordinate, offset=.5):
        player_index = 0 if coordinate == 0 else 2
        stagnant = 0
        for _ in range(130):
            state = self.field()
            error = target + offset - state["player"][player_index]
            if abs(error) <= (.10 if offset != .5 else .16):
                return
            sign = 1 if error > 0 else -1
            start = tuple(state["cell"])
            ahead = list(start)
            ahead[coordinate] += sign
            ahead = tuple(ahead)
            tile = self.cells(state).get(ahead)
            if start[coordinate] != target and tile and not tile["walk"]:
                if tile["kind"] == "soil" and self.mine_cell(ahead):
                    stagnant = 0
                    continue
                raise RuntimeError(f"Route from {start} to {ahead} is obstructed by {tile['kind']}: {state['message']}")
            rate = 5.0 + .4 * state["stats"].get("movement", 0)
            key = ("D" if sign > 0 else "A") if coordinate == 0 else ("S" if sign > 0 else "W")
            old = state["player"][player_index]
            self.key(key, min(.55, max(.037, abs(error) / rate)))
            time.sleep(.26)
            state = self.field()
            if abs(state["player"][player_index] - old) < .025:
                stagnant += 1
                if stagnant >= 3:
                    raise RuntimeError(f"Normal {key} input made no progress from {state['cell']} toward {target} on axis {coordinate}")
            else:
                stagnant = 0
        raise RuntimeError(f"Travel exceeded the step budget for {target} on axis {coordinate}")

    def follow(self, *waypoints):
        for x, z in waypoints:
            state = self.field()
            current = tuple(state["cell"])
            if current[0] != x and current[1] != z:
                raise RuntimeError(f"Waypoint {(x, z)} needs an aligned intermediate cell from {current}")
            if current[0] == x:
                self.axis(x, 0)
                self.axis(z, 1)
            else:
                self.axis(z, 1)
                self.axis(x, 0)
        return self.field()

    def mine_visible(self, minimum):
        for _ in range(28):
            state = self.field()
            if state["gold"] >= minimum:
                return True
            candidates = [cell for cell in state["cells"] if cell["kind"] == "soil" and cell["hp"] <= 5
                          and cell["c"] != state["cell"] and cell["aims_at"] == cell["c"]
                          and self.field_point(cell["screen"], state)]
            candidates.sort(key=lambda cell: math.dist(state["cell"], cell["c"]))
            if not any(self.mine_cell(tuple(cell["c"])) for cell in candidates[:4]):
                return False
        return self.field()["gold"] >= minimum

    def southern_gold(self, minimum, production=False):
        if self.mine_visible(minimum):
            return
        for x, z in SOUTH_BANKS:
            state = self.field()
            if state["gold"] >= minimum:
                return
            try:
                self.follow((state["cell"][0], 122), (x, 122), (x, z))
            except RuntimeError:
                continue
            if self.mine_visible(minimum):
                return
        if production:
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= minimum, f"paid production reaches {minimum} gold", 75)
            return
        raise RuntimeError(f"Could not mine {minimum} gold from the southern banks")

    def build(self, kind, preferred, limit=1, strict=True):
        built = []
        self.press(BUILD_KEY[kind])
        try:
            for _ in range(limit):
                state = self.field()
                if state["gold"] < COST[kind] or state["mode"] != "build_" + kind:
                    break
                def legal(tile):
                    if kind == "wall":
                        return (tuple(tile["c"]) in preferred and tile["walk"]
                                and max(abs(a - b) for a, b in zip(tile["c"], state["cell"])) <= 1
                                and not tile.get("wall", ""))
                    return not tile.get(kind, "blocked")

                choices = [cell for cell in state["cells"] if legal(cell) and not cell["building"]
                           and cell["c"] != state["cell"] and cell["aims_at"] == cell["c"]
                           and self.field_point(cell["screen"], state)]
                choices.sort(key=lambda cell: (
                    min(math.dist(cell["c"], p) for p in preferred),
                    cell["kind"] != "ground",
                    math.dist(cell["c"], state["cell"]),
                ))
                for cell in choices:
                    self.click(cell["screen"], state)
                    placed = self.fresh(state)
                    record = self.cells(placed).get(tuple(cell["c"]), {})
                    if record.get("building"):
                        built.append(tuple(cell["c"]))
                        self.record(f"paid {kind} at {cell['c']}: {state['gold']} to {placed['gold']} gold", placed)
                        break
                    state = placed
                else:
                    break
        finally:
            state = self.state()
            if state["phase"] == "FIELD" and state["mode"] != "fire":
                self.press(ESC)
        if strict and not built:
            raise RuntimeError(f"No paid {kind} placement succeeded")
        return built

    def start_base(self):
        state = self.field()
        if state["gold"] < 20:
            self.southern_gold(20)
        self.return_to_spawn()
        return self.build("base", ((31, 123), (30, 122), (31, 121)))[0]

    def return_to_spawn(self):
        x, z = self.field()["cell"]
        if z == 122 and 35 <= x <= 38:
            self.follow((35, 122), (35, 120), SIEGE_BUFFER, SPAWN)
        elif x > 31 and 118 <= z <= 121:
            self.follow((x, 120), SIEGE_BUFFER, SPAWN)
        elif (x, z) != SPAWN:
            self.follow((x, 122), SPAWN)

    def craft_signal(self, base):
        if any(item["content_id"] == "item.signal" and item["location"] == "bag" for item in self.field()["items"].values()):
            return
        state = self.field()
        if state["gold"] < 5:
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= 5, "production funded the flare", 35)
        current = self.field()["cell"]
        if math.dist(current, base) > 2:
            self.return_to_spawn()
        self.button("制造", True)
        state = self.wait(lambda s: s.get("panel"), "opened normal workshop", 5)
        manufactures = [button for button in state["buttons"] if
                        button["label"] == "制造 · 5 金" and not button["disabled"]]
        if not manufactures:
            # Some builds use a single explicit signal purchase label.
            self.button("信号弹")
        else:
            self.click(min(manufactures, key=lambda button: button["point"][1])["point"], state)
        state = self.wait(lambda s: any(i["content_id"] == "item.signal" for i in s.get("items", {}).values()),
                          "crafted a physical signal for gold", 7)
        self.press(ESC)
        signal = next(i for i in state["items"].values() if i["content_id"] == "item.signal")
        if signal["location"] == "bag":
            return
        x, _, z = signal["position"]
        pickup = (math.floor(x), math.floor(z))
        current = self.field()["cell"]
        if math.dist(current, pickup) > 1.4:
            self.follow((current[0], pickup[1]), pickup)
        self.press("E")
        self.wait(lambda s: s.get("items", {}).get(signal["id"], {}).get("location") == "bag",
                  "picked up the paid physical signal at the depot", 7)

    def camp_bearing(self, state):
        camp = state["camp"]
        if not camp["visible"]:
            return None
        flag = camp.get("flag_screen", camp["screen"] if camp.get("flag", False) else [])
        if self.field_point(flag, state):
            return flag
        cell = tuple(camp["cell"])
        direct = self.visible_target(cell, state)
        if direct:
            return direct["screen"]
        # A foreground ridge can cover the camp's screen point. From the open
        # corridor the pistol line also reaches it through ground beyond the camp.
        x, z = cell
        tiles = self.cells(state)
        site, previous = tiles.get(cell), tiles.get((x - 1, z))
        if not site or not previous or abs(state["player"][2] - z - .5) > .22:
            return None
        center_x, center_y = site["screen"]
        spacing = center_x - previous["screen"][0]
        beyond = (center_x + 2 * spacing, center_y)
        return beyond if self.field_point(beyond, state) else None

    def destroy_camp(self):
        state = self.field()
        if state["camp_destroyed"]:
            return state
        if state["hp"] <= 3 and self.threats(state, 2.0):
            self.dodge()
        current = self.field()["cell"]
        self.follow((current[0], 120), SIEGE_BUFFER)
        # Put the fallback line on the near side before taking shots at the camp.
        self.build("tower", ((30, 120), (31, 119), (31, 121), (30, 121), (32, 119), (32, 120)),
                   limit=8, strict=False)
        self.follow((31, 121))
        self.build("wall", ((32, 122), (32, 121)), limit=2, strict=False)
        self.follow(SIEGE_BUFFER)
        # Use the northern flank of the boulder at [34,122]. Same on recipe 1.
        self.follow((33, 120))
        self.build("tower", ((35, 122), (35, 121), (34, 120), (35, 120), (33, 119)),
                   limit=8, strict=False)
        for _ in range(5):
            state = self.field()
            if state["camp_destroyed"]:
                self.record("destroyed camp by normal fire and paid towers", state)
                return state
            self.follow((35, 120), (35, 122), CAMP_APPROACH)
            for _ in range(30):
                state = self.field()
                if state["camp_destroyed"]:
                    self.record("destroyed camp by normal fire and paid towers", state)
                    return state
                if self.threats(state, 2.25):
                    self.follow((35, 122), (35, 120), (33, 120), SIEGE_BUFFER)
                    for _ in range(8):
                        state = self.field()
                        if not self.threats(state, 4.0):
                            break
                        if state["hp"] <= 5 and self.threats(state, 1.4):
                            self.dodge()
                        else:
                            self.fight_visible(state)
                    current = self.field()["cell"]
                    self.follow((current[0], 120), (33, 120))
                    break
                target = self.camp_bearing(state)
                if target is None:
                    raise RuntimeError(f"Camp is not physically visible or aimable from {state['cell']}")
                self.click(target, state, .47)
                self.fresh(state)
            else:
                break
        raise RuntimeError(f"Native fire did not destroy camp: {self.field()['camp']}")

    def northern_route(self, landing=None):
        state = self.field()
        if state["map_seed"] not in WEST_ROUTES:
            raise RuntimeError(f"No surveyed normal-input west route for map seed {state['map_seed']}")
        west, middle, bend, north = WEST_ROUTES[state["map_seed"]]
        self.return_to_spawn()
        waypoints = ((31, 118), (west, 118), (west, 96), (middle, 96),
                     (middle, 64), (bend, 64), (bend, 36), (north, 36))
        end = ((north, landing[1]), landing) if landing else ((north, 11), (31, 11), (31, 5))
        self.follow(*waypoints, *end)

    @staticmethod
    def threats(state, radius):
        return [enemy for enemy in state["enemies"] if math.dist(state["player"], enemy["position"]) < radius]

    def dodge(self):
        state = self.field()
        x, y, z = state["player"]
        options = []
        cells = self.cells(state)
        threats = self.threats(state, 5.0)
        for dx, dz, key in ((-1, 0, "A"), (0, -1, "W"), (1, 0, "D"), (0, 1, "S")):
            here = (state["cell"][0] + dx, state["cell"][1] + dz)
            if cells.get(here, {}).get("walk"):
                nearest = min((math.dist((x + dx, y, z + dz), enemy["position"]) for enemy in threats), default=5)
                options.append((nearest, key))
        if options:
            self.press(max(options)[1], .23)

    def fight_visible(self, state, center=None):
        player = state["player"]
        targets = [(enemy, self.actor_bearing(enemy, state)) for enemy in self.threats(state, 3.8)]
        targets = [(enemy, point) for enemy, point in targets if point is not None]
        if center:
            targets.sort(key=lambda pair: math.hypot(pair[0]["position"][0] - center[0] - .5,
                                                     pair[0]["position"][2] - center[1] - .5))
        else:
            targets.sort(key=lambda pair: math.dist(player, pair[0]["position"]))
        if targets:
            self.click(targets[0][1], state, .25)
        else:
            time.sleep(.20)

    def actor_bearing(self, enemy, state):
        x, _, z = enemy["position"]
        player_x, _, player_z = state["player"]
        width = state["viewport"][0]
        pixels_per_cell = width / 10.8
        pitch = math.hypot(14, 10)
        direct = (enemy["screen"][0], enemy["screen"][1] + .39 * pixels_per_cell * 10 / pitch)
        cell = (math.floor(x), math.floor(z))
        if self.visible_target(cell, state) and self.field_point(direct, state):
            return direct
        if math.floor(player_z) == cell[1] == 122 and 35.5 <= player_x < x < 41.5:
            end_z = player_z + (z - player_z) * (41.5 - player_x) / (x - player_x)
            if 122.08 < end_z < 122.92:
                beyond = (direct[0] + (41.5 - x) * pixels_per_cell,
                          direct[1] + (end_z - z) * pixels_per_cell * 14 / pitch)
                if self.field_point(beyond, state):
                    return beyond
        return direct if self.field_point(direct, state) else None

    def helicopter(self, base, tier_three=False):
        current = self.field()["cell"]
        if math.dist(current, base) > 2:
            self.return_to_spawn()
        self.craft_signal(base)
        self.button("电台", True)
        state = self.wait(lambda s: bool(s.get("events", {}).get("event_id")), "radio allocated one landing and its pioneers", 7)
        landing = tuple(state["events"]["landing"])
        if landing == (34, 110):
            current = state["cell"]
            self.follow((current[0], 122), (31, 122), (31, 118), (32, 118), (32, 110), landing)
        elif landing == (33, 24) and tier_three:
            self.northern_route(landing=landing)
        else:
            raise RuntimeError(f"No surveyed landing approach for {landing}")
        west, north = landing
        preference = tuple((west + x, north + z) for x, z in ((-2, 0), (2, 0), (-2, -1), (2, 1), (0, -2), (0, 2)))
        self.build("tower", preference, limit=12, strict=False)
        state = self.press("F")
        if state.get("events", {}).get("flight") != "DEFENDING":
            state = self.wait(lambda s: s.get("events", {}).get("flight") == "DEFENDING", "first flare started real defense", 6)
        else:
            self.record("first flare started real defense", state)
        first_signal = state["events"]["first_signal"]
        receipt_count = state["receipts"]
        self.screenshot(f"tier-{state['tier']}-defending")
        deadline = time.monotonic() + 170
        while time.monotonic() < deadline:
            state = self.field()
            flight = state["events"]["flight"]
            if flight == "BOARDING_WINDOW":
                assert state["events"]["hold"] >= 12000 and state["tick"] >= first_signal + 12000
                self.record("actual 120 second defense completed", state)
                self.screenshot(f"tier-{state['tier']}-helicopter")
                for _ in range(6):
                    state = self.state()
                    if state["phase"] == "SHELTER" and state["receipts"] == receipt_count + 1:
                        self.record("held E on landing core and received one committed extraction", state)
                        return state
                    if state["phase"] != "FIELD" or state["events"]["flight"] != "BOARDING_WINDOW":
                        break
                    self.key("E", 3.22)
                    time.sleep(.27)
                raise RuntimeError(f"Normal E boarding did not commit: {self.state()['message']}")
            if flight != "DEFENDING":
                raise RuntimeError(f"Defense ended unexpectedly with {flight}: {state['message']}")
            if state["hp"] <= 5 and self.threats(state, 1.55) and math.dist(state["cell"], landing) < 3:
                self.dodge()
                state = self.field()
            self.fight_visible(state, landing)
        raise RuntimeError("Native defense did not reach its boarding window in real time")

    def rush_camp(self):
        self.southern_gold(15)
        self.return_to_spawn()
        self.follow((31, 121))
        self.build("wall", ((32, 122),), strict=False)
        self.follow((31, 120), (33, 120))
        self.build("tower", ((35, 121), (35, 122), (35, 120), (34, 120)), limit=2)
        first_shot = True
        for pass_number in range(8):
            state = self.field()
            if state["camp_destroyed"]:
                self.record("visible camp siege completed with paid cover and normal fire", state)
                return state
            x = state["cell"][0]
            self.follow((x, 120), (35, 120), (35, 122))
            self.axis(36, 0, .20)
            for _ in range(26):
                state = self.field()
                if state["camp_destroyed"]:
                    self.record("visible camp siege completed with paid cover and normal fire", state)
                    return state
                if self.threats(state, 2.45):
                    break
                target = self.camp_bearing(state)
                if target is None:
                    raise RuntimeError(f"Early siege cannot see and aim at camp from {state['cell']}")
                self.click(target, state, .30)
                aimed = self.fresh(state)
                if first_shot:
                    self.record(f"camp bearing selects actual world cell {aimed.get('selected')}", aimed)
                    first_shot = False
            self.follow((35, 122), (35, 120), (33, 120))
            self.record(f"retreated behind actual defenses after camp approach {pass_number + 1}")
            for _ in range(12):
                state = self.field()
                if not self.threats(state, 3.8):
                    break
                if self.threats(state, 1.45):
                    self.dodge()
                else:
                    self.fight_visible(state)
            if self.field()["gold"] >= 5:
                self.build("tower", ((35, 120), (34, 120), (33, 120), (32, 119)), limit=2, strict=False)
        raise RuntimeError(f"Early camp rush did not finish: {self.field()['camp']}")

    def demon(self, rush=False):
        before = self.rush_camp() if rush else self.destroy_camp()
        camp_tick = before["events"]["camp_tick"]
        self.record("300 second post-camp observation started", before)
        deadline = time.monotonic() + 370
        if rush:
            self.return_to_spawn()
            self.build("tower", ((32, 121), (32, 122), (33, 122)), limit=2, strict=False)
            self.start_base()
        warned = False
        birth = None
        while time.monotonic() < deadline:
            state = self.field()
            events = state["events"]
            if not warned and events["demon"] != "WAIT":
                assert events["warning_tick"] >= camp_tick + 30000
                self.record("natural demon warning at or after 300 seconds", state)
                warned = True
            born = state["combat"].get("waves", {}).get("demon", {}).get("spawned", 0)
            if born and birth is None:
                assert warned and born == 1
                self.record("one actual demon actor was registered by the natural wave", state)
                self.screenshot("one-demon-born")
                birth = time.monotonic()
            if birth is not None:
                exchange = state.get("demon_exchange", state["combat"].get("demon_exchange", {}))
                if exchange.get("vs_enemy_hits", 0) or exchange.get("from_enemy_hits", 0):
                    self.record(f"naturally observed third-party demon exchange {exchange}", state)
                    return
                if time.monotonic() - birth > 60:
                    self.record("one demon born; third-party damage was not observed during the subsequent 60s", state)
                    return
            self.fight_visible(state)
        if birth is not None:
            self.record("one demon born; completed observation without evidence of third-party hits")
            return
        raise RuntimeError("No natural demon birth within 370 real seconds after destroying the camp")

    def bank_wait(self, amount):
        deadline = time.monotonic() + 150
        while time.monotonic() < deadline:
            state = self.field()
            if state["gold"] >= amount:
                return
            self.fight_visible(state)
        raise RuntimeError(f"Lawful production did not save {amount} gold in time")

    def panel_click(self, find):
        for _ in range(16):
            state = self.field()
            button = find(state["buttons"])
            if not button or button["disabled"]:
                raise RuntimeError(f"Required panel action unavailable: {state['message']}")
            x, y = button["point"]
            height = state["viewport"][1]
            if 25 < x < 550 and 250 < y < height - 145:
                self.click((x, y), state)
                return self.fresh(state)
            self.pointer((510, height * .56), state)
            delta = 120 if y < 250 else -120
            user32.mouse_event(0x0800, 0, 0, delta & 0xFFFFFFFF, 0)
            time.sleep(.17)
        raise RuntimeError("Could not bring the requested control into the panel's scroll area")

    def paid_research(self, pool, price, label, stat):
        self.bank_wait(price)
        before = self.field()
        self.button("研究", True)
        self.wait(lambda s: s.get("panel"), "opened ordinary defense, personal, and economy research", 5)

        def purchase(buttons):
            payments = sorted((b for b in buttons if b["label"].startswith("研究 ·")),
                              key=lambda b: b["point"][1])
            return payments[pool] if len(payments) == 3 and payments[pool]["label"] == f"研究 · {price} 金" else None

        self.panel_click(purchase)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"].startswith(label + " ")), None))
        state = self.wait(lambda s: s["stats"].get(stat, 0) == before["stats"].get(stat, 0) + 1,
                          f"paid {price} gold and chose {label}", 5)
        assert state["gold"] < before["gold"]
        self.press(ESC)

    def take_site(self, content, copies):
        def count(state):
            owned = [i for i in state.get("items", {}).values() if i["content_id"] == content and i["location"] == "bag"]
            return len({i["source_id"] or i["id"] for i in owned})

        before = count(self.field())
        for _ in range(copies + 3):
            state = self.press("E")
            if count(state) >= before + copies:
                self.record(f"collected {copies} distinct {content} items via native E", state)
                return
        raise RuntimeError(f"Could not take {copies} {content} from the actual site at {self.field()['cell']}")

    def card_target(self, label, item_id, cell, drag=False):
        if not self.field()["panel"]:
            self.press("B")
        state = self.field()
        item_button = next((b for b in state["buttons"] if b["label"] == label and not b["disabled"]), None)
        target = self.visible_target(cell, state)
        if not item_button or not target or target["screen"][0] < 555:
            raise RuntimeError(f"Cannot apply {label} to visible target {cell}")
        if drag:
            start = item_button["point"]
            end = target["screen"]
            self.pointer(start, state)
            user32.mouse_event(2, 0, 0, 0, 0)
            try:
                for t in (.22, .52, 1):
                    self.pointer(tuple(a + (b - a) * t for a, b in zip(start, end)), state)
            finally:
                user32.mouse_event(4, 0, 0, 0, 0)
        else:
            self.click(item_button["point"], state)
            self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "选择落点"), None))
            state = self.field()
            self.click(self.visible_target(cell, state)["screen"], state)
        return self.wait(lambda s: s.get("items", {}).get(item_id, {}).get("location") != "bag",
                         f"{'dragged' if drag else 'placed'} {label} at {cell}", 6)

    def fire_square(self):
        state = self.field()
        cells = self.cells(state)
        for cell, tile in sorted(cells.items(), key=lambda pair: math.dist(pair[0], state["cell"])):
            if tile["tower"] or tile["building"] or tile["c"] == state["cell"] or not self.visible_target(cell, state):
                continue
            for dx, dz in ((1, 0), (0, -1), (0, 1), (-1, 0)):
                start_x, start_z = cell[0] + dx, cell[1] + dz
                for side in (-1, 1):
                    square = ((start_x, start_z), (start_x + dx, start_z + dz),
                              (start_x - dz * side, start_z + dx * side),
                              (start_x + dx - dz * side, start_z + dz + dx * side))
                    probes = [self.visible_target(p, state) for p in square]
                    if all(p and p["screen"][0] > 555 and p["kind"] in {"soil", "ground"}
                           and not p["building"] and abs(p["h"] - tile["h"]) < .05 for p in probes):
                        return cell, square
        raise RuntimeError(f"No visible same-platform square available at {state['cell']}")

    def craft_route(self):
        # Exact seed-12 legal card draws. No shard-source state is injected.
        for _ in range(6):
            self.southern_gold(20, production=True)
            current = self.field()["cell"]
            self.follow((current[0], 122), SPAWN)
            self.build("base", ((29, 121), (30, 122), (30, 120), (31, 121), (31, 123), (29, 123), (28, 121)))
        for pool, price, label, stat in TECH_PLAN:
            self.paid_research(pool, price, label, stat)
        assert self.field()["stats"]["speed"] == 3
        self.follow((31, 118), (23, 118), (23, 116), (20, 116))
        self.take_site("form.extractor", 1)
        self.follow((23, 116), (23, 118), (32, 118), (32, 107), (35, 107))
        self.take_site("form.extractor", 1)
        self.follow((32, 107), (32, 110), (23, 110), (23, 103), (21, 103))
        self.take_site("form.extractor", 1)
        self.follow((23, 103), (23, 110), (32, 110), (32, 98), (35, 98))
        self.take_site("form.extractor", 1)

        self.button("制造", True)
        self.wait(lambda s: s.get("panel"), "opened manufacturer with four real extractor sources and speed III", 5)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "制造 · 10 金" and not b["disabled"]), None))
        state = self.wait(lambda s: any(i["content_id"] == "form.extractor" and i["kind"] == "form" and i["location"] == "bag"
                                       for i in s.get("items", {}).values()), "paid for a physical extractor form card", 5)
        form_id = next(i["id"] for i in state["items"].values() if i["kind"] == "form")
        self.press(ESC)
        tower = self.build("tower", ((35, 97), (34, 98), (35, 99)))[0]
        state = self.card_target("捞钱塔", form_id, tower)
        assert form_id not in state["items"]
        self.screenshot("paid-extractor-form")
        self.press(ESC)

        self.follow((32, 98), (32, 97), (28, 97))
        self.take_site("module.fire", 4)
        host, square = self.fire_square()
        assert self.build("tower", (host,))[0] == host
        for cell in square:
            item_id = next(i["id"] for i in self.field()["items"].values() if i["content_id"] == "module.fire" and i["location"] == "bag")
            state = self.card_target("火", item_id, cell, drag=True)
            assert state["items"][item_id]["location"] == "deployed"
        self.press(ESC)
        state = self.field()
        summary = self.cells(state)[host].get("structure", {})
        if "groups" in summary:
            assert summary["groups"].get("fire") == "square"
        self.record("four distinct fire modules were dragged onto a connected same-platform square", state)
        self.screenshot("fire-square")
        self.follow((32, 97), (32, 101), (36, 101))
        self.take_site("element.fire", 2)
        self.follow((32, 101), (32, 112), (29, 112))
        self.take_site("element.fire", 2)
        self.record("completed four-source fire identification with its physical module group deployed")

    def enter_higher_tiers(self, expedition, receipt_count):
        for tier in range(self.field()["tier"] + 1, 4):
            state = self.field()
            if (not state["camp_destroyed"] and state["hp"] >= 8 and state["combat"].get("garrison", 0) < 5
                    and math.dist(state["cell"], SPAWN) <= 1):
                self.rush_camp()
            else:
                self.destroy_camp()
            self.northern_route()
            self.press("E")
            state = self.wait(lambda s: s["phase"] == "FIELD" and s["tier"] == tier and not s.get("held"),
                              f"north station enters tier {tier}", 30)
            assert state["expedition"] == expedition and state["receipts"] == receipt_count

    def run(self, stage, resume):
        state = self.deploy(resume=resume)
        expedition = state["expedition"]
        map_id = state["map"]
        if stage == "north":
            self.enter_higher_tiers(expedition, state["receipts"])
            return
        if stage == "rush_demon":
            self.demon(rush=True)
            return
        if stage == "craft":
            self.rush_camp()
            self.return_to_spawn()
            self.build("tower", ((32, 121), (32, 122)), limit=2, strict=False)
            self.start_base()
            self.craft_route()
            return
        base = self.start_base()
        if stage == "demon":
            self.southern_gold(20, production=True)
            current = self.field()["cell"]
            self.follow((current[0], 122), SPAWN)
            self.build("base", ((30, 122), (31, 121), (29, 123)))
            self.bank_wait(72)
            self.demon()
            return
        if stage == "evac":
            self.southern_gold(15, production=True)
            self.destroy_camp()
        else:
            # The first campaign sortie takes the stop-loss route without
            # disturbing the camp. Ordinary production pays for its fort.
            self.southern_gold(20, production=True)
            current = self.field()["cell"]
            self.follow((current[0], 122), SPAWN)
            self.build("base", ((31, 121), (30, 122), (29, 123)))
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= 55,
                      "two legal bases funded the live-camp evacuation defense", 110)
        archived = self.helicopter(base)
        assert archived["run"]["expedition"] == expedition and archived["run"]["tier"] == 1
        self.close()
        self.start()
        self.button("出击   →", True)
        state = self.wait(lambda s: s["phase"] == "FIELD" and not s.get("held"), "Windows restart continues same tier on a new map", 30)
        assert state["expedition"] == expedition and state["map"] != map_id and state["tier"] == 1 and not state["camp_destroyed"]
        if stage != "campaign":
            return
        self.enter_higher_tiers(expedition, 1)
        base = self.start_base()
        self.destroy_camp()
        result = self.helicopter(base, tier_three=True)
        assert result["run"]["tier"] == 3 and result["run"]["expedition"] == expedition and result["receipts"] == 2
        self.record("campaign closed after two real helicopter commits and two north-station transfers", result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe")
    parser.add_argument("evidence")
    parser.add_argument("--profile", required=True)
    parser.add_argument("--stage", choices=("early", "evac", "demon", "rush_demon", "campaign", "north", "craft"), default="evac")
    parser.add_argument("--resolution", default="1280x720")
    parser.add_argument("--frame-capture", type=Path)
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()
    driver = Campaign(args.exe, args.evidence, args.profile, args.resolution, args.frame_capture)
    try:
        driver.run(args.stage, args.resume)
    except Exception:
        if driver.hwnd and driver.process.poll() is None:
            driver.record("failure")
        raise
    finally:
        driver.close()
