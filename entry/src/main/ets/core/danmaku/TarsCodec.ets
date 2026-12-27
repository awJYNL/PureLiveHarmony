import { bytesToUtf8, utf8ToBytes } from '../../common/CryptoUtils';

/**
 * Schema-less Tars binary writer & reader for Huya danmaku protocol.
 * Ported from PureLive packages/live_core/lib/src/tars.dart.
 */
const TARS_INT8: number = 0;
const TARS_INT16: number = 1;
const TARS_INT32: number = 2;
const TARS_INT64: number = 3;
const TARS_FLOAT32: number = 4;
const TARS_FLOAT64: number = 5;
const TARS_STRING1: number = 6;
const TARS_STRING4: number = 7;
const TARS_MAP: number = 8;
const TARS_LIST: number = 9;
const TARS_STRUCT_BEGIN: number = 10;
const TARS_STRUCT_END: number = 11;
const TARS_ZERO: number = 12;
const TARS_SIMPLE_LIST: number = 13;

export class TarsWriter {
  private readonly out: number[] = [];

  private writeHead(type: number, tag: number): void {
    if (tag < 15) {
      this.out.push(((tag & 0x0f) << 4) | (type & 0x0f));
    } else {
      this.out.push(0xf0 | (type & 0x0f));
      this.out.push(tag & 0xff);
    }
  }

