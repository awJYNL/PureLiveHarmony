import { media } from '@kit.MediaKit';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { LivePlayLine } from '../../model/LiveModels';
import {
  LivePlayerEngine,
  PlayerEventCallbacks,
  PlayerPlaybackState,
  PlayerScaleMode
} from './LivePlayerEngine';

/**
 * HarmonyOS NEXT native AVPlayer implementation of LivePlayerEngine.
 * Uses media.createMediaSourceWithUrl(url, headers) + setMediaSource so custom
 * Referer / User-Agent / Cookie headers work natively for live streams.
 */
export class AvPlayerEngine implements LivePlayerEngine {
  readonly backendName: string = 'HarmonyOS AVPlayer';

  private player: media.AVPlayer | null = null;
  private surfaceId: string = '';
  private callbacks: PlayerEventCallbacks = {};
  private currentState: PlayerPlaybackState = 'idle';
  private pendingLine: LivePlayLine | null = null;
  private autoPlayOnPrepared: boolean = true;
  private currentVolume: number = 1.0;
  private isMuted: boolean = false;
  private scaleMode: PlayerScaleMode = 'fit';
  private openGeneration: number = 0;
  private localFd: number = -1;

  private closeLocalFd(): void {
    if (this.localFd >= 0) {
      try {
        fileIo.closeSync(this.localFd);
      } catch (_e) {
        // ignore
      }
      this.localFd = -1;
    }
  }

  setCallbacks(callbacks: PlayerEventCallbacks): void {
    this.callbacks = callbacks;
  }

  attachSurface(surfaceId: string): void {
    this.surfaceId = surfaceId;
    if (this.player && surfaceId.length > 0) {
      try {
        this.player.surfaceId = surfaceId;
      } catch (_e) {
        // surface will be attached on initialized state
      }
    }
    if (this.pendingLine && surfaceId.length > 0) {
      const line = this.pendingLine;
      this.pendingLine = null;
      void this.open(line, this.autoPlayOnPrepared);
    }
  }

  async open(line: LivePlayLine, autoPlay: boolean = true): Promise<void> {
    this.autoPlayOnPrepared = autoPlay;
    if (!this.surfaceId) {
      this.pendingLine = line;
      this.emitState('loading', '等待视频画面就绪...');
      return;
    }

    const gen = ++this.openGeneration;
    this.emitState('loading', `正在连接 ${line.lineName}...`);

    try {
      const av = await this.ensurePlayer();
      if (gen !== this.openGeneration) {
        return;
      }
      await av.reset();
      this.closeLocalFd();
      if (gen !== this.openGeneration) {
        return;
      }

      if (line.url.startsWith('file://')) {
        const localPath = line.url.substring(7);
        const f = fileIo.openSync(localPath, fileIo.OpenMode.READ_ONLY);
        this.localFd = f.fd;
        av.url = `fd://${f.fd}`;
        return;
      }

      const headers = line.headers ?? {};
      const hasHeaders = Object.keys(headers).length > 0;
      if (hasHeaders) {
        try {
          const mediaSource = media.createMediaSourceWithUrl(line.url, headers);
          const strategy: media.PlaybackStrategy = {
            preferredBufferDuration: 2,
            showFirstFrameOnPrepare: true
          };
          await av.setMediaSource(mediaSource, strategy);
        } catch (_sourceErr) {
          // Fallback to direct URL if MediaSource rejects header/format
          av.url = line.url;
        }
      } else {
        av.url = line.url;
      }
    } catch (err) {
      const e = err as BusinessError;
      this.emitError(e?.code ?? -1, e?.message ?? '播放器打开流失败');
    }
  }

  async play(): Promise<void> {
    if (!this.player) {
      return;
    }
    try {
      await this.player.play();
    } catch (_e) {
      // ignore invalid state
    }
  }

  async pause(): Promise<void> {
    if (!this.player) {
      return;
    }
    try {
      await this.player.pause();
    } catch (_e) {
      // ignore invalid state
    }
  }

