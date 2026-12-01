import type { FullRun } from "./full-run.ts";
import { worldToCell } from "./player.ts";

export class FullAudio {
  private context?: AudioContext;
  private lastShot = -1;
  private lastEffect = -1;
  private lastRaid = -1;
  private nextSound = 0;
  private muted = false;
  private volume = .18;

  constructor(container: HTMLElement) {
    const box=document.createElement("details");
    box.innerHTML='<summary>声音</summary><label><input id="full-mute" type="checkbox"> 静音</label> <label>音量 <input id="full-volume" type="range" min="0" max="100" value="18"></label>';
    container.append(box);
    box.querySelector<HTMLInputElement>("#full-mute")!.onchange=e=>{this.muted=(e.target as HTMLInputElement).checked;};
    box.querySelector<HTMLInputElement>("#full-volume")!.oninput=e=>{this.volume=Number((e.target as HTMLInputElement).value)/100;};
    const unlock=()=>{
      try {this.context??=new AudioContext(); void this.context.resume().catch(()=>{});} catch { /* Audio is optional. */ }
    };
    window.addEventListener("pointerdown",unlock,{once:true});
    window.addEventListener("keydown",unlock,{once:true});
  }

  update(run: FullRun): void {
    const ctx=this.context;
    if (!ctx || ctx.state!=="running" || this.muted || this.volume<=0 || run.time<this.nextSound) return;
    const fx=run.build.attackEffects.at(-1);
    const shot=run.armory.shots.at(-1);
    let pitch=0, duration=.045;
    const { lastRaidAt, cell: campCell } = run.forces.camp;
    if (lastRaidAt !== undefined && lastRaidAt !== this.lastRaid && run.time - lastRaidAt < 1200 && run.isVisible(campCell)) {
      this.lastRaid = lastRaidAt;
      pitch = 145;
      duration = .18;
    } else if (fx && fx.id!==this.lastEffect && run.isVisible(worldToCell(fx.to.x,fx.to.y))) {
      this.lastEffect=fx.id;
      pitch=fx.formId==="form.sniper"?460:fx.formId==="form.shotgun"?105:fx.formId==="form.extractor"?620:215;
      duration=fx.formId==="form.sniper"?.11:.055;
    } else if (shot && shot.at!==this.lastShot && shot.source!=="tower" && run.time-shot.at<100) {
      this.lastShot=shot.at;pitch=shot.hit==="soil"?170:shot.source==="smg"?290:240;
    }
    if (!pitch) return;
    this.nextSound=run.time+55;
    const start=ctx.currentTime,node=ctx.createOscillator(),gain=ctx.createGain();
    node.type="triangle";node.frequency.setValueAtTime(pitch,start);node.frequency.exponentialRampToValueAtTime(pitch*.38,start+duration);
    gain.gain.setValueAtTime(.0001,start);gain.gain.exponentialRampToValueAtTime(Math.max(.0002,this.volume*.12),start+.004);
    gain.gain.exponentialRampToValueAtTime(.0001,start+duration);
    node.connect(gain);gain.connect(ctx.destination);node.onended=()=>{node.disconnect();gain.disconnect();};
    node.start(start);node.stop(start+duration);
  }
}