  writeInt(tag: number, value: number): void {
    if (value === 0) {
      this.writeHead(TARS_ZERO, tag);
    } else if (value >= -128 && value <= 127) {
      this.writeHead(TARS_INT8, tag);
      this.out.push(value & 0xff);
    } else if (value >= -32768 && value <= 32767) {
      this.writeHead(TARS_INT16, tag);
      this.out.push((value >> 8) & 0xff, value & 0xff);
    } else if (value >= -2147483648 && value <= 2147483647) {
      this.writeHead(TARS_INT32, tag);
      this.out.push((value >> 24) & 0xff, (value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff);
    } else {
      this.writeHead(TARS_INT64, tag);
      const bi = BigInt(Math.trunc(value));
      for (let shift = 56; shift >= 0; shift -= 8) {
        this.out.push(Number((bi >> BigInt(shift)) & BigInt(0xff)));
      }
    }
  }

  writeString(tag: number, value: string): void {
    const bytes = utf8ToBytes(value);
    if (bytes.length > 255) {
      this.writeHead(TARS_STRING4, tag);
      const len = bytes.length;
      this.out.push((len >> 24) & 0xff, (len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff);
    } else {
      this.writeHead(TARS_STRING1, tag);
      this.out.push(bytes.length & 0xff);
    }
    for (let i = 0; i < bytes.length; i++) {
      this.out.push(bytes[i]);
    }
  }

  writeBytes(tag: number, bytes: Uint8Array): void {
    this.writeHead(TARS_SIMPLE_LIST, tag);
    this.writeHead(TARS_INT8, 0);
    this.writeInt(0, bytes.length);
    for (let i = 0; i < bytes.length; i++) {
      this.out.push(bytes[i]);
    }
  }

  writeStringList(tag: number, items: string[]): void {
    this.writeHead(TARS_LIST, tag);
    this.writeInt(0, items.length);
    for (let i = 0; i < items.length; i++) {
      this.writeString(0, items[i]);
    }
  }

  toBytes(): Uint8Array {
    return new Uint8Array(this.out);
  }
}

export class TarsValue {
  readonly kind: string;
  readonly intVal: number;
  readonly strVal: string;
  readonly bytesVal: Uint8Array;
  readonly structVal: TarsStruct | null;
  readonly listVal: TarsValue[];

  constructor(
    kind: string,
    intVal: number = 0,
    strVal: string = '',
    bytesVal: Uint8Array = new Uint8Array(0),
    structVal: TarsStruct | null = null,
    listVal: TarsValue[] = []
  ) {
    this.kind = kind;
    this.intVal = intVal;
    this.strVal = strVal;
    this.bytesVal = bytesVal;
    this.structVal = structVal;
    this.listVal = listVal;
  }
}

export class TarsStruct {
  readonly fields: Map<number, TarsValue> = new Map<number, TarsValue>();

  static decode(data: Uint8Array): TarsStruct {
    const reader = new TarsReader(data);
    return reader.readStruct(0);
  }

  integer(tag: number, fallback: number = 0): number {
    const v = this.fields.get(tag);
    return v && v.kind === 'int' ? v.intVal : fallback;
  }

  string(tag: number, fallback: string = ''): string {
    const v = this.fields.get(tag);
    return v && v.kind === 'string' ? v.strVal : fallback;
  }

  bytes(tag: number): Uint8Array | null {
    const v = this.fields.get(tag);
    if (!v) {
      return null;
    }
    if (v.kind === 'bytes') {
      return v.bytesVal;
    }
    return null;
  }

  struct(tag: number): TarsStruct | null {
    const v = this.fields.get(tag);
    return v && v.kind === 'struct' ? v.structVal : null;
  }

  list(tag: number): TarsValue[] {
    const v = this.fields.get(tag);
    return v && v.kind === 'list' ? v.listVal : [];
  }
}

interface TarsHead {
  type: number;
  tag: number;
}

class TarsReader {
  private readonly data: Uint8Array;
  private readonly view: DataView;
  private pos: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
    this.view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  }

  private readHead(): TarsHead {
    const b = this.data[this.pos++];
    const type = b & 0x0f;
    let tag = (b >> 4) & 0x0f;
    if (tag === 15) {
      tag = this.data[this.pos++];
    }
    return { type, tag };
  }

  readStruct(depth: number): TarsStruct {
    const result = new TarsStruct();
    if (depth > 24) {
      return result;
    }
    while (this.pos < this.data.length) {
      const head = this.readHead();
      if (head.type === TARS_STRUCT_END) {
        break;
      }
      const val = this.readFieldValue(head.type, depth);
      if (val) {
        result.fields.set(head.tag, val);
      }
    }
    return result;
  }

  private readIntByType(type: number): number {
    if (type === TARS_ZERO) {
      return 0;
    }
    if (type === TARS_INT8) {
      const v = this.view.getInt8(this.pos);
      this.pos += 1;
      return v;
    }
    if (type === TARS_INT16) {
      const v = this.view.getInt16(this.pos, false);
      this.pos += 2;
      return v;
    }
    if (type === TARS_INT32) {
      const v = this.view.getInt32(this.pos, false);
      this.pos += 4;
      return v;
    }
    if (type === TARS_INT64) {
      const hi = this.view.getInt32(this.pos, false);
      const lo = this.view.getUint32(this.pos + 4, false);
      this.pos += 8;
      return hi * 4294967296 + lo;
    }
    return 0;
  }

  private readFieldValue(type: number, depth: number): TarsValue | null {
    if (type === TARS_ZERO || type === TARS_INT8 || type === TARS_INT16 || type === TARS_INT32 || type === TARS_INT64) {
      return new TarsValue('int', this.readIntByType(type));
    }
    if (type === TARS_FLOAT32) {
      const v = this.view.getFloat32(this.pos, false);
      this.pos += 4;
      return new TarsValue('int', v);
    }
    if (type === TARS_FLOAT64) {
      const v = this.view.getFloat64(this.pos, false);
      this.pos += 8;
      return new TarsValue('int', v);
    }
    if (type === TARS_STRING1) {
      const len = this.data[this.pos++];
      const slice = this.data.subarray(this.pos, this.pos + len);
      this.pos += len;
      return new TarsValue('string', 0, bytesToUtf8(slice));
    }
    if (type === TARS_STRING4) {
      const len = this.view.getUint32(this.pos, false);
      this.pos += 4;
      const slice = this.data.subarray(this.pos, this.pos + len);
      this.pos += len;
      return new TarsValue('string', 0, bytesToUtf8(slice));
    }
    if (type === TARS_SIMPLE_LIST) {
      this.readHead(); // element type (int8)
      const lenHead = this.readHead();
      const len = this.readIntByType(lenHead.type);
      const slice = this.data.slice(this.pos, this.pos + len);
      this.pos += len;
      return new TarsValue('bytes', 0, '', slice);
    }
    if (type === TARS_LIST) {
      const lenHead = this.readHead();
      const count = this.readIntByType(lenHead.type);
      const items: TarsValue[] = [];
      for (let i = 0; i < count && this.pos < this.data.length; i++) {
        const elemHead = this.readHead();
        const item = this.readFieldValue(elemHead.type, depth + 1);
        if (item) {
          items.push(item);
        }
      }
      return new TarsValue('list', 0, '', new Uint8Array(0), null, items);
    }
    if (type === TARS_MAP) {
      const lenHead = this.readHead();
      const count = this.readIntByType(lenHead.type);
      for (let i = 0; i < count && this.pos < this.data.length; i++) {
        const kHead = this.readHead();
        this.readFieldValue(kHead.type, depth + 1);
        const vHead = this.readHead();
        this.readFieldValue(vHead.type, depth + 1);
      }
      return new TarsValue('map');
    }
    if (type === TARS_STRUCT_BEGIN) {
      const nested = this.readStruct(depth + 1);
      return new TarsValue('struct', 0, '', new Uint8Array(0), nested);
    }
    return null;
  }
}
