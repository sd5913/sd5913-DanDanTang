"""Play the isolated Windows release using only its ordinary mouse and keys."""

import argparse
import hashlib
import json
import math
import os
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
SOUTH_BANKS = ((31, 122), (29, 122), (27, 122), (25, 122), (23, 122), (21, 122), (31, 120), (31, 118))
SIEGE_REAR = ((29, 120), (30, 119), (30, 120), (31, 119), (31, 121))
SIEGE_FRONT = ((33, 119), (33, 120), (34, 119), (32, 119), (32, 120), (33, 121), (35, 121))
SIEGE_REINFORCEMENTS = ((28, 121), (27, 122), (29, 121), (31, 120), (32, 118), (30, 118), (31, 117))
SIEGE_GUN = (35, 122)
SIEGE_SAFE = (28, 120)
COST = {"tower": 5, "base": 20, "wall": 5}
BUILD_KEY = {"tower": "T", "base": "U", "wall": "Y"}
ESC = 0x1B
TECH_PLAN = (
    (2, 50, "基地生产", "production"),
    (1, 50, "生命", "health"),
    (0, 50, "塔攻速", "speed"),
    (2, 100, "基地生产", "production"),
    (1, 100, "生命", "health"),
    (0, 100, "塔攻速", "speed"),
    (0, 150, "塔攻速", "speed"),
)