  async stop(): Promise<void> {
    this.openGeneration++;
    this.pendingLine = null;
    if (!this.player) {
      this.emitState('stopped');
      return;
    }
    try {
      await this.player.stop();
      this.emitState('stopped');
    } catch (_e) {
      try {
        await this.player.reset();
      } catch (_e2) {
        // ignore
      }
      this.emitState('stopped');
    }
  }

  setVolume(volume: number): void {
    const clamped = Math.max(0, Math.min(1, volume));
    this.currentVolume = clamped;
    if (this.player && !this.isMuted) {
      try {
        this.player.setVolume(clamped);
      } catch (_e) {
        // ignore
      }
    }
  }

  setMuted(muted: boolean): void {
    this.isMuted = muted;
    if (this.player) {
      try {
        this.player.setVolume(muted ? 0 : this.currentVolume);
      } catch (_e) {
        // ignore
      }
    }
  }

  setScaleMode(mode: PlayerScaleMode): void {
    this.scaleMode = mode;
    if (this.player) {
      try {
        this.player.videoScaleType = mode === 'fill'
          ? media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP
          : media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
      } catch (_e) {
        // ignore
      }
    }
  }

  async release(): Promise<void> {
    this.openGeneration++;
    this.pendingLine = null;
    this.closeLocalFd();
    const av = this.player;
    this.player = null;
    if (av) {
      try {
        av.off('stateChange');
        av.off('error');
        av.off('videoSizeChange');
        av.off('bufferingUpdate');
        await av.release();
      } catch (_e) {
        // ignore
      }
    }
    this.emitState('idle');
  }

  private async ensurePlayer(): Promise<media.AVPlayer> {
    if (this.player) {
      return this.player;
    }
    const av = await media.createAVPlayer();
    this.bindEvents(av);
    this.player = av;
    return av;
  }

  private bindEvents(av: media.AVPlayer): void {
    av.on('stateChange', (state: string) => {
      switch (state) {
        case 'idle':
          this.emitState('idle');
          break;
        case 'initialized':
          if (this.surfaceId.length > 0) {
            av.surfaceId = this.surfaceId;
          }
          av.videoScaleType = this.scaleMode === 'fill'
            ? media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP
            : media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
          void av.prepare();
          break;
        case 'prepared':
          av.setVolume(this.isMuted ? 0 : this.currentVolume);
          if (av.width > 0 && av.height > 0) {
            this.callbacks.onVideoSizeChange?.(av.width, av.height);
          }
          if (this.autoPlayOnPrepared) {
            void av.play();
          } else {
            this.emitState('paused');
          }
          break;
        case 'playing':
          this.callbacks.onBufferingChange?.(false);
          if (av.width > 0 && av.height > 0) {
            this.callbacks.onVideoSizeChange?.(av.width, av.height);
          }
          this.emitState('playing');
          break;
        case 'paused':
          this.emitState('paused');
          break;
        case 'completed':
          this.emitState('completed', '直播流已结束');
          break;
        case 'stopped':
          this.emitState('stopped');
          break;
        case 'error':
          this.emitState('error', '播放器状态异常');
          break;
        default:
          break;
      }
    });

    av.on('videoSizeChange', (width: number, height: number) => {
      if (width > 0 && height > 0) {
        this.callbacks.onVideoSizeChange?.(width, height);
      }
    });

    av.on('bufferingUpdate', (infoType: media.BufferingInfoType, _value: number) => {
      if (infoType === media.BufferingInfoType.BUFFERING_START) {
        this.callbacks.onBufferingChange?.(true);
        if (this.currentState === 'playing') {
          this.emitState('buffering', '正在缓冲...');
        }
      } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
        this.callbacks.onBufferingChange?.(false);
        if (this.currentState === 'buffering') {
          this.emitState('playing');
        }
      }
    });

    av.on('error', (err: BusinessError) => {
      this.emitError(err?.code ?? -1, err?.message ?? '播放流失败');
    });
  }

  private emitState(state: PlayerPlaybackState, message?: string): void {
    this.currentState = state;
    this.callbacks.onStateChange?.(state, message);
  }

  private emitError(code: number, message: string): void {
    this.currentState = 'error';
    this.callbacks.onError?.(code, message);
    this.callbacks.onStateChange?.('error', message);
  }
}
