"""Capture a continuous Windows campaign using ordinary mouse and keys."""

import argparse
import ctypes
import hashlib
import json
import math
import sys
import time
from ctypes import wintypes
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "acceptance"))
from campaign_driver import (
    Campaign,
    SIEGE_FRONT,
    SIEGE_REAR,
    SIEGE_SAFE,
    WEST_ROUTES,
    prepare_qa_checkpoint,
)


TICKS_PER_SECOND = 100


class ProcessMemory(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD),
        ("PeakWorkingSetSize", ctypes.c_size_t), ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t), ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t), ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t), ("PeakPagefileUsage", ctypes.c_size_t),
        ("PrivateUsage", ctypes.c_size_t),
    ]


class ProcessSampler:
    def __init__(self, pid):
        self.kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        self.psapi = ctypes.WinDLL("psapi", use_last_error=True)
        self.kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        self.kernel.OpenProcess.restype = wintypes.HANDLE
        self.kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        self.kernel.GetProcessTimes.argtypes = [wintypes.HANDLE] + [ctypes.POINTER(wintypes.FILETIME)] * 4
        self.kernel.GetProcessTimes.restype = wintypes.BOOL
        self.psapi.GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(ProcessMemory), wintypes.DWORD]
        self.psapi.GetProcessMemoryInfo.restype = wintypes.BOOL
        self.handle = self.kernel.OpenProcess(0x0400 | 0x0010, False, pid)
        if not self.handle:
            raise ctypes.WinError(ctypes.get_last_error())

    def read(self):
        memory = ProcessMemory()
        memory.cb = ctypes.sizeof(memory)
        if not self.psapi.GetProcessMemoryInfo(self.handle, ctypes.byref(memory), memory.cb):
            raise ctypes.WinError(ctypes.get_last_error())
        result = {"working_set_bytes": memory.WorkingSetSize, "private_bytes": memory.PrivateUsage,
                  "page_faults": memory.PageFaultCount}
        created, exited, kernel, user = (wintypes.FILETIME() for _ in range(4))
        if self.kernel.GetProcessTimes(self.handle, ctypes.byref(created), ctypes.byref(exited),
                                       ctypes.byref(kernel), ctypes.byref(user)):
            result["kernel_100ns"] = (kernel.dwHighDateTime << 32) | kernel.dwLowDateTime
            result["user_100ns"] = (user.dwHighDateTime << 32) | user.dwLowDateTime
        return result

    def close(self):
        if self.handle:
            self.kernel.CloseHandle(self.handle)
            self.handle = None


