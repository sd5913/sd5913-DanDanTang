"""Exercise the native Windows release through its own window using keyboard and mouse."""
import argparse
import ctypes
import json
import os
import subprocess
import time
from ctypes import wintypes
from pathlib import Path

user32 = ctypes.WinDLL("user32", use_last_error=True)
user32.SetProcessDPIAware()
user32.GetForegroundWindow.restype = wintypes.HWND
CALLBACK = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
user32.mouse_event.argtypes = [wintypes.DWORD, wintypes.DWORD, wintypes.DWORD, wintypes.DWORD, ctypes.c_size_t]
user32.keybd_event.argtypes = [wintypes.BYTE, wintypes.BYTE, wintypes.DWORD, ctypes.c_size_t]

class Play:
    def __init__(self, exe, evidence, profile, resolution="1280x720", frame_capture=None, measure_load=False,
                 switchable_observer=False, max_fps=None):
        self.measure_load = measure_load
        self.max_fps = max_fps
        self.exe = Path(exe).resolve(strict=True)
        self.evidence = Path(evidence).resolve()
        self.evidence.mkdir(parents=True, exist_ok=True)
        self.feed = self.evidence / (profile + "-observation.json")
        self.observation_flag = self.feed.with_suffix(".json.compact") if switchable_observer else None
        self.log = self.evidence / (profile + "-actions.jsonl")
        self.profile = profile
        self.process = None
        self.hwnd = None
        self.resolution = resolution
        self.frame_capture = frame_capture

    def start(self):
        self.boot = time.time()
        def unused(path):
            if not path.exists(): return path
            number=2
            while True:
                candidate=path.with_name(path.stem+"-part"+str(number)+path.suffix)
                if not candidate.exists(): return candidate
                number+=1
        engine_log=unused(self.evidence/(self.profile+"-godot.log"))
        args=[str(self.exe), "--fullscreen" if self.resolution=="1920x1080" else "--windowed", "--resolution", self.resolution,
            "--log-file", str(engine_log), "--",
            "--test-profile="+self.profile, "--observation="+str(self.feed)]
        if self.max_fps is not None:
            args[1:1] = ["--max-fps", str(self.max_fps)]
        if self.frame_capture: args.append("--frame-capture="+str(unused(Path(self.frame_capture).resolve())))
        if self.measure_load: args.append("--measure-load")
        if self.observation_flag: args.append("--observation-compact-flag="+str(self.observation_flag))
        self.process = subprocess.Popen(args,cwd=self.exe.parent)
        windows = []
        @CALLBACK
        def find(hwnd, _):
            pid = wintypes.DWORD()
            user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
            if pid.value == self.process.pid and user32.IsWindowVisible(hwnd) and user32.GetWindowTextLengthW(hwnd)>0:
                windows.append(hwnd)
            return True
        end = time.monotonic()+30
        while not windows and time.monotonic()<end and self.process.poll() is None:
            user32.EnumWindows(find,0)
            time.sleep(.06)
        if not windows: raise RuntimeError("No visible window for requested game process")
        self.hwnd=windows[0]
        user32.ShowWindow(self.hwnd,5)
        user32.SetForegroundWindow(self.hwnd)
        self.wait(lambda s:s["focus"], "focused native window", 12)
        return self.state()

    def state(self):
        if self.process.poll() is not None: raise RuntimeError("Game exited: "+str(self.process.returncode))
        for _ in range(50):
            try:
                if self.feed.stat().st_mtime>=self.boot:
                    return json.loads(self.feed.read_text(encoding="utf-8-sig"))
            except (OSError,ValueError): pass
            time.sleep(.03)
        raise RuntimeError("Isolated game state not observable")

    def record(self,label,s=None):
        s=s or self.state()
        keys=("phase","tick","map","expedition","cell","gold","hp","paused","mode","message","panel","equipped","events","combat")
        compact={k:s[k] for k in keys if k in s}
        with self.log.open("a",encoding="utf-8") as f:
            f.write(json.dumps({"action":label,**compact},ensure_ascii=False)+"\n")

    def wait(self,check,label,seconds=5):
        deadline=time.monotonic()+seconds
        last={}
        while time.monotonic()<deadline:
            last=self.state()
            if check(last):
                self.record(label,last)
                return last
            time.sleep(.07)
        raise RuntimeError(f"{label}: phase={last.get('phase')}, mode={last.get('mode')}, message={last.get('message')}, pause={last.get('paused')}")

    def focus(self):
        if user32.GetForegroundWindow()!=self.hwnd:
            raise RuntimeError("Input halted because another window owns focus")

    def key(self,vk,seconds=.07):
        self.focus()
        key=ord(vk) if isinstance(vk,str) else vk
        scan=user32.MapVirtualKeyW(key,0)
        user32.keybd_event(key,scan,0,0)
        try: time.sleep(seconds)
        finally: user32.keybd_event(key,scan,2,0)

    def pointer(self,xy,s):
        self.focus()
        pt=wintypes.POINT(0,0)
        rect=wintypes.RECT()
        user32.ClientToScreen(self.hwnd,ctypes.byref(pt))
        user32.GetClientRect(self.hwnd,ctypes.byref(rect))
        px=round(xy[0]*rect.right/s["viewport"][0])
        py=round(xy[1]*rect.bottom/s["viewport"][1])
        if not (0<=px<rect.right and 0<=py<rect.bottom):
            raise RuntimeError("Target lies outside game client")
        user32.SetCursorPos(pt.x+px,pt.y+py)
        time.sleep(.06)

    def click(self,xy,s,hold=.08):
        self.pointer(xy,s)
        user32.mouse_event(2,0,0,0,0)
        try: time.sleep(hold)
        finally: user32.mouse_event(4,0,0,0,0)

    def button(self,word,exact=False):
        s=self.state()
        for b in s["buttons"]:
            if not b["disabled"] and (b["label"]==word if exact else word in b["label"]):
                self.click(b["point"],s)
                return
        raise RuntimeError(f"Button {word!r} missing from {[v['label'] for v in s['buttons']]}")

    def screenshot(self,name):
        from PIL import ImageGrab
        pt=wintypes.POINT()
        rect=wintypes.RECT()
        user32.ClientToScreen(self.hwnd,ctypes.byref(pt))
        user32.GetClientRect(self.hwnd,ctypes.byref(rect))
        ImageGrab.grab((pt.x,pt.y,pt.x+rect.right,pt.y+rect.bottom)).save(self.evidence/(self.profile+"-"+name+".png"))

    def close(self):
        if self.process and self.process.poll() is None and self.hwnd:
            user32.PostMessageW(self.hwnd,0x0010,0,0)
            self.process.wait(timeout=120)

    def opening(self,seed):
        self.start()
        self.wait(lambda s:s["sequence"]>=5,"preparation screen rendered")
        self.screenshot("shelter")
        self.button("随机",True)
        for char in str(seed): self.key(char)
        self.button("出击   →",True)
        s=self.wait(lambda s:s["phase"]=="FIELD" and s.get("tick",0)>5,"deployment",25)
        assert s["gold"]==0 and s["tier"]==1 and not s["camp_destroyed"]
        initial_map=s["map"]
        first=s["player"]
        self.wait(lambda st:st["sequence"]>=s["sequence"]+3,"terrain and input active",20)
        self.screenshot("opening")
        self.key("W",.90)
        s=self.wait(lambda s:s["player"][2]<first[2]-.12,"W actually moves player")
        self.screenshot("field")
        for _ in range(14):
            s=self.state()
            if s["gold"]>=5: break
            candidates=[c for c in s["cells"] if c["kind"]=="soil" and c["aims_at"]==c["c"]
                and c["hp"]<=5 and 0<c["screen"][0]<s["viewport"][0] and 130<c["screen"][1]<s["viewport"][1]-130]
            if not candidates: raise RuntimeError("Visible ground targets unavailable")
            candidates.sort(key=lambda c:sum((a-b)**2 for a,b in zip(s["cell"],c["c"])))
            self.click(candidates[0]["screen"],s,1.25)
            time.sleep(.38)
        s=self.wait(lambda s:s["gold"]>=5,"mined at least five gold",3)
        before=s["gold"]
        self.key("T")
        s=self.wait(lambda s:s["mode"]=="build_tower","tower construction tool")
        tiles=[c for c in s["cells"] if not c["tower"] and c["aims_at"]==c["c"] and c["c"]!=s["cell"]
              and 100<c["screen"][0]<s["viewport"][0]-200 and 130<c["screen"][1]<s["viewport"][1]-130]
        assert tiles,"No legal visible tower placement"
        tiles.sort(key=lambda c:sum((a-b)**2 for a,b in zip(s["cell"],c["c"])))
        attempted=set()
        for c in tiles:
            if tuple(c["c"]) in attempted: continue
            attempted.add(tuple(c["c"]))
            self.click(c["screen"],s,.15)
            time.sleep(.45)
            current=self.state()
            self.record("tower target "+str(c["c"]),current)
            if current["gold"]<=before-5: break
        s=self.wait(lambda s:s["gold"]==before-5,"paid for a tower through the construction tool")
        cell = c["c"]
        elapsed_tick = s["tick"] + 20
        self.pointer(c["screen"], s)
        self.wait(lambda state:state["selected"]==cell and state["tick"]>=elapsed_tick,
                  "hovered the paid tower until the attribute panel refreshed")
        self.screenshot("tower-attributes")
        self.key(0x1b)
        self.key("B")
        self.wait(lambda s:s.get("panel"),"opened backpack")
        self.screenshot("inventory")
        self.key(0x1b)
        self.key(0x1b)
        s=self.wait(lambda s:s["paused"],"paused")
        tick=s["tick"]
        time.sleep(.6)
        assert self.state()["tick"]==tick
        self.button("保存并返回准备页")
        self.wait(lambda s:s["phase"]=="SHELTER","saved checkpoint and returned")
        self.close()
        self.start()
        self.button("继续存档")
        self.wait(lambda s:s["phase"]=="FIELD" and s["map"]==initial_map and s["gold"]==before-5,
                  "resumed same paid tower and expedition after closing process",20)
        self.screenshot("reopened")
        self.close()

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("exe")
    parser.add_argument("evidence")
    parser.add_argument("--profile",required=True)
    parser.add_argument("--seed",type=int,default=12)
    args=parser.parse_args()
    play=Play(args.exe,args.evidence,args.profile)
    try: play.opening(args.seed)
    finally: play.close()
