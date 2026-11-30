"""Verify recovery and actual Windows drag-and-drop from a paid, nearby field tower."""
import argparse
import time
from pathlib import Path
from campaign_driver import Campaign, user32
from measure_fixture import clone_test_fixture


def drag(game, start, end, state):
    game.pointer(start, state)
    user32.mouse_event(2, 0, 0, 0, 0)
    try:
        for part in range(1, 13):
            xy = [a + (b-a)*part/12 for a,b in zip(start,end)]
            game.pointer(xy, state)
            time.sleep(.035)
    finally:
        user32.mouse_event(4, 0, 0, 0, 0)


def test(game):
    state = game.deploy(resume=True)
    tower = next(c for c in state["cells"] if c["structure"].get("kind") == "tower"
                 and c["aims_at"] == c["c"] and max(abs(a-b) for a,b in zip(c["c"], state["cell"])) <= 1)
    item_id = tower["building"]
    game.button("回收", True)
    state = game.wait(lambda s:s.get("mode")=="recover", "selected recovery mode")
    game.click(tower["screen"],state)
    game.wait(lambda s:s.get("items",{}).get(item_id,{}).get("location")=="ground","same paid tower became a physical card")
    game.key(0x1b)
    game.key("E")
    game.wait(lambda s:s.get("items",{}).get(item_id,{}).get("location")=="bag","recovered exact original ID into bag")
    game.key("B")
    state = game.wait(lambda s:any(b["label"]=="塔卡" for b in s.get("buttons",[])),"actual field card token visible")
    start = next(b["point"] for b in state["buttons"] if b["label"]=="塔卡")
    drag(game, start, [230,60], state)
    state = game.fresh(state)
    assert state["items"][item_id]["location"]=="bag" and state["panel"]
    game.record("actual Windows pointer released over HUD rejected and retained card",state)
    start = next(b["point"] for b in state["buttons"] if b["label"]=="塔卡")
    candidates = [c for c in state["cells"] if c["c"]!=tower["c"] and not c["building"] and not c["tower"]
                  and c["aims_at"]==c["c"] and 570<c["screen"][0]<1650 and 160<c["screen"][1]<920]
    target = min(candidates,key=lambda c: abs(c["c"][0]-state["cell"][0])+abs(c["c"][1]-state["cell"][1]))
    before=state["tick"]
    drag(game,start,target["screen"],state)
    deployed=game.wait(lambda s:any(c["c"]==target["c"] and c["building"]==item_id for c in s.get("cells",[])),
                       "actual Windows drag deployed exact original ID")
    assert deployed["tick"]>before and deployed["items"][item_id]["location"]=="deployed"
    game.screenshot("drag-deployed")


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("exe",type=Path)
    parser.add_argument("evidence",type=Path)
    parser.add_argument("--source",required=True)
    parser.add_argument("--profile",required=True)
    args=parser.parse_args()
    clone_test_fixture(args.source,args.profile)
    game=Campaign(args.exe,args.evidence,args.profile,"1920x1080")
    try:
        test(game)
    finally:
        game.close()