class LongCampaign(Campaign):
    def __init__(self, exe, evidence, profile, minimum_minutes, maximum_minutes):
        frames = evidence / f"{profile}.csv"
        super().__init__(exe, evidence, profile, "1920x1080", frames, switchable_observer=True)
        self.minimum_ticks = minimum_minutes * 60 * TICKS_PER_SECOND
        self.maximum_seconds = maximum_minutes * 60
        self.began = time.monotonic()
        self.deadline = None
        self.first_tick = None
        self.memory_log = self.evidence / f"{profile}-process.jsonl"
        self.sampler = None
        self.sample_at = 0.0
        self.sample_scene = None
        self.last_field_tick = None
        self.field_clock = None
        self.observed_field_ticks = 0
        self.receipt_map = None
        self.renewed_map = None

    def state(self):
        state = super().state()
        if state["phase"] == "FIELD":
            self.last_field_tick = state.get("tick", self.last_field_tick)
            if state.get("expedition") and state.get("tick") is not None:
                expedition, tick = state["expedition"], state["tick"]
                if self.field_clock is not None:
                    old_expedition, old_tick = self.field_clock
                    self.observed_field_ticks += max(0, tick - old_tick) if expedition == old_expedition else tick
                self.field_clock = expedition, tick
        scene = (state["phase"], state.get("map", state.get("run", {}).get("map")))
        now = time.monotonic()
        if scene != self.sample_scene or now >= self.sample_at:
            label = "phase or map changed" if scene != self.sample_scene else "periodic"
            self.sample_process(state, label)
            self.sample_scene = scene
        return state

    def sample_process(self, state, label):
        if self.sampler is None:
            self.sampler = ProcessSampler(self.process.pid)
        self.sample_at = time.monotonic() + 5
        nested = state.get("run", {})
        row = {"action": label, "wall_seconds": round(time.monotonic() - self.began, 3),
               "qpc_ns": time.perf_counter_ns(), "pid": self.process.pid,
               "phase": state["phase"], "map": state.get("map", nested.get("map")),
               "tier": state.get("tier", nested.get("tier")), "tick": state.get("tick", self.last_field_tick),
               "nodes": state.get("node_count"), "observer_mode": state.get("observer_mode"),
               "focus": state.get("focus"), "paused": state.get("paused"), **self.sampler.read()}
        with self.memory_log.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(row) + "\n")

    def close(self):
        try:
            super().close()
        finally:
            if self.sampler is not None:
                self.sampler.close()

    def record(self, label, s=None):
        state = self.state() if s is None else s
        fields = (
            "phase", "tick", "map", "expedition", "cell", "gold", "hp", "tier", "receipts",
            "paused", "mode", "observer_mode", "message", "events", "combat",
        )
        row = {key: state[key] for key in fields if key in state}
        if "tier" not in row and state.get("run", {}).get("tier") is not None:
            row["tier"] = state["run"]["tier"]
        row.update(action=label, wall_seconds=round(time.monotonic() - self.began, 3))
        if self.process is not None:
            row["pid"] = self.process.pid
        with self.log.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(row, ensure_ascii=False) + "\n")

    def field(self):
        if self.deadline is not None and time.monotonic() >= self.deadline:
            raise RuntimeError("The normal-speed campaign reached its wall-clock deadline")
        return super().field()

    def observation_mode(self, mode):
        if mode == "compact":
            self.observation_flag.touch(exist_ok=True)
        else:
            self.observation_flag.unlink(missing_ok=True)
        return self.wait(lambda state: state.get("observer_mode") == mode,
                         f"observer mode {mode}", 6)

    def defend(self, state, bounds=None):
        if state["hp"] <= 6 and self.threats(state, 2.25):
            compact = state.get("observer_mode") == "compact"
            if compact:
                self.observation_mode("full")
            self.dodge(bounds=bounds, fire=True)
            if compact:
                self.observation_mode("compact")
        else:
            self.fight_visible(state)

    def roadside_towers(self, state, limit):
        x, z = state["cell"]
        cells = self.cells(state)
        order = ((0, -1), (-1, 0), (1, 0), (-1, -1), (1, -1), (0, 1),
                 (-2, -1), (2, -1), (0, -2), (-1, 1), (1, 1))
        ground = tuple((x + dx, z + dz) for dx, dz in order
                       if cells.get((x + dx, z + dz), {}).get("kind") == "ground")
        return self.build("tower", ground, limit=limit, strict=False, ordered=True) if ground else []

    def return_to_spawn(self):
        x, z = self.field()["cell"]
        if 27 <= x <= 34 and z == 120:
            self.follow((31, 120), (31, 122))
            return
        super().return_to_spawn()

    def northern_route(self, landing=None):
        x, z = self.field()["cell"]
        if 27 <= x <= 34 and z == 120:
            self.follow((31, 120))
        return super().northern_route(landing)

    def axis(self, target, coordinate, offset=.5, guarded=False):
        try:
            return super().axis(target, coordinate, offset, guarded)
        except RuntimeError as error:
            if "obstructed by soil" not in str(error):
                raise
            state = self.field()
            side = 0 if coordinate == 0 else 2
            adjacent = list(state["cell"])
            adjacent[coordinate] += 1 if target + offset > state["player"][side] else -1
            cell = tuple(adjacent)
            tile = self.visible_target(cell, state)
            if not tile or tile.get("structure", {}).get("kind") != "tower" or tile["kind"] != "soil":
                raise
            self.select_recovery()
            state = self.wait(lambda row: row.get("mode") == "recover", "selected normal tower recovery")
            tile = self.visible_target(cell, state)
            if not tile:
                raise RuntimeError(f"No visible recovery face for the blocked route at {cell}") from error
            self.click(tile["screen"], state)
            self.wait(lambda row: row.get("phase") == "FIELD" and not self.cells(row).get(cell, {}).get("building"),
                      f"ordinary recovery freed the soil route at {cell}", 6)
            self.press(0x1B)
            return super().axis(target, coordinate, offset, guarded)

    def stay_at_fort(self, until, label):
        state = self.field()
        if state["tick"] >= until:
            return
        self.record(label, state)
        anchor = tuple(state["cell"])
        bounds = (anchor[0] - 3, anchor[0] + 3, anchor[1] - 3, anchor[1] + 3)
        self.observation_mode("compact")
        next_report = state["tick"] + 3000
        next_mine = state["tick"] + 1000
        last_demon = state["events"]["demon"]
        while True:
            state = self.field()
            tick = state["tick"]
            demon = state["events"]["demon"]
            if demon != last_demon:
                self.record(f"ordinary demon state {demon}", state)
                last_demon = demon
            if tick >= until:
                break
            if tick >= next_report:
                self.record("live fort, production, patrols and defense", state)
                next_report = tick + 3000
            if self.threats(state, 4.0):
                self.defend(state, bounds)
                continue
            soil = [tile for tile in state["cells"] if tile["c"][0] < anchor[0]
                    and tile["c"][1] >= anchor[1] and self.field_point(tile["screen"], state)]
            if tick >= next_mine and soil:
                tile = min(soil, key=lambda cell: cell["hp"])
                self.click(tile["screen"], state, .36)
                self.record(f"pistol worked exposed soil at {tile['c']}", state)
                next_mine = tick + 1600
            else:
                time.sleep(.25)
        self.observation_mode("full")
        self.record("completed the scheduled live fort interval")

    def fortify_and_build_bases(self):
        state = self.field()
        self.roadside_towers(state, limit=5)
        state = self.field()
        x, z = state["cell"]
        sites = ((x - 1, z), (x, z + 1), (x - 2, z), (x - 1, z + 1))
        self.build("base", sites, limit=2, strict=False, ordered=True)
        state = self.field()
        if (state["tier"] == 2 and state["hp"] <= 6 and state["stats"]["health"] == 2
                and state["gold"] >= 150 and not self.threats(state, 3.5)
                and any(button["label"] in ("研究", "基地服务") and not button["disabled"]
                        for button in state["buttons"])):
            self.paid_research(1, 150, "生命", "health")

    def north_transit(self, expedition, receipts):
        before = self.field()
        tier = before["tier"] + 1
        self.record(f"travel from tier {before['tier']} toward the north station", before)
        self.northern_route()
        self.sample_process(self.field(), "before north station transit")
        self.press("E")
        after = self.wait(lambda state: state["phase"] == "FIELD" and not state.get("held")
                          and state.get("tier") == tier, f"ordinary north station entered tier {tier}", 30)
        if (after["expedition"] != expedition or after["map"] == before["map"]
                or after["receipts"] != receipts or after["events"]["flight"] != "IDLE"):
            raise RuntimeError("North transit did not preserve the expedition and reset the map-local flight")
        self.sample_process(after, "after north station transit")
        return after

    def paid_battery(self):
        state = self.field()
        if state["gold"] < 110:
            return self.quick_campaign_siege()
        self.record("building the normal paid siege battery", state)
        self.return_to_spawn()
        self.follow((31, 120))
        rear = SIEGE_REAR + ((28, 120), (30, 121), (29, 121), (30, 118))
        self.build("tower", rear, limit=8, strict=False, ordered=True)
        self.follow((33, 120), guarded=True)
        front = SIEGE_FRONT + ((34, 118), (35, 119), (34, 120), (34, 121), (33, 122))
        self.build("tower", front, limit=10, strict=False, ordered=True)
        state = self.field()
        if not state["camp_destroyed"] and not self.threats(state, 2.3):
            self.follow((35, 120), guarded=True)
            self.build("tower", ((35, 122), (36, 122), (37, 122)), limit=3, strict=False, ordered=True)
        state = self.field()
        x, z = state["cell"]
        self.follow((x, 120), SIEGE_SAFE, guarded=bool(self.threats(state, 3.8)))
        for _ in range(45):
            state = self.field()
            if state["camp_destroyed"]:
                self.record("paid battery destroyed the camp behind the western fort", state)
                return state
            self.defend(state, bounds=(25, 34, 117, 125))
        return self.quick_campaign_siege()

    def reach_landing(self, landing):
        if landing[1] == 110:
            self.return_to_spawn()
            self.follow((31, 118), (32, 118), (32, 110), landing, guarded=True)
        elif landing[1] in (55, 86):
            state = self.field()
            west, middle, bend, _ = WEST_ROUTES[state["map_seed"]]
            self.return_to_spawn()
            self.follow((31, 118), (west, 118), (west, 115), (west, 96), (middle, 96), guarded=True)
            if landing[1] == 55:
                self.follow((middle, 64), (bend, 64), (bend, 55), landing, guarded=True)
            else:
                self.follow((middle, 86), landing, guarded=True)
        else:
            self.northern_route(landing=landing)

    def extraction(self, expedition, receipts, base=None, require_tier_three=True):
        if base is None:
            base = self.start_base()
        self.craft_supply(base, "item.signal", 5)
        self.button("电台", True)
        state = self.wait(lambda row: bool(row.get("events", {}).get("event_id")),
                          "ordinary radio allocated a landing and its pioneer queue", 8)
        landing = tuple(state["events"]["landing"])
        map_id = state["map"]
        self.reach_landing(landing)
        x, z = landing
        around = tuple((x + dx, z + dz) for dx, dz in (
            (-2, 0), (2, 0), (-2, -1), (2, 1), (0, -2), (0, 2), (-2, 1), (2, -1),
            (-1, -2), (1, -2), (-1, 2), (1, 2), (-3, 0), (3, 0),
        ))
        self.build("tower", around, limit=14, strict=True)
        self.press("F")
        state = self.wait(lambda row: row.get("events", {}).get("flight") == "DEFENDING",
                          "paid flare started the normal 120-second defense", 8)
        first_signal = state["events"]["first_signal"]
        self.observation_mode("compact")
        next_report = state["tick"] + 2000
        while True:
            state = self.field()
            flight = state["events"]["flight"]
            if flight == "BOARDING_WINDOW":
                if state["events"]["hold"] != 12000 or state["tick"] < first_signal + 12000:
                    raise RuntimeError("Unexpected defense time at helicopter arrival")
                self.record("actual 120-second flight defense completed", state)
                break
            if flight != "DEFENDING":
                raise RuntimeError(f"The active flight ended in {flight}")
            if state["tick"] >= next_report:
                self.record("full-rate defense progress", state)
                next_report = state["tick"] + 2000
            self.defend(state, bounds=(x - 2, x + 2, z - 2, z + 2))
        self.observation_mode("full")
        for _ in range(4):
            state = self.field()
            player = (state["player"][0], state["player"][2])
            if math.dist(player, (x + .5, z + .5)) > 1.0:
                state = self.follow((state["cell"][0], z), landing)
            self.sample_process(state, "before held E boarding")
            self.key("E", 3.22)
            result = self.fresh(state)
            if result["phase"] == "EXTRACT_COMMIT_PENDING":
                result = self.wait(lambda row: row["phase"] == "SHELTER",
                                   "waited for ordinary boarding settlement", 20)
            if result["phase"] == "SHELTER" and result["receipts"] == receipts + 1:
                saved = self.saved_native_state("SHELTER")
                if (saved["run"]["expedition_id"] != expedition
                        or f"{map_id}/extract" not in saved["profile"]["receipts"]):
                    raise RuntimeError("Committed native receipt does not match the boarding expedition and map")
                if require_tier_three and (saved["run"]["tier"] != 3 or not saved["profile"].get("completed_tier_three")):
                    raise RuntimeError("The committed receipt did not complete tier three")
                self.sample_process(result, "after committed shelter receipt")
                self.record("ordinary held E committed the helicopter receipt", result)
                return saved
            if result["phase"] != "FIELD" or result["events"]["flight"] != "BOARDING_WINDOW":
                break
        raise RuntimeError("Normal held E did not commit the helicopter receipt")

    def enter_checkpoint(self):
        start = self.deploy(resume=True)
        if (start["window"] != [1920, 1080] or start["observer_mode"] != "full"
                or start["tier"] != 1 or not start["camp_destroyed"] or start["receipts"] < 1):
            raise RuntimeError("The dedicated run needs the protected first-stage Windows checkpoint at 1920×1080")
        self.first_tick = start["tick"]
        self.deadline = time.monotonic() + self.maximum_seconds
        return start

    def tour(self):
        start = self.enter_checkpoint()
        expedition, receipts = start["expedition"], start["receipts"]
        map_ids = [start["map"]]
        self.secure_camp(quiet_seconds=15)
        self.fortify_and_build_bases()
        due = self.field()["events"]["due"]
        self.stay_at_fort(due + 1700, "signed first-stage fort and its live demon cycle")

        second = self.north_transit(expedition, receipts)
        map_ids.append(second["map"])
        self.paid_battery()
        self.secure_camp(quiet_seconds=15)
        self.fortify_and_build_bases()
        self.stay_at_fort(self.first_tick + self.minimum_ticks - 36000,
                          "second-stage siege recovery and live production")

        third = self.north_transit(expedition, receipts)
        map_ids.append(third["map"])
        self.paid_battery()
        self.secure_camp(quiet_seconds=15)
        self.fortify_and_build_bases()
        self.stay_at_fort(self.first_tick + self.minimum_ticks - 12000,
                          "third-stage preparation before the final flight")
        saved = self.extraction(expedition, receipts)
        self.screenshot("end-of-campaign")
        field_ticks = saved["run"]["tick"] - self.first_tick
        return {"result": "three_stage_tour_completed", "field_ticks": field_ticks,
                "field_seconds": field_ticks / TICKS_PER_SECOND, "maps": map_ids,
                "receipts_added": 1, "pid": self.process.pid}

    def continue_from_receipt(self, expedition, receipts, saved):
        self.receipt_map = saved["run"]["map_instance_id"]
        self.button("出击   →", True)
        continued = self.wait(lambda row: row["phase"] == "FIELD" and not row.get("held"),
                              "played the next map after the actual receipt", 30)
        if (continued["expedition"] != expedition or continued["map"] == self.receipt_map
                or continued["receipts"] != receipts + 1):
            raise RuntimeError("The post-receipt continuation did not load a distinct map")
        self.renewed_map = continued["map"]
        self.sample_process(continued, "continued after receipt on a renewed map")
        return continued

    def establish_post_archive_fort(self):
        self.return_to_spawn()
        self.build("base", ((30, 122), (31, 121)), limit=2, strict=True, ordered=True)
        self.roadside_towers(self.field(), limit=7)
        self.follow((31, 120))
        self.roadside_towers(self.field(), limit=8)
        self.follow((29, 120))
        self.fortify_and_build_bases()

    def remaining_live_duration(self):
        state = self.field()
        remaining = max(0, self.minimum_ticks - self.observed_field_ticks)
        self.stay_at_fort(state["tick"] + remaining + 100,
                          "continued live defensive play after the renewed map")
        if not self.renewed_map or self.observed_field_ticks < self.minimum_ticks:
            raise RuntimeError("The run lacks the required field time or post-receipt map change")

    def archive_first(self):
        start = self.enter_checkpoint()
        self.secure_camp(quiet_seconds=15)
        self.fortify_and_build_bases()
        saved = self.extraction(start["expedition"], start["receipts"], require_tier_three=False)
        self.continue_from_receipt(start["expedition"], start["receipts"], saved)
        self.establish_post_archive_fort()
        self.remaining_live_duration()
        return {"result": "live_duration_with_transit_and_extraction", "maps": [self.receipt_map, self.renewed_map],
                "field_ticks_lower_bound": self.observed_field_ticks, "defeats": 0, "pid": self.process.pid,
                "three_stage_tour_completed": False}

    def settled_defeat(self):
        state = self.state()
        if state["phase"] == "DEATH_COMMIT_PENDING":
            return self.wait(lambda row: row["phase"] == "RESULT",
                             "waited for ordinary defeat settlement", 20)
        return state

    def live_retry(self, cause):
        self.record(f"same-expedition tour stopped before completion: {cause}")
        defeats = 0
        while time.monotonic() < self.deadline:
            start = self.settled_defeat()
            self.observation_mode("full")
            if start["phase"] == "RESULT":
                defeats += 1
                self.record("ordinary defeat retained in the long measurement")
                self.button("同种子再出击", True)
                start = self.wait(lambda row: row["phase"] == "FIELD" and not row.get("held"),
                                  "normal same-seed retry in the same process", 30)
                if start["gold"] != 0:
                    raise RuntimeError("The retry did not begin at zero gold")
            elif (start["phase"] != "FIELD" or start["cell"][1] < 112
                  or start["events"]["flight"] != "IDLE"):
                raise RuntimeError("No ordinary defeat or defensible southern field is available for continuation")
            try:
                base = self.start_base()
                self.southern_gold(20, production=True)
                self.return_to_spawn()
                self.build("base", ((31, 121), (30, 122), (29, 123)), strict=False)
                self.roadside_towers(self.field(), limit=3)
                if self.renewed_map is None:
                    self.bank_wait(85)
                    saved = self.extraction(start["expedition"], start["receipts"], base, require_tier_three=False)
                    self.continue_from_receipt(start["expedition"], start["receipts"], saved)
                self.fortify_and_build_bases()
                self.remaining_live_duration()
                return {"result": "live_duration_with_transit_and_extraction", "maps": [self.receipt_map, self.renewed_map],
                        "field_ticks_lower_bound": self.observed_field_ticks, "defeats": defeats,
                        "pid": self.process.pid, "three_stage_tour_completed": False}
            except RuntimeError:
                if self.settled_defeat()["phase"] != "RESULT":
                    raise
        raise RuntimeError("The timed session ended before the fallback completed")

    def run_session(self, route):
        try:
            return self.tour() if route == "three-stage" else self.archive_first()
        except RuntimeError as error:
            if self.deadline is None:
                raise
            state = self.settled_defeat()
            can_continue = state["phase"] == "FIELD" and state["cell"][1] >= 112 and state["events"]["flight"] == "IDLE"
            if state["phase"] != "RESULT" and not can_continue:
                raise
            return self.live_retry(error)


