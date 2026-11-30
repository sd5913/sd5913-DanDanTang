"""Play an isolated prepared workload with a visible 1920x1080 Windows release."""
import argparse
import json
import os
import shutil
import sys
import time
from pathlib import Path
from window_play import Play


def clone_test_fixture(source, tag):
    for value in (source, tag):
        if not value.isascii() or not value.isidentifier() or len(value)>72:
            raise ValueError("Expected an isolated alphanumeric test profile")
    root=Path(os.environ["APPDATA"])/"ESTD-Native"/"qa"
    if not (root/source).is_dir():
        raise ValueError("Prepared test fixture is missing")
    target=root/tag
    target.mkdir(exist_ok=False)
    copied=0
    for name in ("profile-a.json","profile-b.json"):
        path=root/source/name
        if path.is_file():
            shutil.copyfile(path,target/name)
            copied+=1
    if not copied: raise ValueError("No native profile slots in fixture")


def viable(point,state):
    w,h=state["viewport"]
    x,y=point
    return 30<x<w-30 and 30<y<h-130 and not (x<615 and y<125) and not(x>w-220 and y<310)


def measure(play,seconds):
    play.start()
    play.wait(lambda state:state["sequence"]>=3,"isolated prepared profile ready")
    play.button("继续存档", True)
    state=play.wait(lambda s:s.get("phase")=="FIELD" and not s.get("held",False),"restored normal release field",25)
    if state["window"]!=[1920,1080] or state["paused"] or not state["focus"]:
        raise RuntimeError("Rendered measurement requires a focused 1920x1080 window")
    start=state["tick"]
    began=time.monotonic()
    last_record=-1
    last_mining=0
    while time.monotonic()-began<max(30,seconds*2.15):
        state=play.state()
        if state["phase"]!="FIELD":
            play.record("gameplay terminal",state)
            return {"result":"field_ended","phase":state["phase"],"wall_seconds":time.monotonic()-began}
        if state["paused"] or not state["focus"]: raise RuntimeError("Focus or pause interrupted the run")
        ticks=state["tick"]-start
        if ticks//100!=last_record and ticks//100%5==0:
            last_record=ticks//100
            play.record("load progress",state)
        if ticks>=seconds*100:
            play.record("normal clock workload interval complete",state)
            play.key(0x1B)
            play.wait(lambda row:row.get("paused",False),"measurement finished before screenshot and closing save")
            play.screenshot("load")
            return {"result":"interval_complete","ticks":ticks,"wall_seconds":time.monotonic()-began,
                    "hp":state["hp"],"phase":state["phase"],"events":state["events"],"combat":state["combat"]}
        targets=[]
        x,y,z=state["player"]
        for enemy in state["enemies"]:
            if viable(enemy["screen"],state):
                ex,_,ez=enemy["position"]
                targets.append(((ex-x)**2+(ez-z)**2,enemy["screen"]))
        soil=[c for c in state["cells"] if c["kind"]=="soil" and c["c"]==c["aims_at"] and viable(c["screen"],state) and not c["building"]]
        if soil and (not targets or state["tick"]>=last_mining+220):
            play.click(min(soil,key=lambda c:c["hp"])["screen"],state,.32)
            last_mining=state["tick"]
        elif targets:
            play.click(min(targets,key=lambda e:e[0])[1],state,.22)
        else:
            time.sleep(.13)
    return {"result":"wall_deadline","elapsed_ticks":state.get("tick",start)-start,"wall_seconds":time.monotonic()-began}


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("exe")
    parser.add_argument("evidence",type=Path)
    parser.add_argument("--source",required=True)
    parser.add_argument("--profile",required=True)
    parser.add_argument("--seconds",type=int,default=120)
    parser.add_argument("--presentation-60",action="store_true",help="Record a separate 60 FPS presentation sample")
    args=parser.parse_args()
    clone_test_fixture(args.source,args.profile)
    game=Play(args.exe,args.evidence,args.profile,"1920x1080",args.evidence/(args.profile+".csv"),
              measure_load=True,max_fps=60 if args.presentation_60 else None)
    try:
        result=measure(game,args.seconds)
        result["frame_limit"]=60 if args.presentation_60 else 0
        print(json.dumps(result,ensure_ascii=False))
        if result["result"]!="interval_complete": sys.exit(3)
    finally: game.close()