def prepare_qa_checkpoint(path, profile):
    if not profile.isascii() or not profile.isidentifier() or len(profile) > 72:
        raise ValueError("A new isolated QA identifier is required for this checkpoint branch")
    raw = path.resolve(strict=True).read_bytes()
    envelope = json.loads(raw)
    payload = envelope["payload"]
    state = json.loads(payload)
    if (envelope.get("record_type") != "estd-native-profile" or state.get("phase") != "FIELD"
            or not state["run"]["camp_destroyed"] or state["run"]["hp"] <= 0
            or hashlib.sha256(payload.encode()).hexdigest() != envelope["sha256"]):
        raise ValueError("The supplied file is not a healthy checksum-verified native camp checkpoint")
    destination = Path(os.environ["APPDATA"]) / "ESTD-Native" / "qa" / profile
    destination.mkdir(parents=True)
    with (destination / "profile-a.json").open("xb") as slot:
        slot.write(raw)
    print(f"Isolated checkpoint branch starts at {state['run']['map_instance_id']} "
          f"tick {state['run']['tick']} SHA-256 {hashlib.sha256(raw).hexdigest()}", flush=True)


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
        entry = self.cells(state).get(cell)
        if entry is None or entry["kind"] != "soil":
            return False
        if state["mode"] != "fire":
            state = self.press(ESC)
        center_x, center_y = entry["screen"]
        scale = state["viewport"][0] / 10.8
        vertical = scale * 10 / math.hypot(14, 10)
        # Ground-center projection can be hidden by the near face of soil.
        # Aim at its visible raised face and confirm the actual selected cell.
        points = [(center_x, center_y - vertical * height) for height in (.90, 1.10, .68, 1.28)]
        if self.visible_target(cell, state):
            points.insert(0, (center_x, center_y))
        for point in points:
            if not self.field_point(point, state):
                continue
            if point != (center_x, center_y):
                self.pointer(point, state)
                state = self.fresh(state)
                if tuple(state["selected"]) != cell:
                    continue
            self.click(point, state, min(3.4, .22 + .19 * math.ceil(entry["hp"])))
            time.sleep(.10)
            after_state = self.fresh(state)
            after = self.cells(after_state).get(cell, {})
            if after.get("kind") == "ground" or after.get("hp", math.inf) < entry["hp"]:
                return True
            state = after_state
        return False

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
            self.key(key, min(.82, max(.037, abs(error) / rate)))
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
            height_pixels = state["viewport"][0] / 10.8 * 10 / math.hypot(14, 10)
            candidates = [cell for cell in state["cells"] if cell["kind"] == "soil" and cell["hp"] <= 5
                          and cell["c"] != state["cell"]
                          and (self.field_point(cell["screen"], state) or self.field_point(
                              (cell["screen"][0], cell["screen"][1] - height_pixels), state))]
            candidates.sort(key=lambda cell: (math.dist(state["cell"], cell["c"]), cell["aims_at"] != cell["c"]))
            if not any(self.mine_cell(tuple(cell["c"])) for cell in candidates[:7]):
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
            except RuntimeError as error:
                if self.state()["phase"] != "FIELD":
                    raise
                self.record(f"ore bank {(x, z)} route interrupted: {error}")
                continue
            self.record(f"surveyed ore bank {(x, z)}")
            if self.mine_visible(minimum):
                return
        if production:
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= minimum, f"paid production reaches {minimum} gold", 75)
            return
        raise RuntimeError(f"Could not mine {minimum} gold from the southern banks")

    def build(self, kind, preferred, limit=1, strict=True, ordered=False):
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
                           and self.field_point(cell["screen"], state)
                           and (not ordered or tuple(cell["c"]) in preferred)]
                if ordered:
                    choices.sort(key=lambda cell: preferred.index(tuple(cell["c"])))
                else:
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

    @staticmethod
    def carried(state, content):
        return [i for i in state["items"].values() if i["content_id"] == content and i["location"] == "bag"]

    def craft_supply(self, base, content, price, wanted=1):
        while len(self.carried(self.field(), content)) < wanted:
            self.buy_supply(base, content, price)

    def buy_supply(self, base, content, price):
        state = self.field()
        if state["gold"] < price:
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= price, f"production funded {content}", 35)
        current = self.field()["cell"]
        if math.dist(current, base) > 2:
            self.return_to_spawn()
        known = set(self.field()["items"])
        self.button("制造", True)
        state = self.wait(lambda s: s.get("panel"), "opened normal workshop", 5)
        manufactures = [button for button in state["buttons"] if
                        button["label"] == f"制造 · {price} 金" and not button["disabled"]]
        if not manufactures:
            raise RuntimeError(f"No available {price} gold manufacturing button for {content}")
        self.click(min(manufactures, key=lambda button: button["point"][1])["point"], state)
        state = self.wait(lambda s: any(i["content_id"] == content and identifier not in known
                                       for identifier, i in s.get("items", {}).items()),
                          f"crafted a physical {content} for {price} gold", 7)
        self.press(ESC)
        supply = next(i for identifier, i in state["items"].items()
                      if i["content_id"] == content and identifier not in known)
        if supply["location"] == "bag":
            return
        x, _, z = supply["position"]
        pickup = (math.floor(x), math.floor(z))
        current = self.field()["cell"]
        if math.dist(current, pickup) > 1.4:
            self.follow((current[0], pickup[1]), pickup)
        self.press("E")
        self.wait(lambda s: s.get("items", {}).get(supply["id"], {}).get("location") == "bag",
                  f"picked up the paid physical {content} at the depot", 7)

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

    def dodge(self, bounds=None, fire=False):
        state = self.field()
        x, y, z = state["player"]
        options = []
        cells = self.cells(state)
        threats = self.threats(state, 5.0)
        for dx, dz, key in ((-1, 0, "A"), (0, -1, "W"), (1, 0, "D"), (0, 1, "S")):
            here = (state["cell"][0] + dx, state["cell"][1] + dz)
            if bounds and not (bounds[0] <= here[0] <= bounds[1] and bounds[2] <= here[1] <= bounds[3]):
                continue
            if cells.get(here, {}).get("walk"):
                second = (here[0] + dx, here[1] + dz)
                second_in_bounds = not bounds or (bounds[0] <= second[0] <= bounds[1] and bounds[2] <= second[1] <= bounds[3])
                reach = 2 if cells.get(second, {}).get("walk") and second_in_bounds else 1
                nearest = min((math.dist((x + dx * reach, y, z + dz * reach), e["position"]) for e in threats), default=5)
                options.append((nearest, key, reach))
        if options:
            _, key, reach = max(options)
            if fire and threats:
                enemy = min(threats, key=lambda e: math.dist(state["player"], e["position"]))
                aim = self.actor_bearing(enemy, state)
                if aim:
                    self.pointer(aim, state)
                    user32.mouse_event(2, 0, 0, 0, 0)
                    try:
                        self.press(key, .38 if reach == 2 else .23)
                    finally:
                        user32.mouse_event(4, 0, 0, 0, 0)
                    return
            self.press(key, .39 if reach == 2 else .23)
        elif fire:
            self.fight_visible(state)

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
        self.craft_supply(base, "item.signal", 5)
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
        state = self.field()
        if state["camp_destroyed"]:
            return state
        visible_towers = sum(c.get("structure", {}).get("kind") == "tower" for c in state["cells"])
        continuing_fort = visible_towers >= 3 and state["combat"]["departed"] > 0
        if continuing_fort:
            self.record("resumed existing paid siege field without duplicating the fort", state)
        else:
            self.southern_gold(75)
            self.return_to_spawn()
            self.follow((31, 120))
            self.build("tower", SIEGE_REAR, limit=len(SIEGE_REAR), ordered=True)
            self.follow((35, 120))
            self.build("tower", SIEGE_FRONT, limit=len(SIEGE_FRONT), ordered=True, strict=False)
            if not self.place_forward_and_withdraw():
                raise RuntimeError("The initial straight-line siege tower is still obstructed")
        state = self.field()
        self.record("paid camp firing tower activated and withdrew behind the western defense", state)
        next_rearm = state["tick"] if continuing_fort else state["tick"] + 2200
        needs_explosives = continuing_fort and state["camp"]["hp"] <= state["camp"]["max_hp"] * .5
        deadline = time.monotonic() + 190
        while time.monotonic() < deadline:
            state = self.field()
            if state["camp_destroyed"]:
                self.record("paid camp siege completed with ordinary active defense", state)
                self.native_checkpoint(state)
                return state
            if self.threats(state, 2.6):
                self.dodge(bounds=(26, 34, 118, 125), fire=True)
                continue
            status = state["combat"]
            if needs_explosives and state["gold"] >= 52 and not self.threats(state, 3.8):
                self.siege_explosives()
                needs_explosives = False
                next_rearm = self.field()["tick"]
                continue
            loaded = len(self.carried(state, "item.explosive")) >= 2
            calm_rest = status["phase"] == "rest" and status["rest_in"] > 650
            if (state["gold"] >= 5 and state["tick"] >= next_rearm
                    and (calm_rest or loaded)):
                next_rearm = state["tick"] + 2100
                x = state["cell"][0]
                self.follow((x, 120), (35, 120))
                state = self.field()
                gun = self.cells(state).get(SIEGE_GUN, {})
                self.record(f"rearm tile {SIEGE_GUN} existing={bool(gun.get('building'))}, "
                            f"aim={gun.get('aims_at')}, site={gun.get('tower')}", state)
                if "单位" in gun.get("tower", ""):
                    self.clear_forward_tile()
                    state = self.field()
                    blocked = self.cells(state).get(SIEGE_GUN, {}).get("tower", "")
                    needs_explosives = "单位" in blocked and not self.carried(state, "item.explosive")
                placed = self.place_forward_and_withdraw()
                if placed:
                    continue
                state = self.field()
                if (not placed and not self.threats(state, 3.0)
                        and ((state["combat"]["phase"] == "rest" and state["combat"]["rest_in"] > 1350)
                             or self.carried(state, "item.explosive"))):
                    self.follow((35, 122))
                    self.axis(36, 0, .23)
                    state = self.field()
                    for _ in range(2):
                        if self.camp_bearing(state) or self.threats(state, 2.7):
                            break
                        state = self.fresh(state)
                    if state["combat"]["rest_in"] > 1050 or self.carried(state, "item.explosive"):
                        volley_deadline = time.monotonic() + 2.4
                        while time.monotonic() < volley_deadline and not self.threats(state, 2.35):
                            aim = self.camp_bearing(state)
                            if not aim or state["camp_destroyed"]:
                                break
                            if self.carried(state, "item.explosive") and self.throw_at(aim, tuple(state["camp"]["cell"])):
                                time.sleep(.55)
                            else:
                                self.click(aim, state, .31)
                            state = self.fresh(state)
                        self.record("normal fight from a long real garrison rest", state)
                        if state["camp_destroyed"]:
                            self.native_checkpoint(state)
                    self.follow((35, 122), (35, 120), SIEGE_SAFE)
                else:
                    self.follow(SIEGE_SAFE)
                continue
            if state["gold"] >= 5:
                available = tuple(c for c in SIEGE_REINFORCEMENTS if (tile := self.visible_target(c, state))
                                  and not tile["tower"] and not tile["building"] and c != tuple(state["cell"]))
                if available:
                    self.build("tower", available, strict=False, ordered=True)
                    continue
            self.fight_visible(state)
        raise RuntimeError(f"Paid camp siege did not finish: {self.field()['camp']}")

    def place_forward_and_withdraw(self):
        state = self.field()
        tile = self.visible_target(SIEGE_GUN, state)
        if not tile or tile["tower"] or tile["building"] or state["gold"] < 5:
            return False
        state = self.press("T")
        tile = self.visible_target(SIEGE_GUN, state)
        if not tile or tile["tower"] or tile["building"]:
            self.press(ESC)
            return False
        self.click(tile["screen"], state)
        self.key("A", 1.28)
        after = self.fresh(state)
        self.record("submitted the forward tower and withdrew immediately", after)
        if after["phase"] == "FIELD" and after["mode"] != "fire":
            self.press(ESC)
        self.follow(SIEGE_SAFE)
        return True

    def siege_explosives(self):
        state = self.field()
        if len(self.carried(state, "item.explosive")) >= 4:
            return
        bases = [tuple(c["c"]) for c in state["cells"] if c.get("structure", {}).get("kind") == "base"
                 and math.dist(state["cell"], c["c"]) <= 2]
        if not bases:
            bases = self.build("base", ((28, 119), (29, 120), (27, 120), (29, 119)))
        self.craft_supply(bases[0], "item.explosive", 8, wanted=4)

    def throw_at(self, point, cell):
        state = self.field()
        self.pointer(point, state)
        state = self.fresh(state)
        if tuple(state["selected"]) != cell:
            return False
        before = len(self.carried(state, "item.explosive"))
        after = self.press("G")
        if after["phase"] == "FIELD" and after["mode"] == "explosive_target":
            try:
                self.pointer(point, after)
                armed = self.fresh(after)
                if tuple(armed["selected"]) != cell:
                    return False
                self.click(point, armed)
                after = self.fresh(armed)
            finally:
                current = self.state()
                if current["phase"] == "FIELD" and current["mode"] == "explosive_target":
                    self.press(ESC)
        if after["phase"] != "FIELD" or len(self.carried(after, "item.explosive")) != before - 1:
            return False
        self.record(f"threw an earned explosive at actual target {cell}", after)
        return True

    def clear_forward_tile(self):
        for _ in range(8):
            state = self.field()
            gun = self.cells(state).get(SIEGE_GUN, {})
            if "单位" not in gun.get("tower", "") or self.threats(state, 1.25):
                return
            if (self.carried(state, "item.explosive") and gun.get("screen") and self.field_point(gun["screen"], state)
                    and self.throw_at(gun["screen"], SIEGE_GUN)):
                time.sleep(.53)
            else:
                self.fight_visible(state, SIEGE_GUN)

    def native_checkpoint(self, state):
        if getattr(self, "last_checkpoint_map", "") == state["map"]:
            return
        self.key(0x74)  # F5
        folder = Path(os.environ["APPDATA"]) / "ESTD-Native" / "qa" / self.profile
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            candidates = []
            for path in folder.glob("profile-?.json"):
                try:
                    raw = path.read_bytes()
                    envelope = json.loads(raw)
                    payload = envelope["payload"]
                    snapshot = json.loads(payload)
                    run = snapshot["run"]
                    if (hashlib.sha256(payload.encode()).hexdigest() == envelope["sha256"]
                            and snapshot["phase"] == "FIELD" and run["map_instance_id"] == state["map"]
                            and run["camp_destroyed"] and run["hp"] > 0 and run["tick"] >= state["tick"]):
                        candidates.append((envelope["revision"], raw, path.name))
                except (OSError, ValueError, KeyError):
                    continue
            if candidates:
                revision, raw, slot = max(candidates, key=lambda item: item[0])
                artifact = self.evidence / f"{self.profile}-tier-{state['tier']}-camp-r{revision}.json"
                artifact.write_bytes(raw)
                digest = hashlib.sha256(raw).hexdigest()
                self.record(f"F5 committed {slot}; verified copy {artifact.name}, SHA-256 {digest}")
                self.last_checkpoint_map = state["map"]
                return
            time.sleep(.10)
        raise RuntimeError("Native F5 checkpoint did not commit on the actual demolished map")

    def secure_camp(self):
        state = self.field()
        if not state["camp_destroyed"]:
            raise RuntimeError("Cannot secure an unfinished camp assault")
        self.native_checkpoint(state)
        if state["cell"][0] >= 35 and state["cell"][1] == 122:
            self.follow((35, 122), (35, 120), SIEGE_SAFE)
        deadline = time.monotonic() + 65
        quiet_from = None
        while time.monotonic() < deadline:
            state = self.field()
            local = self.threats(state, 5.1)
            if local:
                quiet_from = None
                if self.threats(state, 2.6):
                    self.dodge(bounds=(26, 34, 118, 125), fire=True)
                else:
                    self.fight_visible(state)
            else:
                if quiet_from is None:
                    quiet_from = state["tick"]
                if state["tick"] >= quiet_from + 900:
                    self.record("fort's local field stayed clear for nine normal seconds after camp fell", state)
                    return
                if state["gold"] >= 5:
                    reserve = ((27, 120), (28, 119), (28, 121), (29, 121), (29, 122), *SIEGE_REINFORCEMENTS)
                    available = tuple(c for c in reserve if (tile := self.visible_target(c, state))
                                      and not tile["tower"] and not tile["building"] and c != tuple(state["cell"]))
                    if available:
                        self.build("tower", available, strict=False, ordered=True)
                        continue
                time.sleep(.18)
        raise RuntimeError("Surviving contact still prevents a safe departure from the fort")

    def demon(self, rush=False):
        before = self.rush_camp() if rush else self.destroy_camp()
        camp_tick = before["events"]["camp_tick"]
        self.record("300 second post-camp observation started", before)
        remaining = max(0., (before["events"]["due"] - before["tick"]) / 100.)
        deadline = time.monotonic() + max(85, remaining + 72)
        if before["cell"][1] < 117:
            self.native_checkpoint(before)
            x, z = before["cell"]
            defense_bounds = (x - 5, x + 5, z - 5, z + 5)
        else:
            self.secure_camp()
            defense_bounds = (26, 34, 118, 125)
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
            if self.threats(state, 2.6):
                self.dodge(bounds=defense_bounds, fire=True)
            else:
                self.fight_visible(state)
        if birth is not None:
            self.record("one demon born; completed observation without evidence of third-party hits")
            return
        raise RuntimeError("No actual demon birth by the ordinary deadline and observation window")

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
            state = self.state()
            self.focus()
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
        chosen = state["items"][item_id]
        matching_ids = {identifier for identifier, item in state["items"].items()
                        if (item["content_id"], item["kind"], item["location"]) ==
                        (chosen["content_id"], chosen["kind"], "bag")}
        item_button = next((b for b in state["buttons"] if b["label"] == label and not b["disabled"]), None)
        target = self.visible_target(cell, state)
        if not item_button or not target or target["screen"][0] < 555:
            raise RuntimeError(f"Cannot apply {label} to visible target {cell}")
        if drag:
            self.drag_points(item_button["point"], target["screen"], state)
        else:
            self.click(item_button["point"], state)
            self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "选择落点"), None))
            state = self.field()
            self.click(self.visible_target(cell, state)["screen"], state)
        return self.wait(lambda s: s["phase"] == "FIELD" and
                         sum(s["items"].get(identifier, {}).get("location") != "bag"
                             for identifier in matching_ids) == 1,
                         f"{'dragged' if drag else 'placed'} {label} at {cell}", 6)

    def drag_points(self, start, end, state):
        self.pointer(start, state)
        user32.mouse_event(2, 0, 0, 0, 0)
        try:
            for t in (.22, .52, 1):
                self.pointer(tuple(a + (b - a) * t for a, b in zip(start, end)), state)
        finally:
            user32.mouse_event(4, 0, 0, 0, 0)

    def expand_from_supply(self):
        self.take_site("item.capacity", 1)
        state = self.press("B")
        item = self.carried(state, "item.capacity")[0]
        token = next(b for b in state["buttons"] if b["label"] == "扩容格")
        x, y = token["point"]
        col, row = item["grid"]
        destination = (x + (3 - col) * 65, y + (1 - row) * 65)
        self.drag_points((x, y), destination, state)
        self.wait(lambda s: s.get("items", {}).get(item["id"], {}).get("location") == "capacity",
                  "activated the actual expansion item into one extra pack cell", 5)
        self.press(ESC)

    def craft_route(self):
        # These seed-12 sites and card choices were checked in the native simulation.
        self.return_to_spawn()
        for x in (27, 25, 23, 21):
            self.follow((x, 122))
            for z in (121, 123):
                self.bank_wait(20)
                site = (x, z)
                tile = self.cells(self.field()).get(site, {})
                if tile.get("kind") == "soil":
                    self.mine_cell(site)
                self.build("base", (site,), ordered=True)
        self.return_to_spawn()
        for pool, price, label, stat in TECH_PLAN:
            self.paid_research(pool, price, label, stat)
        assert self.field()["stats"]["health"] == 2 and self.field()["stats"]["production"] == 2
        assert self.field()["stats"]["speed"] == 3
        self.follow((31, 118), (34, 118))
        self.expand_from_supply()
        self.follow((31, 118), (31, 119), (29, 119), (29, 118), (23, 118), (23, 116), (20, 116))
        self.take_site("form.extractor", 1)
        self.follow((23, 116), (23, 115), (23, 110), (31, 110), (31, 107), (35, 107))
        self.take_site("form.extractor", 1)
        self.follow((33, 107), (33, 105), (32, 105), (32, 100), (23, 100), (23, 103), (21, 103))
        self.take_site("form.extractor", 1)
        self.follow((23, 103), (23, 100), (31, 100), (31, 98), (35, 98))
        self.take_site("form.extractor", 1)

        self.button("制造", True)
        self.wait(lambda s: s.get("panel"), "opened manufacturer with four real extractor sources and speed III", 5)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "制造 · 10 金" and not b["disabled"]), None))
        state = self.wait(lambda s: any(i["content_id"] == "form.extractor" and i["kind"] == "form" and i["location"] == "bag"
                                       for i in s.get("items", {}).values()), "paid for a physical extractor form card", 5)
        form_id = next(i["id"] for i in state["items"].values() if i["kind"] == "form")
        self.press(ESC)
        tower = self.build("tower", ((35, 97),), ordered=True)[0]
        state = self.card_target("捞钱塔", form_id, tower)
        assert form_id not in state["items"] and self.cells(state)[tower]["structure"]["form"] == "form.extractor"
        self.screenshot("paid-extractor-form")
        self.press(ESC)

        self.follow((33, 98), (33, 97), (28, 97))
        self.take_site("module.fire", 4)
        self.follow((30, 97))
        host = (31, 97)
        square = ((32, 97), (33, 97), (32, 98), (33, 98))
        assert self.build("tower", (host,), ordered=True)[0] == host
        physical_modules = {i["id"] for i in self.field()["items"].values()
                            if i["content_id"] == "module.fire" and i["location"] == "bag"}
        for cell in square:
            item_id = next(i["id"] for i in self.field()["items"].values() if i["content_id"] == "module.fire" and i["location"] == "bag")
            state = self.card_target("火", item_id, cell, drag=True)
        assert len(physical_modules) == 4 and all(state["items"][identifier]["location"] == "deployed"
                                                 for identifier in physical_modules)
        self.press(ESC)
        state = self.field()
        summary = self.cells(state)[host]["structure"]
        assert summary["groups"].get("fire") == "square"
        self.record("four distinct fire modules were dragged onto a connected same-platform square", state)
        self.screenshot("fire-square")
        self.follow((33, 97), (33, 100), (36, 100), (36, 101))
        self.take_site("element.fire", 2)
        self.follow((31, 101), (31, 112), (29, 112))
        self.take_site("element.fire", 2)
        self.record("completed four-source fire identification with its physical module group deployed")

    def enter_higher_tiers(self, expedition, receipt_count):
        for tier in range(self.field()["tier"] + 1, 4):
            self.rush_camp()
            self.secure_camp()
            self.northern_route()
            self.press("E")
            state = self.wait(lambda s: s["phase"] == "FIELD" and s["tier"] == tier and not s.get("held"),
                              f"north station enters tier {tier}", 30)
            assert state["expedition"] == expedition and state["receipts"] == receipt_count

    def reopen_after_flight(self, archived, expedition, prior_map, tier):
        assert archived["run"]["expedition"] == expedition and archived["run"]["tier"] == tier
        self.close()
        self.start()
        self.button("出击   →", True)
        state = self.wait(lambda s: s["phase"] == "FIELD" and not s.get("held"), "Windows restart continues same tier on a new map", 30)
        assert state["expedition"] == expedition and state["map"] != prior_map and state["tier"] == tier and not state["camp_destroyed"]
        assert state["receipts"] == archived["receipts"]
        return state

    def finish_campaign(self, expedition, receipts):
        self.enter_higher_tiers(expedition, receipts)
        self.rush_camp()
        self.secure_camp()
        base = self.start_base()
        result = self.helicopter(base, tier_three=True)
        assert result["run"]["tier"] == 3 and result["run"]["expedition"] == expedition and result["receipts"] == receipts + 1
        assert "第三阶远征已完成" in result["summary"]
        self.record("campaign completed through normal north transfers and the third-tier helicopter", result)

    def saved_native_state(self, phase):
        folder = Path(os.environ["APPDATA"]) / "ESTD-Native" / "qa" / self.profile
        candidates = []
        for slot in folder.glob("profile-?.json"):
            envelope = json.loads(slot.read_bytes())
            payload = envelope["payload"]
            if hashlib.sha256(payload.encode()).hexdigest() == envelope["sha256"]:
                candidates.append((envelope["revision"], json.loads(payload)))
        _, current = max(candidates, key=lambda candidate: candidate[0])
        if current["phase"] != phase:
            raise RuntimeError(f"Committed phase {current['phase']} differs from expected {phase}")
        return current

    def recover_a_tower(self):
        state = self.field()
        x, z = state["cell"]
        nearby = ((x, z - 1), (x + 1, z), (x - 1, z), (x, z + 1))
        cell = self.build("tower", nearby, ordered=True)[0]
        paid_id = self.cells(self.field())[cell]["building"]
        self.button("回收", True)
        state = self.wait(lambda s: s.get("mode") == "recover", "activated the actual recovery tool", 6)
        self.click(self.visible_target(cell, state)["screen"], state)
        self.wait(lambda s: s.get("items", {}).get(paid_id, {}).get("location") == "ground",
                  "paid recovery produced the same ID on the ground", 6)
        self.press(ESC)
        for _ in range(4):
            state = self.press("E")
            if state.get("items", {}).get(paid_id, {}).get("location") == "bag":
                self.record("picked up the same paid recovered tower ID", state)
                return paid_id
        raise RuntimeError("A recovered tower was not carried")

    def custody_defeat(self):
        try:
            self.return_to_spawn()
            self.follow((31, 120), (38, 120), (38, 119))
        except RuntimeError:
            state = self.state()
            if state["phase"] != "RESULT" and not self.threats(state, 2.9):
                raise
        return self.wait(lambda s: s["phase"] == "RESULT", "normal actors produced actual defeat", 42)

    def custody(self, state):
        assert state["world_seed"] == 12 and state["map_seed"] == 12 and state["tier"] == 1
        self.rush_camp()
        self.secure_camp()
        base = self.start_base()
        site_a_path = ((31, 118), (31, 119), (29, 119), (29, 118), (23, 118), (23, 116), (20, 116))
        self.follow(*site_a_path)
        self.take_site("form.extractor", 1)
        source_a = self.carried(self.field(), "form.extractor")[0]["source_id"]
        tower_a = self.recover_a_tower()
        self.follow(*reversed(site_a_path[:-1]))
        self.return_to_spawn()
        archived = self.helicopter(base)
        first = self.saved_native_state("SHELTER")["profile"]
        assert first["knowledge"]["form.extractor"][source_a] and tower_a in first["warehouse"]
        self.record("real flight archived exact A source and recovered tower ID", archived)
        self.reopen_after_flight(archived, state["expedition"], state["map"], 1)

        site_b_path = ((31, 118), (24, 118), (24, 116), (22, 116))
        self.follow(*site_b_path)
        self.take_site("form.lookout", 1)
        source_b = self.carried(self.field(), "form.lookout")[0]["source_id"]
        self.follow(*reversed(site_b_path[:-1]))
        self.custody_defeat()
        after = self.saved_native_state("RESULT")["profile"]
        assert after["knowledge"]["form.extractor"][source_a] and tower_a in after["warehouse"]
        assert source_b not in after["knowledge"].get("form.lookout", {}) and len(after["receipts"]) == archived["receipts"]
        self.record("actual B defeat preserved A in warehouse and granted no B archive")

        self.button("随机", True)
        self.key("1")
        self.key("2")
        self.button("整备新远征", True)
        self.wait(lambda s: s["phase"] == "SHELTER" and s["run"]["expedition"] != state["expedition"],
                  "prepared a genuine new expedition for A retrieval", 10)
        self.button("仓库", True)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "塔卡"), None))
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "取入背包"), None))
        staged = self.saved_native_state("SHELTER")
        assert staged["run"]["items"][tower_a]["location"] == "bag" and tower_a not in staged["profile"]["warehouse"]
        self.button("×", True)
        self.button("出击   →", True)
        self.wait(lambda s: s["phase"] == "FIELD" and s["tier"] == 1 and not s.get("held"),
                  "redeployed exact A tower in actual carried loadout", 30)
        self.custody_defeat()
        final = self.saved_native_state("RESULT")
        assert tower_a not in final["profile"]["warehouse"] and tower_a not in final["run"]["items"]
        assert final["profile"]["knowledge"]["form.extractor"][source_a]
        assert len(final["profile"]["receipts"]) == archived["receipts"]
        self.record("actual second defeat lost re-carried A without duplicating it back into the warehouse")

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
        if stage == "custody":
            self.custody(state)
            return
        if stage == "craft":
            self.rush_camp()
            self.secure_camp()
            self.return_to_spawn()
            self.build("tower", ((32, 121), (32, 122)), limit=2, strict=False)
            self.start_base()
            self.craft_route()
            return
        if stage == "campaign" and resume:
            if state["tier"] == 1 and state["receipts"] == 0:
                self.rush_camp()
                self.secure_camp()
                base = self.start_base()
                archived = self.helicopter(base)
                state = self.reopen_after_flight(archived, expedition, map_id, 1)
            self.finish_campaign(expedition, state["receipts"])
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
        state = self.reopen_after_flight(archived, expedition, map_id, 1)
        if stage != "campaign":
            return
        self.finish_campaign(expedition, state["receipts"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe")
    parser.add_argument("evidence")
    parser.add_argument("--profile", required=True)
    parser.add_argument("--stage", choices=("early", "evac", "demon", "rush_demon", "campaign", "north", "craft", "custody"), default="evac")
    parser.add_argument("--resolution", default="1280x720")
    parser.add_argument("--frame-capture", type=Path)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--from-checkpoint", type=Path,
                        help="Load an unchanged verified native camp checkpoint in a new QA profile")
    args = parser.parse_args()
    if args.from_checkpoint:
        prepare_qa_checkpoint(args.from_checkpoint, args.profile)
        args.resume = True
    driver = Campaign(args.exe, args.evidence, args.profile, args.resolution, args.frame_capture)
    try:
        driver.run(args.stage, args.resume)
    except Exception:
        if driver.hwnd and driver.process.poll() is None:
            driver.record("failure")
        raise
    finally:
        driver.close()
