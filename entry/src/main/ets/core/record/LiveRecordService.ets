import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { LivePlayLine, SiteId } from '../../model/LiveModels';
import { DEFAULT_DESKTOP_UA, HttpClient } from '../net/HttpClient';

export type RecordTaskStatus = 'recording' | 'stopped' | 'error';

export interface RecordTaskItem {
  id: string;
  siteId: SiteId;
  roomId: string;
  title: string;
  userName: string;
  fileName: string;
  filePath: string;
  format: 'ts' | 'flv';
  status: RecordTaskStatus;
  startedAt: number;
  endedAt: number;
  bytesWritten: number;
  errorMessage: string;
}

class ActiveRecordHandle {
  stopped: boolean = false;
  httpReq: http.HttpRequest | null = null;
  fd: number = -1;
}

function sanitizeFileSegment(raw: string): string {
  return raw.replace(/[\\/:*?"<>|\s]+/g, '_').slice(0, 32) || 'live';
}

function resolveSegmentUrl(playlistUrl: string, seg: string): string {
  if (seg.startsWith('http://') || seg.startsWith('https://')) {
    return seg;
  }
  const originMatch = playlistUrl.match(/^(https?:\/\/[^\/]+)/i);
  if (seg.startsWith('/') && originMatch) {
    return `${originMatch[1]}${seg}`;
  }
  const qIdx = playlistUrl.indexOf('?');
  const cleanUrl = qIdx >= 0 ? playlistUrl.substring(0, qIdx) : playlistUrl;
  const lastSlash = cleanUrl.lastIndexOf('/');
  const baseDir = lastSlash >= 0 ? cleanUrl.substring(0, lastSlash + 1) : `${cleanUrl}/`;
  return `${baseDir}${seg}`;
}

/**
 * Pure ArkTS live stream recorder (no FFmpeg required):
 * - HLS (.m3u8): polls live media playlist, downloads new TS/M4S segments and appends to local .ts file.
 * - FLV / raw HTTP stream: uses http.requestInStream + on('dataReceive') to write chunks directly to .flv file.
 */
export class LiveRecordService {
  private static instance: LiveRecordService | null = null;
  private tasks: RecordTaskItem[] = [];
  private handles: Map<string, ActiveRecordHandle> = new Map<string, ActiveRecordHandle>();
  private recordingsDir: string = '';

  private constructor() {}

  static getInstance(): LiveRecordService {
    if (!LiveRecordService.instance) {
      LiveRecordService.instance = new LiveRecordService();
    }
    return LiveRecordService.instance;
  }

  private ensureDir(): string {
    if (this.recordingsDir) {
      return this.recordingsDir;
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (!ctx) {
      throw new Error('无法获取应用存储目录');
    }
    const dir = `${ctx.filesDir}/recordings`;
    try {
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir);
      }
    } catch (_e) {
      try {
        fileIo.mkdirSync(dir);
      } catch (_e2) {
        // already exists
      }
    }
    this.recordingsDir = dir;
    return dir;
  }

  private bumpVersion(): void {
    const v = AppStorage.get<number>('recordVersion') ?? 0;
    AppStorage.setOrCreate('recordVersion', v + 1);
  }

  getTasks(): RecordTaskItem[] {
    return this.tasks.slice();
  }

  isRoomRecording(siteId: SiteId, roomId: string): boolean {
    for (let i = 0; i < this.tasks.length; i++) {
      const t = this.tasks[i];
      if (t.siteId === siteId && t.roomId === roomId && t.status === 'recording') {
        return true;
      }
    }
    return false;
  }

  scanLocalRecordings(): void {
    try {
      const dir = this.ensureDir();
      const names = fileIo.listFileSync(dir);
      const knownPaths = new Set<string>(this.tasks.map((t: RecordTaskItem) => t.filePath));
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        if (!name.endsWith('.ts') && !name.endsWith('.flv')) {
          continue;
        }
        const fullPath = `${dir}/${name}`;
        if (knownPaths.has(fullPath)) {
          continue;
        }
        let size = 0;
        let mtime = Date.now();
        try {
          const st = fileIo.statSync(fullPath);
          size = st.size;
          mtime = st.mtime * 1000;
        } catch (_e) {
          // ignore
        }
        this.tasks.push({
          id: `disk_${name}`,
          siteId: 'iptv',
          roomId: name,
          title: name,
          userName: '本地录像',
          fileName: name,
          filePath: fullPath,
          format: name.endsWith('.flv') ? 'flv' : 'ts',
          status: 'stopped',
          startedAt: mtime,
          endedAt: mtime,
          bytesWritten: size,
          errorMessage: ''
        });
      }
      this.bumpVersion();
    } catch (_e) {
      // ignore if dir not created yet
    }
  }

  startRecording(
    siteId: SiteId,
    roomId: string,
    title: string,
    userName: string,
    line: LivePlayLine
  ): RecordTaskItem {
    const dir = this.ensureDir();
    const isHls = line.format === 'hls' || line.url.toLowerCase().includes('.m3u8');
    const ext: 'ts' | 'flv' = isHls ? 'ts' : 'flv';
    const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
    const fileName = `${siteId}_${sanitizeFileSegment(userName || roomId)}_${stamp}.${ext}`;
    const filePath = `${dir}/${fileName}`;

    const task: RecordTaskItem = {
      id: `rec_${Date.now()}_${Math.floor(Math.random() * 1000)}`,
      siteId,
      roomId,
      title: title || `房间 ${roomId}`,
      userName: userName || roomId,
      fileName,
      filePath,
      format: ext,
      status: 'recording',
      startedAt: Date.now(),
      endedAt: 0,
      bytesWritten: 0,
      errorMessage: ''
    };
    this.tasks = [task, ...this.tasks];
    const handle = new ActiveRecordHandle();
    this.handles.set(task.id, handle);
    this.bumpVersion();

    if (isHls) {
      void this.runHlsRecorder(task, handle, line);
    } else {
      void this.runStreamRecorder(task, handle, line);
    }
    return task;
  }

  stopRecording(taskId: string): void {
    const handle = this.handles.get(taskId);
    if (handle) {
      handle.stopped = true;
      if (handle.httpReq) {
        try {
          handle.httpReq.destroy();
        } catch (_e) {
          // ignore
        }
        handle.httpReq = null;
      }
      if (handle.fd >= 0) {
        try {
          fileIo.closeSync(handle.fd);
        } catch (_e) {
          // ignore
        }
        handle.fd = -1;
      }
      this.handles.delete(taskId);
    }
    for (let i = 0; i < this.tasks.length; i++) {
      if (this.tasks[i].id === taskId && this.tasks[i].status === 'recording') {
        this.tasks[i].status = 'stopped';
        this.tasks[i].endedAt = Date.now();
        break;
      }
    }
    this.bumpVersion();
  }

  stopRoomRecording(siteId: SiteId, roomId: string): void {
    for (let i = 0; i < this.tasks.length; i++) {
      const t = this.tasks[i];
      if (t.siteId === siteId && t.roomId === roomId && t.status === 'recording') {
        this.stopRecording(t.id);
      }
    }
  }

  deleteRecording(taskId: string): void {
    this.stopRecording(taskId);
    const target = this.tasks.find((t: RecordTaskItem) => t.id === taskId);
    if (target) {
      try {
        fileIo.unlinkSync(target.filePath);
      } catch (_e) {
        // ignore
      }
    }
    this.tasks = this.tasks.filter((t: RecordTaskItem) => t.id !== taskId);
    this.bumpVersion();
  }

  private async runStreamRecorder(
    task: RecordTaskItem,
    handle: ActiveRecordHandle,
    line: LivePlayLine
  ): Promise<void> {
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        task.filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
      );
      handle.fd = file.fd;

      const req = http.createHttp();
      handle.httpReq = req;
      const headers: Record<string, string> = { 'User-Agent': DEFAULT_DESKTOP_UA };
      const keys = Object.keys(line.headers);
      for (let i = 0; i < keys.length; i++) {
        headers[keys[i]] = line.headers[keys[i]];
      }

      let lastBump = Date.now();
      req.on('dataReceive', (chunk: ArrayBuffer) => {
        if (handle.stopped || !file) {
          return;
        }
        try {
          fileIo.writeSync(file.fd, chunk);
          task.bytesWritten += chunk.byteLength;
          const now = Date.now();
          if (now - lastBump >= 1000) {
            lastBump = now;
            this.bumpVersion();
          }
        } catch (_e) {
          handle.stopped = true;
        }
      });

      await req.requestInStream(line.url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 0
      });
    } catch (err) {
      if (!handle.stopped) {
        task.status = 'error';
        task.errorMessage = err instanceof Error ? err.message : String(err);
      }
    } finally {
      if (handle.httpReq) {
        try {
          handle.httpReq.destroy();
        } catch (_e) {
          // ignore
        }
        handle.httpReq = null;
      }
      if (handle.fd >= 0) {
        try {
          fileIo.closeSync(handle.fd);
        } catch (_e) {
          // ignore
        }
        handle.fd = -1;
      }
      this.handles.delete(task.id);
      if (task.status === 'recording') {
        task.status = 'stopped';
        task.endedAt = Date.now();
      }
      this.bumpVersion();
    }
  }

  private async runHlsRecorder(
    task: RecordTaskItem,
    handle: ActiveRecordHandle,
    line: LivePlayLine
  ): Promise<void> {
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        task.filePath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
      );
      handle.fd = file.fd;

      let playlistUrl = line.url;
      const seenSegments = new Set<string>();
      const seenOrder: string[] = [];
      let emptyPolls = 0;

      while (!handle.stopped) {
        const resp = await HttpClient.get(playlistUrl, line.headers, 10000);
        const body = resp.body;
        const lines = body.split(/\r\n?|\n/);

        // Handle master playlist variant redirection
        if (body.includes('#EXT-X-STREAM-INF')) {
          let variant = '';
          for (let i = 0; i < lines.length; i++) {
            const l = lines[i].trim();
            if (l && !l.startsWith('#')) {
              variant = l;
              break;
            }
          }
          if (variant) {
            playlistUrl = resolveSegmentUrl(playlistUrl, variant);
            continue;
          }
        }

        const newSegs: string[] = [];
        for (let i = 0; i < lines.length; i++) {
          const l = lines[i].trim();
          if (!l || l.startsWith('#')) {
            continue;
          }
          const segUrl = resolveSegmentUrl(playlistUrl, l);
          if (!seenSegments.has(segUrl)) {
            seenSegments.add(segUrl);
            seenOrder.push(segUrl);
            newSegs.push(segUrl);
            if (seenOrder.length > 300) {
              const old = seenOrder.shift();
              if (old) {
                seenSegments.delete(old);
              }
            }
          }
        }

        if (newSegs.length === 0) {
          emptyPolls++;
          if (emptyPolls >= 20) {
            break;
          }
        } else {
          emptyPolls = 0;
          for (let i = 0; i < newSegs.length && !handle.stopped; i++) {
            const segBytes = await this.downloadBinary(newSegs[i], line.headers);
            if (segBytes && segBytes.byteLength > 0 && !handle.stopped) {
              fileIo.writeSync(file.fd, segBytes);
              task.bytesWritten += segBytes.byteLength;
              this.bumpVersion();
            }
          }
        }

        if (body.includes('#EXT-X-ENDLIST')) {
          break;
        }
        await new Promise<void>((resolve) => setTimeout(() => resolve(), 1500));
      }
    } catch (err) {
      if (!handle.stopped) {
        task.status = 'error';
        task.errorMessage = err instanceof Error ? err.message : String(err);
      }
    } finally {
      if (handle.fd >= 0) {
        try {
          fileIo.closeSync(handle.fd);
        } catch (_e) {
          // ignore
        }
        handle.fd = -1;
      }
      this.handles.delete(task.id);
      if (task.status === 'recording') {
        task.status = 'stopped';
        task.endedAt = Date.now();
      }
      this.bumpVersion();
    }
  }

  private async downloadBinary(url: string, headers: Record<string, string>): Promise<ArrayBuffer | null> {
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 10000,
        readTimeout: 15000
      });
      if (resp.responseCode >= 200 && resp.responseCode < 300 && resp.result instanceof ArrayBuffer) {
        return resp.result;
      }
    } catch (_e) {
      // skip dropped segment
    } finally {
      req.destroy();
    }
    return null;
  }
}