def file_hash(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--profile", required=True)
    parser.add_argument("--from-checkpoint", required=True, type=Path)
    parser.add_argument("--checkpoint-sha256", required=True, help="Expected SHA-256 of the unchanged native checkpoint")
    parser.add_argument("--minimum-minutes", default=20, type=int)
    parser.add_argument("--maximum-minutes", default=35, type=int)
    parser.add_argument("--route", choices=("archive-first", "three-stage"), default="archive-first")
    args = parser.parse_args()
    if not 20 <= args.minimum_minutes <= args.maximum_minutes <= 35:
        parser.error("Choose a normal field duration inside the 20–35 minute acceptance window")
    if not (args.profile.startswith("perf_long_") and args.profile.isascii()
            and args.profile.isidentifier() and len(args.profile) <= 72):
        parser.error("Choose a fresh perf_long_ profile identifier")
    checkpoint_hash = file_hash(args.from_checkpoint)
    if checkpoint_hash != args.checkpoint_sha256.lower():
        parser.error("The verified Windows checkpoint SHA-256 does not match")
    envelope = json.loads(args.from_checkpoint.read_bytes())
    source = json.loads(envelope["payload"])
    if (source["run"]["tier"] != 1 or source["run"]["map_seed"] not in WEST_ROUTES
            or not source["profile"].get("receipts")):
        parser.error("The checkpoint needs the earlier genuine extraction and a surveyed first-stage map")
    game = LongCampaign(args.exe, args.evidence, args.profile, args.minimum_minutes, args.maximum_minutes)
    if any(path.exists() for path in (game.log, game.feed, game.observation_flag, game.frame_capture, game.memory_log)):
        parser.error("Choose a fresh evidence prefix and isolated profile")
    print(json.dumps({"checkpoint_sha256": checkpoint_hash, "exe_sha256": file_hash(game.exe), "route": args.route,
                      "profile": args.profile, "start_map": source["run"]["map_instance_id"],
                      "start_tick": source["run"]["tick"], "start_receipts": len(source["profile"]["receipts"])}),
          flush=True)
    prepare_qa_checkpoint(args.from_checkpoint, args.profile)
    try:
        print(json.dumps(game.run_session(args.route), ensure_ascii=False), flush=True)
    except Exception as error:
        if game.process is not None and game.process.poll() is None:
            try:
                game.record(f"campaign stopped: {error}")
            except RuntimeError:
                pass
        raise
    finally:
        game.close()


if __name__ == "__main__":
    main()
