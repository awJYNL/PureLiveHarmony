import { DanmakuMessage } from '../model/LiveModels';

interface ActiveBullet {
  text: string;
  color: string;
  x: number;
  y: number;
  width: number;
  speedPxPerSec: number;
  lane: number;
}

export class DanmakuOverlayController {
  private listener: ((msg: DanmakuMessage) => void) | null = null;
  private clearListener: (() => void) | null = null;

  bind(onPush: (msg: DanmakuMessage) => void, onClear: () => void): void {
    this.listener = onPush;
    this.clearListener = onClear;
  }

  unbind(): void {
    this.listener = null;
    this.clearListener = null;
  }

  push(msg: DanmakuMessage): void {
    this.listener?.(msg);
  }

  clear(): void {
    this.clearListener?.();
  }
}

/**
 * Canvas-driven scrolling danmaku overlay with track collision avoidance and stroke outline.
 */
@Component
export struct DanmakuOverlay {
  controller: DanmakuOverlayController = new DanmakuOverlayController();
  @Prop danmakuEnabled: boolean = true;
  @Prop paused: boolean = false;
  @Prop fontSize: number = 16;
  @Prop opacityLevel: number = 0.88;
  @Prop displayArea: number = 0.45;
  @Prop speedMultiplier: number = 1.0;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private bullets: ActiveBullet[] = [];
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private tickTimer: number = -1;
  private lastFrameMs: number = 0;

  aboutToAppear(): void {
    this.controller.bind(
      (msg: DanmakuMessage) => {
        this.enqueue(msg);
      },
      () => {
        this.bullets = [];
        this.clearCanvas();
      }
    );
    this.startLoop();
  }

  aboutToDisappear(): void {
    this.controller.unbind();
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
    this.bullets = [];
  }

  private startLoop(): void {
    if (this.tickTimer !== -1) {
      return;
    }
    this.lastFrameMs = Date.now();
    this.tickTimer = setInterval(() => {
      this.renderFrame();
    }, 33);
  }

  private clearCanvas(): void {
    if (this.canvasWidth > 0 && this.canvasHeight > 0) {
      this.ctx.clearRect(0, 0, this.canvasWidth, this.canvasHeight);
    }
  }

  private enqueue(msg: DanmakuMessage): void {
    if (!this.danmakuEnabled || this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }
    if (this.bullets.length >= 60) {
      return;
    }
    const lineHeight = Math.max(20, this.fontSize + 8);
    const maxHeight = Math.max(lineHeight, this.canvasHeight * Math.max(0.2, Math.min(1.0, this.displayArea)));
    const laneCount = Math.max(1, Math.floor(maxHeight / lineHeight));

    this.ctx.font = `600 ${this.fontSize}vp sans-serif`;
    const measured = this.ctx.measureText(msg.message);
    const textWidth = Math.max(36, measured.width);

    // Find lane with largest trailing clearance
    let chosenLane = 0;
    let bestClearance = -99999;
    for (let lane = 0; lane < laneCount; lane++) {
      let rightmost = 0;
      for (let i = 0; i < this.bullets.length; i++) {
        const b = this.bullets[i];
        if (b.lane === lane) {
          const right = b.x + b.width;
          if (right > rightmost) {
            rightmost = right;
          }
        }
      }
      const clearance = this.canvasWidth - rightmost;
      if (clearance > 24) {
        chosenLane = lane;
        bestClearance = clearance;
        break;
      }
      if (clearance > bestClearance) {
        bestClearance = clearance;
        chosenLane = lane;
      }
    }

    const baseSpeed = Math.max(70, (this.canvasWidth + textWidth) / 7.5);
    const speed = baseSpeed * Math.max(0.5, Math.min(2.0, this.speedMultiplier));
    this.bullets.push({
      text: msg.message,
      color: msg.color || '#FFFFFF',
      x: this.canvasWidth + 8,
      y: chosenLane * lineHeight + this.fontSize + 4,
      width: textWidth,
      speedPxPerSec: speed,
      lane: chosenLane
    });
  }

  private renderFrame(): void {
    const now = Date.now();
    const dt = Math.min(0.1, Math.max(0.01, (now - this.lastFrameMs) / 1000));
    this.lastFrameMs = now;

    if (this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }

    if (!this.danmakuEnabled) {
      if (this.bullets.length > 0) {
        this.bullets = [];
      }
      this.clearCanvas();
      return;
    }

    this.clearCanvas();
    if (this.bullets.length === 0) {
      return;
    }

    this.ctx.save();
    this.ctx.globalAlpha = Math.max(0.2, Math.min(1.0, this.opacityLevel));
    this.ctx.font = `600 ${this.fontSize}vp sans-serif`;
    this.ctx.lineWidth = 2.4;
    this.ctx.strokeStyle = '#CC000000';

    const alive: ActiveBullet[] = [];
    for (let i = 0; i < this.bullets.length; i++) {
      const b = this.bullets[i];
      if (!this.paused) {
        b.x -= b.speedPxPerSec * dt;
      }
      if (b.x + b.width > -12) {
        this.ctx.strokeText(b.text, b.x, b.y);
        this.ctx.fillStyle = b.color;
        this.ctx.fillText(b.text, b.x, b.y);
        alive.push(b);
      }
    }
    this.ctx.restore();
    this.bullets = alive;
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onAreaChange((_oldVal: Area, newVal: Area) => {
        this.canvasWidth = Number(newVal.width) || 0;
        this.canvasHeight = Number(newVal.height) || 0;
      })
  }
}
