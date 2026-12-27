import { LivePlayLine, StreamFormat } from '../../model/LiveModels';

export type PlayerPlaybackState =
  | 'idle'
  | 'loading'
  | 'playing'
  | 'paused'
  | 'buffering'
  | 'completed'
  | 'error'
  | 'stopped';

export type PlayerScaleMode = 'fit' | 'fill';

export interface PlayerEventCallbacks {
  onStateChange?: (state: PlayerPlaybackState, message?: string) => void;
  onVideoSizeChange?: (width: number, height: number) => void;
  onBufferingChange?: (buffering: boolean) => void;
  onError?: (code: number, message: string) => void;
}

/**
 * Pluggable player backend abstraction.
 * Phase 1 ships with AvPlayerEngine (HarmonyOS native AVPlayer + custom HTTP headers).
 * Future phases can plug in OhosIjkPlayerEngine or LibmpvNapiEngine without touching UI.
 */
export interface LivePlayerEngine {
  readonly backendName: string;
  setCallbacks(callbacks: PlayerEventCallbacks): void;
  attachSurface(surfaceId: string): void;
  open(line: LivePlayLine, autoPlay?: boolean): Promise<void>;
  play(): Promise<void>;
  pause(): Promise<void>;
  stop(): Promise<void>;
  setVolume(volume: number): void;
  setMuted(muted: boolean): void;
  setScaleMode(mode: PlayerScaleMode): void;
  release(): Promise<void>;
}

/**
 * Stream ordering and failover helper inspired by PureLive's live_media fallback module.
 * When running on native AVPlayer, prefers HLS (.m3u8) lines first if preferHls is enabled,
 * while preserving FLV/other lines as automatic fallback candidates.
 */
export class LiveMediaSelector {
  static inferFormat(url: string): StreamFormat {
    const lower = url.toLowerCase();
    if (lower.includes('.m3u8') || lower.includes('/hls/') || lower.includes('format=hls')) {
      return 'hls';
    }
    if (lower.includes('.flv') || lower.includes('/flv/') || lower.includes('format=flv')) {
      return 'flv';
    }
    return 'auto';
  }

  static orderLines(lines: LivePlayLine[], preferHls: boolean): LivePlayLine[] {
    if (lines.length <= 1) {
      return lines.slice();
    }
    const copy = lines.slice();
    copy.sort((a: LivePlayLine, b: LivePlayLine) => {
      const scoreA = LiveMediaSelector.scoreLine(a, preferHls);
      const scoreB = LiveMediaSelector.scoreLine(b, preferHls);
      return scoreB - scoreA;
    });
    return copy;
  }

  private static scoreLine(line: LivePlayLine, preferHls: boolean): number {
    const fmt = line.format === 'auto' ? LiveMediaSelector.inferFormat(line.url) : line.format;
    let score = 0;
    if (preferHls) {
      if (fmt === 'hls') {
        score += 100;
      } else if (fmt === 'auto') {
        score += 50;
      } else {
        score += 20;
      }
    } else {
      if (fmt === 'flv') {
        score += 100;
      } else if (fmt === 'hls') {
        score += 80;
      } else {
        score += 40;
      }
    }
    if (line.url.startsWith('https://')) {
      score += 5;
    }
    return score;
  }
}
