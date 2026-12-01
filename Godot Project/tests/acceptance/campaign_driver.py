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
# Surveyed during separate native visits of the same post-archive maps.
ARCHIVE_ROADS = {
    2047782746: (
        (31, 119), (29, 119), (29, 118), (24, 118), (24, 110), (29, 110), (29, 97),
        (27, 97), (27, 96), (27, 97), (29, 97), (29, 83), (27, 83), (27, 64),
        (23, 64), (23, 36), (27, 36), (27, 27), (29, 27), (29, 18), (30, 18),
        (30, 11), (31, 11), (31, 5),
    ),
    3061686969: (
        (31, 119), (29, 119), (29, 118), (23, 118), (23, 96), (25, 96),
        (25, 94), (26, 94), (26, 92), (25, 92), (25, 64), (22, 64),
        (22, 36), (25, 36), (25, 11), (31, 11), (31, 5),
    ),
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


def prepare_qa_checkpoint(path, profile, allowed_phases=("FIELD",)):
    if not profile.isascii() or not profile.isidentifier() or len(profile) > 72:
        raise ValueError("A new isolated QA identifier is required for this checkpoint branch")
    raw = path.resolve(strict=True).read_bytes()
    envelope = json.loads(raw)
    payload = envelope["payload"]
    state = json.loads(payload)
    if (envelope.get("record_type") != "estd-native-profile" or state.get("phase") not in allowed_phases
            or (state["phase"] == "FIELD" and state["run"]["hp"] <= 0)
            or hashlib.sha256(payload.encode()).hexdigest() != envelope["sha256"]):
        raise ValueError("The supplied file is not a checksum-verified native checkpoint for this stage")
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

    def deploy(self, seed=12, resume=False, launch_after_archive=False):
        state = self.start()
        if resume:
            if state["phase"] == "RESULT":
                raise RuntimeError("This isolated profile already ended. Its terminal history was preserved.")
            saved = self.saved_native_state() if launch_after_archive else None
            if saved and saved["phase"] == "SHELTER" and saved["profile"]["receipts"]:
                if saved["run"].get("tier") == 3 and "第三阶远征已完成" in saved["run"].get("summary", ""):
                    raise RuntimeError("This isolated expedition already has its final committed receipt.")
                self.button("出击   →", True)
            else:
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

    def axis(self, target, coordinate, offset=.5, guarded=False):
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
            if guarded and self.cover_travel(state, coordinate, sign):
                stagnant = 0
                continue
            tile = self.cells(state).get(ahead)
            if start[coordinate] != target and tile and not tile["walk"]:
                if tile["kind"] == "soil" and self.mine_cell(ahead):
                    stagnant = 0
                    continue
                raise RuntimeError(f"Route from {start} to {ahead} is obstructed by {tile['kind']}: {state['message']}")
            rate = 5.0 + .4 * state["stats"].get("movement", 0)
            key = ("D" if sign > 0 else "A") if coordinate == 0 else ("S" if sign > 0 else "W")
            old = state["player"][player_index]
            self.key(key, min(.51 if guarded else .82, max(.037, abs(error) / rate)))
            time.sleep(.26)
            state = self.field()
            if abs(state["player"][player_index] - old) < .025:
                stagnant += 1
                if stagnant >= 3:
                    raise RuntimeError(f"Normal {key} input made no progress from {state['cell']} toward {target} on axis {coordinate}")
            else:
                stagnant = 0
        raise RuntimeError(f"Travel exceeded the step budget for {target} on axis {coordinate}")

    def follow(self, *waypoints, guarded=False):
        for x, z in waypoints:
            state = self.field()
            current = tuple(state["cell"])
            if current[0] != x and current[1] != z:
                raise RuntimeError(f"Waypoint {(x, z)} needs an aligned intermediate cell from {current}")
            if current[0] == x:
                self.axis(x, 0)
                self.axis(z, 1, guarded=guarded)
            else:
                self.axis(z, 1)
                self.axis(x, 0, guarded=guarded)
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
        self.return_to_spawn()
        state = self.field()
        existing = [tuple(cell["c"]) for cell in state["cells"]
                    if cell.get("structure", {}).get("kind") == "base" and math.dist(cell["c"], SPAWN) <= 2]
        if existing:
            return min(existing, key=lambda cell: math.dist(cell, SPAWN))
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

    def open_base_tab(self, name):
        if not any(b["label"] == name and not b["disabled"] for b in self.field()["buttons"]):
            self.button("基地服务", True)
            self.wait(lambda s: any(b["label"] == name and not b["disabled"] for b in s["buttons"]),
                      f"the normal base service exposed {name}")
        self.button(name, True)

    def select_recovery(self):
        if not any(b["label"] == "回收" and not b["disabled"] for b in self.field()["buttons"]):
            self.button("建造")
            self.wait(lambda s: any(b["label"] == "回收" and not b["disabled"] for b in s["buttons"]),
                      "the build menu exposed recovery")
        self.button("回收", True)

    def buy_supply(self, base, content, price):
        state = self.field()
        if state["gold"] < price:
            self.wait(lambda s: s["phase"] == "FIELD" and s["gold"] >= price, f"production funded {content}", 35)
        current = self.field()["cell"]
        if math.dist(current, base) > 2:
            self.return_to_spawn()
        known = set(self.field()["items"])
        self.open_base_tab("制造")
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
        if state["cell"][0] != 31 or not 118 <= state["cell"][1] <= 122:
            self.return_to_spawn()
        self.follow((31, 118), (west, 118), (west, 115), guarded=True)
        self.roadside_towers(self.field(), limit=5)
        waypoints = ((west, 96), (middle, 96), (middle, 64), (bend, 64), (bend, 36), (north, 36))
        end = ((north, landing[1]), landing) if landing else ((north, 11), (31, 11), (31, 5))
        self.follow(*waypoints, *end, guarded=True)

    @staticmethod
    def remaining_road(road, here):
        if here == road[-1]:
            return ()
        for index in range(len(road) - 1, 0, -1):
            start, end = road[index - 1:index + 1]
            if all(min(a, b) <= coordinate <= max(a, b) for a, b, coordinate in zip(start, end, here)):
                return road[index:]
        return None

    def campaign_road(self, state):
        road = ARCHIVE_ROADS.get(state["map_seed"])
        here = tuple(state["cell"])
        if here == (31, 5):
            return
        if here[1] <= 11:
            self.follow((here[0], 11), (31, 11), (31, 5), guarded=True)
            return
        if road is None:
            self.northern_route()
            return
        tail = self.remaining_road(road, here)
        if tail is None and 118 <= here[1] <= 123:
            x = here[0]
            state = self.follow((x, 120), (31, 120), road[0], guarded=True)
            tail = self.remaining_road(road, tuple(state["cell"]))
        if tail is None:
            raise RuntimeError(f"Resume on a known physical road or an earlier signed checkpoint, current {here}")
        for goal in tail:
            state = self.follow(goal, guarded=True)
            if goal[1] in (96, 64, 36, 11):
                label = f"campaign-north-{goal[0]:02d}-{goal[1]:03d}"
                self.native_checkpoint(state, label)
                if self.threats(state, 4.2):
                    self.roadside_towers(state, limit=4)

    def roadside_towers(self, state, limit):
        if state["gold"] < COST["tower"]:
            return []
        x, z = state["cell"]
        cells = self.cells(state)
        targets = tuple((x + dx, z + dz) for dx, dz in
                        ((0, -1), (-1, 0), (1, 0), (-1, -1), (1, -1), (0, 1),
                         (-2, -1), (2, -1), (0, -2), (-1, 1), (1, 1))
                        if cells.get((x + dx, z + dz), {}).get("walk"))
        return self.build("tower", targets, limit=limit, strict=False, ordered=True) if targets else []

    def cover_travel(self, state, coordinate, sign):
        player = state["player"]
        axis = 0 if coordinate == 0 else 2
        contacts = [e for e in self.threats(state, 4.6) if (e["position"][axis] - player[axis]) * sign > -.35]
        if not contacts:
            return False
        x, z = state["cell"]
        nearby_towers = sum(c.get("structure", {}).get("kind") == "tower"
                            and math.dist(c["c"], (x, z)) < 3.2 for c in state["cells"])
        if nearby_towers < 5 and not self.threats(state, 1.85):
            if self.roadside_towers(state, limit=min(3, 5 - nearby_towers)):
                return True
        state = self.field()
        back = ("A" if sign > 0 else "D") if coordinate == 0 else ("W" if sign > 0 else "S")
        behind = (x - sign, z) if coordinate == 0 else (x, z - sign)
        nearby = self.threats(state, 1.85)
        retreat = list(state["player"])
        retreat[axis] -= sign * 1.1
        if (nearby and self.cells(state).get(behind, {}).get("walk")
                and min(math.dist(retreat, e["position"]) for e in self.threats(state, 3.25))
                > min(math.dist(state["player"], e["position"]) for e in nearby)):
            self.key(back, .22)
            time.sleep(.20)
        else:
            self.fight_visible(state)
        return True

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

    def helicopter(self, base=None, tier_three=False):
        state = self.field()
        if state["events"]["flight"] in ("DEFENDING", "BOARDING_WINDOW"):
            return self.finish_defense(state)
        carrying_signal = bool(self.carried(state, "item.signal"))
        if not state["events"]["event_id"] or not carrying_signal:
            if base is None:
                near = [tuple(c["c"]) for c in state["cells"] if c.get("structure", {}).get("kind") == "base"
                        and math.dist(c["c"], state["cell"]) <= 2]
                base = near[0] if near else self.start_base()
            if math.dist(self.field()["cell"], base) > 2:
                self.return_to_spawn()
            if not carrying_signal:
                self.craft_supply(base, "item.signal", 5)
        state = self.field()
        if not state["events"]["event_id"]:
            self.button("电台", True)
            state = self.wait(lambda s: bool(s.get("events", {}).get("event_id")),
                              "radio allocated one landing and its pioneers", 7)
        landing = tuple(state["events"]["landing"])
        self.reach_published_landing(landing, tier_three)
        west, north = landing
        preference = tuple((west + x, north + z) for x, z in
                           ((-2, 0), (2, 0), (-2, -1), (2, 1), (0, -2), (0, 2), (-3, 0), (3, 0)))
        self.build("tower", preference, limit=12, strict=False)
        state = self.press("F")
        if state.get("events", {}).get("flight") != "DEFENDING":
            state = self.wait(lambda s: s.get("events", {}).get("flight") == "DEFENDING", "first flare started real defense", 6)
        else:
            self.record("first flare started real defense", state)
        return self.finish_defense(state)

    def reach_published_landing(self, landing, guarded):
        state = self.field()
        current = tuple(state["cell"])
        if math.dist(current, landing) <= 5 and (current[0] == landing[0] or current[1] == landing[1]):
            self.follow(landing, guarded=guarded)
            return
        if landing in ((31, 110), (34, 110)):
            approach = 31 if landing[0] == 31 else 32
            road = (SPAWN, (31, 118), (approach, 118), (approach, 110), landing)
        elif landing[1] in (55, 86) and state["map_seed"] in WEST_ROUTES:
            west, middle, bend, _ = WEST_ROUTES[state["map_seed"]]
            road = (SPAWN, (31, 118), (west, 118), (west, 96), (middle, 96))
            if landing[1] == 55:
                road += ((middle, 64), (bend, 64), (bend, 53), (landing[0], 53), landing)
            else:
                road += ((middle, 86), landing)
        elif landing == (33, 24) and guarded:
            self.northern_route(landing=landing)
            return
        else:
            raise RuntimeError(f"No surveyed landing approach for {landing}")
        tail = self.remaining_road(road, current)
        if tail is None and current[1] >= 118:
            self.return_to_spawn()
            tail = road[1:]
        if tail is None:
            raise RuntimeError(f"No surveyed approach to {landing} from the current signed position {current}")
        self.follow(*tail, guarded=guarded)

    def finish_defense(self, state):
        if state["events"]["flight"] not in ("DEFENDING", "BOARDING_WINDOW"):
            raise RuntimeError("The genuine field must have an active defense or boarding window")
        landing = tuple(state["events"]["landing"])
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
                    x, z = state["cell"]
                    if abs(x - landing[0]) > 1 or abs(z - landing[1]) > 1:
                        self.follow((x, landing[1]), landing)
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

    def quick_campaign_siege(self):
        state = self.field()
        if state["camp_destroyed"]:
            return state
        charges = min(9, math.ceil(state["camp"]["max_hp"] / 15) + 1)
        if (state["gold"] < 65 + charges * 8 or math.dist(state["cell"], SPAWN) > 1
                or state["combat"]["garrison"] > 8):
            return self.rush_camp()
        base = self.start_base()
        self.craft_supply(base, "item.explosive", 8, wanted=charges)
        self.return_to_spawn()
        self.follow((31, 120))
        self.build("tower", SIEGE_REAR, limit=5, strict=False, ordered=True)
        self.follow((33, 120))
        self.build("tower", SIEGE_FRONT, limit=4, strict=False, ordered=True)
        self.follow((35, 120))
        self.clear_forward_tile()
        state = self.field()
        entered_lane = False
        if not self.threats(state, 1.8):
            try:
                self.follow((35, 122))
                self.axis(36, 0, .25)
                entered_lane = True
            except RuntimeError:
                if self.state()["phase"] != "FIELD":
                    raise
        if entered_lane:
            for _ in range(charges + 3):
                state = self.field()
                if state["camp_destroyed"] or self.threats(state, 2.0):
                    break
                target = self.camp_bearing(state)
                if not target:
                    state = self.fresh(state)
                    target = self.camp_bearing(state)
                if not target:
                    break
                if self.carried(state, "item.explosive"):
                    old_count = len(self.carried(state, "item.explosive"))
                    self.pointer(target, state)
                    self.key("G", .055)
                    self.click(target, state, .06)
                    after = self.fresh(state)
                    if after["phase"] == "FIELD" and len(self.carried(after, "item.explosive")) < old_count:
                        self.record("ordinary G/left click launched a paid camp charge", after)
                    elif after["phase"] == "FIELD" and after["mode"] == "explosive_target":
                        self.press(ESC)
                else:
                    self.click(target, state, .32)
                if self.field()["camp_destroyed"]:
                    break
        state = self.field()
        if state["camp_destroyed"]:
            self.native_checkpoint(state)
        self.retreat_camp_flank()
        state = self.field()
        if state["camp_destroyed"]:
            return state
        self.record("returned to paid fort to continue fighting remaining camp health", state)
        return self.rush_camp()

    def retreat_camp_flank(self):
        state = self.field()
        x, z = state["cell"]
        if 35 <= x <= 37 and z == 122:
            speed = 5.0 + .4 * state["stats"].get("movement", 0)
            player_x, _, player_z = state["player"]
            if player_x > 35.60:
                self.key("A", (player_x - 35.55) / speed)
            if player_z > 121.80:
                self.key("W", (player_z - 121.77) / speed)
            state = self.wait(lambda s: s["phase"] == "FIELD" and s["cell"] == [35, 121],
                              "took the western notch behind the camp outcrop", .80)
            x, z = state["cell"]
        if x == 35 and z == 121:
            # The guards stack north in the 35 column. The western notch
            # lets the player pass behind the rock to the paid towers.
            self.axis(34, 0, .55)
            x, z = self.field()["cell"]
        if 33 <= x <= 36 and 119 <= z <= 121:
            self.follow((x, 120), SIEGE_SAFE)

    def native_checkpoint(self, state, label="camp"):
        mark = (state["map"], label)
        if getattr(self, "last_checkpoint", None) == mark:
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
                            and run["camp_destroyed"] == state["camp_destroyed"]
                            and run["hp"] > 0 and run["tick"] >= state["tick"]):
                        candidates.append((envelope["revision"], raw, path.name, snapshot))
                except (OSError, ValueError, KeyError):
                    continue
            if candidates:
                revision, raw, slot, snapshot = max(candidates, key=lambda item: item[0])
                artifact = self.evidence / f"{self.profile}-tier-{state['tier']}-{label}-r{revision}.json"
                artifact.write_bytes(raw)
                digest = hashlib.sha256(raw).hexdigest()
                self.record(f"F5 committed {slot}; verified copy {artifact.name}, SHA-256 {digest}")
                self.last_checkpoint = mark
                return snapshot
            time.sleep(.10)
        raise RuntimeError("Native F5 checkpoint did not commit at the observed field milestone")

    def secure_camp(self, quiet_seconds=9):
        state = self.field()
        if not state["camp_destroyed"]:
            raise RuntimeError("Cannot secure an unfinished camp assault")
        self.native_checkpoint(state)
        if 35 <= state["cell"][0] <= 37 and 120 <= state["cell"][1] <= 122:
            self.retreat_camp_flank()
        if quiet_seconds > 9:
            self.roadside_towers(self.field(), limit=5)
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
                if state["tick"] >= quiet_from + quiet_seconds * 100:
                    self.record(f"fort's local field stayed clear for {quiet_seconds} normal seconds after camp fell", state)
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

    def witness_demon(self):
        state = self.field()
        if state["world_seed"] != 12 or not state["camp_destroyed"]:
            raise RuntimeError("Use the native seed-12 demolished-camp checkpoint for this witness route")
        if state["cell"] == [25, 34] and state["events"]["demon"] == "LANDED":
            self.witness_patrol_intercept(state)
            return
        self.native_checkpoint(state)
        warned = self.wait(lambda s: s["phase"] == "FIELD" and s["events"]["warning_cell"],
                           "real native warning revealed a fixed entry on the map", 125)
        entry = tuple(warned["events"]["warning_cell"])
        if entry[1] != 24:
            raise RuntimeError(f"The witness path was surveyed for the upper (row 24) entry, got {entry}")
        if warned["cell"][1] < 118:
            self.follow((warned["cell"][0], 110), (23, 110), (23, 96), (25, 96), (25, 64),
                        (22, 64), (22, 36), (25, 36), (25, 24))
        else:
            self.northern_route(landing=(25, 24))
        deadline = time.monotonic() + 70
        while time.monotonic() < deadline:
            state = self.field()
            exchange = state.get("demon_exchange", {})
            if exchange.get("vs_enemy_hits", 0) or exchange.get("from_enemy_hits", 0):
                self.record(f"naturally observed third-party demon exchange {exchange}", state)
                self.screenshot("demon-crossfire")
                return
            if self.threats(state, 2.8):
                self.dodge(bounds=(16, 29, 20, 29), fire=True)
            else:
                candidates = [enemy for enemy in state["enemies"] if enemy["kind"] == "demon"]
                if candidates:
                    self.record("actual demon actor became visible near the warned lane", state)
                self.fight_visible(state)
        raise RuntimeError("Demon moved, but actual third-party damage was not observed around the warned lane")

    def witness_patrol_intercept(self, state):
        speed = 5.0 + .4 * state["stats"].get("movement", 0)
        self.key("W", (state["player"][2] - 31.55) / speed)
        deadline = time.monotonic() + .66
        while time.monotonic() < deadline:
            current = self.field()
            patrol = [e for e in self.threats(current, 3.6) if e["kind"] == "soldier"]
            if len(patrol) >= 4:
                break
            time.sleep(.035)
        for _ in range(2):
            self.key("W", 2 / speed)
            time.sleep(max(0, 1 - 2 / speed))
        self.key("D", (31.45 - state["player"][0]) / speed)
        result = self.wait(lambda s: s["phase"] == "FIELD"
                           and s["demon_exchange"]["vs_enemy_hits"] > 0
                           and s["demon_exchange"]["from_enemy_hits"] > 0,
                           "natural demon and other faction each inflicted actual damage", 15)
        self.record(f"mutual damage {result['demon_exchange']} with no player attack", result)
        self.screenshot("demon-crossfire")
        self.native_checkpoint(result)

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
                self.click((x, y), state, .045)
                return self.fresh(state)
            self.pointer((510, height * .56), state)
            delta = 120 if y < 250 else -120
            user32.mouse_event(0x0800, 0, 0, delta & 0xFFFFFFFF, 0)
            time.sleep(.17)
        raise RuntimeError("Could not bring the requested control into the panel's scroll area")

    def paid_research(self, pool, price, label, stat):
        before = self.field()
        self.open_base_tab("研究")
        state = self.wait(lambda s: s.get("panel"), "opened ordinary defense, personal, and economy research", 5)

        def choice(buttons):
            return next((b for b in buttons if b["label"].startswith(label + " ")), None)

        def purchase(buttons):
            payments = sorted((b for b in buttons if b["label"].startswith("研究 ·")),
                              key=lambda b: b["point"][1])
            return payments[pool] if len(payments) == 3 and payments[pool]["label"] == f"研究 · {price} 金" else None

        if not choice(state["buttons"]):
            state = self.wait(lambda s: s["phase"] == "FIELD" and
                              (payment := purchase(s["buttons"])) and not payment["disabled"],
                              f"lawful live production funds {label}", 150)
            for _ in range(4):
                state = self.panel_click(purchase)
                if choice(state["buttons"]):
                    break
            else:
                raise RuntimeError(f"Real paid choice {label} did not open")
        wanted = before["stats"].get(stat, 0) + 1
        for _ in range(5):
            state = self.panel_click(choice)
            if state["stats"].get(stat, 0) == wanted:
                self.record(f"paid {price} gold and chose {label}", state)
                break
        else:
            raise RuntimeError(f"Real selection of {label} did not apply")
        state = self.press(ESC)
        if state["camp_destroyed"]:
            self.native_checkpoint(state, f"research-{stat}-{wanted}")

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
            for step in range(1, 9):
                ratio = step / 8
                self.pointer(tuple(a + (b - a) * ratio for a, b in zip(start, end)), state)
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

    def clear_read_blueprints(self):
        self.press("B")
        for _ in range(4):
            state = self.field()
            carried = {i["id"] for i in self.carried(state, "form.extractor") if i["kind"] == "blueprint"}
            if not carried:
                break
            self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "捞钱图"), None))
            self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "放下"), None))
            self.wait(lambda s: sum(s["items"].get(i, {}).get("location") == "ground" for i in carried) == 1,
                      "put one already-read physical blueprint on the ground", 5)
        self.press(ESC)

    def craft_first_source(self):
        # These seed-12 sites and card choices were checked in the native simulation.
        self.return_to_spawn()
        for x in (27, 25, 23, 21):
            self.follow((x, 122))
            for z in (121, 123):
                site = (x, z)
                tile = self.cells(self.field()).get(site, {})
                if tile.get("structure", {}).get("kind") == "base":
                    continue
                self.bank_wait(20)
                if tile.get("kind") == "soil":
                    self.mine_cell(site)
                self.build("base", (site,), ordered=True)
        self.return_to_spawn()
        planned = {}
        for pool, price, label, stat in TECH_PLAN:
            planned[stat] = planned.get(stat, 0) + 1
            if self.field()["stats"].get(stat, 0) < planned[stat]:
                self.paid_research(pool, price, label, stat)
        assert self.field()["stats"]["health"] == 2 and self.field()["stats"]["production"] == 2
        assert self.field()["stats"]["speed"] == 3
        self.follow((31, 118), (34, 118))
        self.expand_from_supply()
        self.follow((31, 118), (31, 119), (29, 119), (29, 118), (23, 118), (23, 116), (20, 116))
        self.take_site("form.extractor", 1)

    def craft_route(self, recover_corridor=False):
        if recover_corridor:
            state = self.field()
            speed = 5.0 + .4 * state["stats"].get("movement", 0)
            self.key("S", max(.05, (112.50 - state["player"][2]) / speed))
            time.sleep(.27)
            state = self.field()
            self.roadside_towers(state, limit=7)
            deadline = time.monotonic() + 14
            while self.threats(state, 4.1) and time.monotonic() < deadline:
                if self.threats(state, 1.9):
                    self.dodge(bounds=(31, 34, 110, 115), fire=True)
                else:
                    self.fight_visible(state)
                state = self.field()
            x, z = state["cell"]
            self.follow((x, 112), (31, 112), (31, 110), guarded=True)
            self.native_checkpoint(self.field(), "first-blueprint-recovered")
        else:
            self.craft_first_source()
            self.follow((23, 116), (23, 115), (23, 110), (31, 110), guarded=True)
        self.follow((31, 107), (35, 107), guarded=True)
        self.take_site("form.extractor", 1)
        self.follow((33, 107), (33, 105), (32, 105), (32, 100), (23, 100), (23, 103), (21, 103), guarded=True)
        self.take_site("form.extractor", 1)
        self.follow((23, 103), (23, 100), (31, 100), (31, 98), (35, 98), guarded=True)
        self.take_site("form.extractor", 1)

        self.clear_read_blueprints()
        self.open_base_tab("制造")
        self.wait(lambda s: s.get("panel"), "opened manufacturer with four real extractor sources and speed III", 5)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "制造 · 10 金" and not b["disabled"]), None))
        state = self.wait(lambda s: any(i["content_id"] == "form.extractor" and i["kind"] == "form" and i["location"] == "bag"
                                       for i in s.get("items", {}).values()), "paid for a physical extractor form card", 5)
        form_id = next(i["id"] for i in state["items"].values() if i["kind"] == "form")
        self.press(ESC)
        tower = self.build("tower", ((35, 97),), ordered=True)[0]
        state = self.card_target("捞钱塔", form_id, tower, drag=True)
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
            state = self.card_target("火模块", item_id, cell, drag=True)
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
        state = self.field()
        snapshot = self.native_checkpoint(state, "paid-craft")
        ledger = snapshot["run"].get("ledger", {})
        assert ledger.get("craft.form.extractor", 0) >= 10
        self.record(f"completed four-source fire identification with physically deployed modules; "
                    f"genuine extractor income {ledger.get('gain.extraction', 0)}", state)

    def prepare_campaign_field(self):
        state = self.field()
        if not state["camp_destroyed"]:
            if state["gold"] >= 110 and state["cell"][1] >= 118:
                self.paid_campaign_battery()
            else:
                self.quick_campaign_siege()
        state = self.field()
        if state["cell"][1] < 117:
            return state
        self.secure_camp(quiet_seconds=18)
        state = self.field()
        if (state["hp"] <= 6 and state["stats"].get("health") == 2 and state["gold"] >= 175
                and not self.threats(state, 4.0)):
            self.start_base()
            try:
                self.paid_research(1, 150, "生命", "health")
            except RuntimeError as issue:
                state = self.field()
                if state["panel"]:
                    self.press(ESC)
                self.record(f"the optional paid health choice could not be completed: {issue}")
        return self.field()

    def paid_campaign_battery(self):
        self.return_to_spawn()
        self.follow((31, 120))
        self.build("tower", SIEGE_REAR + ((28, 120), (30, 121), (29, 121), (30, 118)),
                   limit=8, strict=False, ordered=True)
        self.follow((33, 120), guarded=True)
        self.build("tower", SIEGE_FRONT + ((34, 118), (35, 119), (34, 120), (34, 121), (33, 122)),
                   limit=10, strict=False, ordered=True)
        state = self.field()
        if not state["camp_destroyed"] and not self.threats(state, 2.3):
            self.follow((35, 120), guarded=True)
            self.build("tower", ((35, 122), (36, 122), (37, 122)), limit=3, strict=False, ordered=True)
        state = self.field()
        self.follow((state["cell"][0], 120), SIEGE_SAFE, guarded=True)
        deadline = time.monotonic() + 38
        while time.monotonic() < deadline:
            state = self.field()
            if state["camp_destroyed"]:
                self.native_checkpoint(state)
                return state
            if self.threats(state, 2.3):
                self.dodge(bounds=(26, 34, 118, 125), fire=True)
            else:
                self.fight_visible(state)
        state = self.field()
        if state["gold"] >= 52 and not self.threats(state, 4.0):
            self.siege_explosives()
        return self.quick_campaign_siege()

    def enter_higher_tiers(self, expedition, receipt_count):
        while self.field()["tier"] < 3:
            before = self.prepare_campaign_field()
            self.campaign_road(before)
            state = self.transfer_north(before)
            assert state["expedition"] == expedition and state["receipts"] == receipt_count

    def north_leg(self, before):
        if not before["camp_destroyed"] or before["tier"] not in (1, 2):
            raise RuntimeError("A prior-tier field with a demolished camp is required for normal north transfer")
        here = tuple(before["cell"])
        if here[1] > 11:
            if before["map_seed"] != 12:
                raise RuntimeError("The long guarded craft-to-station route was surveyed for seed 12")
            legs = (
                ((29, 112), ((31, 112), (31, 110), (23, 110), (23, 96))),
                ((23, 96), ((25, 96), (25, 64))),
                ((25, 64), ((22, 64), (22, 36))),
                ((22, 36), ((25, 36), (25, 11))),
            )
            start = next((i for i, (cell, _) in enumerate(legs) if cell == here), None)
            if start is None:
                raise RuntimeError(f"Resume the guarded north leg at one of its signed anchors, current {here}")
            for _, waypoints in legs[start:]:
                self.roadside_towers(self.field(), limit=3)
                state = self.follow(*waypoints, guarded=True)
                self.native_checkpoint(state, f"north-{state['cell'][1]:03d}")
        state = self.field()
        x, z = state["cell"]
        if (x, z) != (31, 5):
            self.follow((x, 11), (31, 11), (31, 5), guarded=True)
        return self.transfer_north(before)

    def transfer_north(self, before):
        ready = self.field()
        carried = {identifier: item["location"] for identifier, item in ready["items"].items()
                   if item["location"] in ("bag", "equipped", "capacity")}
        self.native_checkpoint(ready, "north-before-transfer")
        self.press("E")
        state = self.wait(lambda s: s["phase"] == "FIELD" and s["tier"] == before["tier"] + 1
                          and not s.get("held"), "actual E at north station deployed the next tier", 30)
        assert state["expedition"] == before["expedition"] and state["map"] != before["map"]
        assert state["receipts"] == before["receipts"] and not state["camp_destroyed"]
        assert state["stats"] == ready["stats"]
        assert all(state["items"].get(identifier, {}).get("location") == location
                   for identifier, location in carried.items())
        self.screenshot("next-tier-arrival")
        self.native_checkpoint(state, "north-arrival")
        return state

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
        state = self.field()
        if not state["events"]["event_id"]:
            state = self.prepare_campaign_field()
        prior = set(self.saved_native_state()["profile"]["receipts"])
        assert len(prior) == receipts
        result = self.helicopter(tier_three=True)
        self.confirm_final_flight(result, expedition, receipts)
        self.end_archived_campaign(prior | {state["map"] + "/extract"})

    def confirm_final_flight(self, result, expedition, receipts):
        assert result["run"]["tier"] == 3 and result["run"]["expedition"] == expedition and result["receipts"] == receipts + 1
        assert "第三阶远征已完成" in result["summary"]
        self.screenshot("tier-3-completed")
        self.record("third-tier defense and helicopter completion committed through ordinary Windows controls", result)

    def saved_native_state(self, phase=None, evidence_label=None):
        folder = Path(os.environ["APPDATA"]) / "ESTD-Native" / "qa" / self.profile
        candidates = []
        for slot in folder.glob("profile-?.json"):
            raw = slot.read_bytes()
            envelope = json.loads(raw)
            payload = envelope["payload"]
            if hashlib.sha256(payload.encode()).hexdigest() == envelope["sha256"]:
                candidates.append((envelope["revision"], json.loads(payload), raw))
        if not candidates:
            raise RuntimeError("No intact native checkpoint exists for this isolated test profile.")
        revision, current, raw = max(candidates, key=lambda candidate: candidate[0])
        if phase is not None and current["phase"] != phase:
            raise RuntimeError(f"Committed phase {current['phase']} differs from expected {phase}")
        if evidence_label:
            artifact = self.evidence / f"{self.profile}-{evidence_label}-r{revision}.json"
            artifact.write_bytes(raw)
            self.record(f"verified terminal copy {artifact.name}, SHA-256 {hashlib.sha256(raw).hexdigest()}")
        return current

    def final_end(self, state):
        before = self.saved_native_state("FIELD")["profile"]
        old_receipts = set(before["receipts"])
        assert len(old_receipts) == 1 and state["map"] + "/extract" not in old_receipts
        expected = old_receipts | {state["map"] + "/extract"}
        result = self.finish_defense(state)
        self.confirm_final_flight(result, state["expedition"], len(old_receipts))
        self.end_archived_campaign(expected)

    def end_archived_campaign(self, expected):
        archived = self.saved_native_state("SHELTER", "final-extraction")["profile"]
        assert set(archived["receipts"]) == expected and archived["completed_tier_three"]
        self.button("结束远征", True)
        time.sleep(.28)
        self.key(0x0D)
        result = self.wait(lambda s: s["phase"] == "RESULT", "confirmed the normal end-expedition dialog", 8)
        final = self.saved_native_state("RESULT", "final-end")["profile"]
        assert set(final["receipts"]) == expected and final["completed_tier_three"]
        self.screenshot("third-tier-formally-ended")
        self.record(f"all {len(expected)} exact receipts persist after formal Windows completion", result)

    def recover_a_tower(self):
        state = self.field()
        x, z = state["cell"]
        nearby = ((x, z - 1), (x + 1, z), (x - 1, z), (x, z + 1))
        cell = self.build("tower", nearby, ordered=True)[0]
        paid_id = self.cells(self.field())[cell]["building"]
        self.select_recovery()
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

    def custody_defeat(self, already_flanked=False):
        try:
            if not already_flanked:
                self.return_to_spawn()
                self.follow((31, 120), (35, 120), (35, 122))
            self.follow((35, 120), (35, 119))
        except RuntimeError:
            state = self.state()
            if state["phase"] != "RESULT" and not self.threats(state, 2.9):
                raise
        return self.wait(lambda s: s["phase"] == "RESULT", "normal actors produced actual defeat", 82)

    def custody(self, state):
        assert state["world_seed"] == 12 and state["map_seed"] == 12 and state["tier"] == 1
        self.rush_camp()
        self.secure_camp()
        base = self.start_base()
        site_a_path = ((31, 118), (31, 119), (29, 119), (29, 118), (23, 118), (23, 116), (20, 116))
        self.follow(*site_a_path, guarded=True)
        self.take_site("form.extractor", 1)
        source_a = self.carried(self.field(), "form.extractor")[0]["source_id"]
        tower_a = self.recover_a_tower()
        self.native_checkpoint(self.field(), "custody-a-carried")
        self.follow(*reversed(site_a_path[:-1]), guarded=True)
        self.return_to_spawn()
        archived = self.helicopter(base)
        first = self.saved_native_state("SHELTER", "custody-a-warehouse")["profile"]
        assert first["knowledge"]["form.extractor"][source_a] and tower_a in first["warehouse"]
        self.record("real flight archived exact A source and recovered tower ID", archived)
        self.reopen_after_flight(archived, state["expedition"], state["map"], 1)

        site_b_path = ((31, 115), (29, 115), (29, 107))
        self.follow(*site_b_path, guarded=True)
        self.roadside_towers(self.field(), limit=5)
        self.follow((29, 105), (26, 105), guarded=True)
        self.take_site("blueprint.smg.i", 1)
        item_b = self.carried(self.field(), "blueprint.smg.i")[0]
        self.native_checkpoint(self.field(), "custody-b-carried")
        try:
            self.follow((29, 105), (29, 115), (32, 115), (32, 117), (35, 117), (35, 122))
        except RuntimeError:
            if self.state()["phase"] != "RESULT":
                raise
        else:
            self.custody_defeat(already_flanked=True)
        defeated = self.saved_native_state("RESULT", "custody-b-defeat")
        after = defeated["profile"]
        assert after["knowledge"]["form.extractor"][source_a] and tower_a in after["warehouse"]
        assert item_b["id"] not in defeated["run"]["items"] and item_b["id"] not in after["warehouse"]
        assert item_b["source_id"] not in after["knowledge"].get("blueprint.smg.i", {})
        assert set(after["receipts"]) == set(first["receipts"])
        self.record("actual B defeat preserved A in warehouse and granted no B archive")

        self.button("随机", True)
        self.key("1")
        self.key("2")
        self.button("整备新远征", True)
        self.wait(lambda s: s["phase"] == "SHELTER" and s["run"]["expedition"] != state["expedition"],
                  "prepared a genuine new expedition for A retrieval", 10)
        self.recarry_and_lose(tower_a, source_a, set(after["receipts"]))

    def recarry_and_lose(self, tower_a, source_a, receipts):
        self.button("仓库", True)
        self.wait(lambda s: any(b["label"] == "塔卡" for b in s["buttons"]),
                  "opened the real warehouse panel with original tower A", 5)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "塔卡"), None))
        self.wait(lambda s: any(b["label"] == "取入背包" for b in s["buttons"]),
                  "selected the original tower for ordinary withdrawal", 5)
        self.panel_click(lambda buttons: next((b for b in buttons if b["label"] == "取入背包"), None))
        staged = self.saved_native_state("SHELTER", "custody-a-recarried")
        assert staged["run"]["items"][tower_a]["location"] == "bag" and tower_a not in staged["profile"]["warehouse"]
        self.button("×", True)
        self.button("出击   →", True)
        new_field = self.wait(lambda s: s["phase"] == "FIELD" and s["tier"] == 1 and not s.get("held"),
                  "redeployed exact A tower in actual carried loadout", 30)
        assert new_field["items"][tower_a]["location"] == "bag" and new_field["gold"] == 0
        self.native_checkpoint(new_field, "custody-a-new-field")
        self.custody_defeat()
        final = self.saved_native_state("RESULT", "custody-a-defeat")
        assert tower_a not in final["profile"]["warehouse"] and tower_a not in final["run"]["items"]
        assert tower_a not in final["profile"]["staging"]
        assert final["profile"]["knowledge"]["form.extractor"][source_a]
        assert set(final["profile"]["receipts"]) == receipts
        self.record("actual second defeat lost re-carried A without duplicating it back into the warehouse")

    def custody_recarry(self):
        self.start()
        profile = self.saved_native_state("SHELTER")["profile"]
        towers = [item["id"] for item in profile["warehouse"].values() if item["kind"] == "tower"]
        sources = list(profile["knowledge"]["form.extractor"])
        receipts = set(profile["receipts"])
        assert len(towers) == len(sources) == len(receipts) == 1
        self.recarry_and_lose(towers[0], sources[0], receipts)

    def warehouse_gate(self):
        self.start()
        initial = self.saved_native_state()
        if initial["phase"] == "FIELD":
            self.button("继续存档", True)
            active = self.wait(lambda s: s["phase"] == "FIELD" and not s["paused"],
                               "opened the verified full-warehouse boarding checkpoint", 30)
            self.finish_defense(active)
        initial = self.saved_native_state("SHELTER", "overflow-stored")
        profile = initial["profile"]
        old_ids = set(profile["warehouse"])
        overflow = set(profile["staging"])
        receipts = set(profile["receipts"])
        assert len(old_ids) == 36 and len(overflow) == 4
        assert all(item["content_id"] == "item.repair" for item in profile["warehouse"].values())

        state = self.state()
        launch = next(button for button in state["buttons"] if button["label"] == "出击   →")
        if not launch["disabled"]:
            self.click(launch["point"], state)
            self.wait(lambda s: s["phase"] == "SHELTER" and "暂存" in s["message"],
                      "the normal launch action refused unorganized staging", 6)
        assert set(self.saved_native_state("SHELTER")["profile"]["staging"]) == overflow
        self.screenshot("full-warehouse-launch-blocked")
        self.record("all four staged physical overflow items remain while launch is blocked")

        self.button("仓库", True)
        self.wait(lambda s: any(b["label"] == "修墙卡" for b in s["buttons"]),
                  "opened real full warehouse grid and staged items", 5)
        removed = set()
        for column, row in ((0, 0), (0, 1), (1, 0), (2, 0), (3, 0)):
            identifier = next(i for i, item in profile["warehouse"].items() if item["grid"] == [column, row])

            def repair_token(buttons):
                repairs = [b for b in buttons if b["label"] == "修墙卡"]
                if not repairs:
                    return None
                x = min(b["point"][0] for b in repairs) + 65 * column
                y = min(b["point"][1] for b in repairs) + 65 * row
                return next((b for b in repairs if math.dist(b["point"], (x, y)) < 4), None)

            self.panel_click(repair_token)
            def discard_repair(buttons):
                return next((b for b in buttons if b["label"] == "处置" and b["point"][0] < 300), None)

            selected = self.wait(lambda s: discard_repair(s["buttons"]),
                                 "the selected old fixture card has its own dispose action", 5)
            self.record(f"selected repair slot ({column}, {row}) at observer sequence {selected['sequence']}, "
                        f"dispose button at {discard_repair(selected['buttons'])['point']}", selected)
            self.panel_click(discard_repair)
            time.sleep(.28)
            self.key(0x0D)
            self.wait(lambda s: s["phase"] == "SHELTER" and s["warehouse"] == 35 - len(removed),
                      "confirmed disposal of one old fixture repair card", 5)
            removed.add(identifier)
            report = self.saved_native_state("SHELTER")
            assert set(report["profile"]["warehouse"]) == old_ids - removed
            assert set(report["profile"]["staging"]) == overflow

        order = sorted(overflow, key=lambda identifier: profile["staging"][identifier]["kind"] != "tower")
        for identifier in order:
            staged = self.saved_native_state("SHELTER")["profile"]["staging"]
            index = list(staged).index(identifier)

            def store_button(buttons):
                options = sorted((b for b in buttons if b["label"] == "入库"), key=lambda b: b["point"][1])
                return options[index] if len(options) > index else None

            self.panel_click(store_button)
            self.wait(lambda s: s["phase"] == "SHELTER" and s["staging"] == len(staged) - 1,
                      "the actual overflow item moved into the warehouse", 5)
            assert identifier in self.saved_native_state("SHELTER")["profile"]["warehouse"]

        organized = self.saved_native_state("SHELTER", "overflow-organized")
        assert not organized["profile"]["staging"]
        assert set(organized["profile"]["warehouse"]) == old_ids - removed | overflow
        assert set(organized["profile"]["receipts"]) == receipts
        self.screenshot("full-warehouse-organized")
        self.button("×", True)
        self.button("出击   →", True)
        state = self.wait(lambda s: s["phase"] == "FIELD" and not s.get("held"),
                          "organized real overflow unlocked the actual next sortie", 30)
        assert state["expedition"] == initial["run"]["expedition_id"] and state["receipts"] == len(receipts)
        assert state["map"] != initial["run"]["map_instance_id"] and state["staging"] == 0
        self.native_checkpoint(state, "warehouse-deployed")

    def run(self, stage, resume):
        if stage == "warehouse_gate":
            self.warehouse_gate()
            return
        if stage == "custody_recarry":
            self.custody_recarry()
            return
        state = self.deploy(resume=resume, launch_after_archive=stage == "campaign")
        expedition = state["expedition"]
        map_id = state["map"]
        if stage in ("final_flight", "final_end"):
            if state["tier"] != 3 or not state["camp_destroyed"]:
                raise RuntimeError("Expected a real third-tier defense after camp destruction")
            if stage == "final_end":
                self.final_end(state)
            else:
                self.confirm_final_flight(self.finish_defense(state), expedition, state["receipts"])
            return
        if stage == "north":
            self.enter_higher_tiers(expedition, state["receipts"])
            return
        if stage == "north_leg":
            self.north_leg(state)
            return
        if stage == "rush_demon":
            self.demon(rush=True)
            return
        if stage == "witness_demon":
            self.witness_demon()
            return
        if stage == "custody":
            self.custody(state)
            return
        if stage == "craft":
            if (resume and state["cell"][0] == 31 and 107 <= state["cell"][1] <= 112
                    and state["stats"].get("speed", 0) == 3
                    and len(self.carried(state, "form.extractor")) == 1):
                self.craft_route(recover_corridor=True)
                return
            self.rush_camp()
            self.secure_camp()
            self.return_to_spawn()
            if not self.field()["stats"].get("production", 0):
                self.build("tower", ((32, 121), (32, 122)), limit=2, strict=False)
            self.start_base()
            self.craft_route()
            return
        if stage == "campaign" and resume:
            called = bool(state["events"]["event_id"])
            if state["tier"] < 3 and (called or (state["tier"] == 1 and state["receipts"] == 0)):
                if not called:
                    self.rush_camp()
                    self.secure_camp()
                archived = self.helicopter()
                state = self.reopen_after_flight(archived, expedition, map_id, state["tier"])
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
    parser.add_argument("--stage", choices=("early", "evac", "demon", "rush_demon", "witness_demon",
                                           "campaign", "north", "north_leg", "craft", "custody",
                                           "custody_recarry", "final_flight", "final_end", "warehouse_gate"), default="evac")
    parser.add_argument("--resolution", default="1280x720")
    parser.add_argument("--frame-capture", type=Path)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--from-checkpoint", type=Path,
                        help="Load an unchanged verified living native field checkpoint in a new QA profile")
    args = parser.parse_args()
    if args.from_checkpoint:
        accepted = ("FIELD", "SHELTER") if args.stage == "warehouse_gate" else ("FIELD",)
        prepare_qa_checkpoint(args.from_checkpoint, args.profile, accepted)
        args.resume = True
    driver = Campaign(args.exe, args.evidence, args.profile, args.resolution, args.frame_capture)
    try:
        driver.run(args.stage, args.resume)
    except Exception as failure:
        if driver.hwnd and driver.process.poll() is None:
            try:
                stopped = driver.state()
                driver.record(f"failure: {failure}", stopped)
                if (stopped["phase"] == "FIELD" and stopped["focus"] and not stopped["paused"]
                        and stopped["hp"] > 0 and not driver.threats(stopped, 1.5)
                        and "Native F5 checkpoint" not in str(failure)):
                    driver.native_checkpoint(stopped, "stopped-route")
            except (RuntimeError, OSError, ValueError) as save_failure:
                print(f"Failure checkpoint could not be copied: {save_failure}", flush=True)
        raise
    finally:
        driver.close()
