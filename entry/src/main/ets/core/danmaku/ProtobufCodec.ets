import { bytesToUtf8, utf8ToBytes } from '../../common/CryptoUtils';

/**
 * Schema-less Protobuf wire writer & reader for Douyin danmaku PushFrame / Response / ChatMessage.
 * Ported from PureLive packages/live_danmaku/lib/src/codec/protobuf.dart.
 */
export class ProtoWriter {
  private readonly out: number[] = [];

  private writeVarint(val: bigint): void {
    let v = val < BigInt(0) ? BigInt.asUintN(64, val) : val;
    while (v >= BigInt(0x80)) {
      this.out.push(Number((v & BigInt(0x7f)) | BigInt(0x80)));
      v >>= BigInt(7);
    }
    this.out.push(Number(v & BigInt(0x7f)));
  }

  writeInt(fieldNumber: number, value: number): void {
    this.writeVarint(BigInt((fieldNumber << 3) | 0));
    this.writeVarint(BigInt(Math.trunc(value)));
  }

  writeString(fieldNumber: number, value: string): void {
    const bytes = utf8ToBytes(value);
    this.writeBytes(fieldNumber, bytes);
  }

  writeBytes(fieldNumber: number, bytes: Uint8Array): void {
    this.writeVarint(BigInt((fieldNumber << 3) | 2));
    this.writeVarint(BigInt(bytes.length));
    for (let i = 0; i < bytes.length; i++) {
      this.out.push(bytes[i]);
    }
  }

  toBytes(): Uint8Array {
    return new Uint8Array(this.out);
  }
}

export class ProtoField {
  readonly wireType: number;
  readonly intVal: number;
  readonly bytesVal: Uint8Array;

  constructor(wireType: number, intVal: number = 0, bytesVal: Uint8Array = new Uint8Array(0)) {
    this.wireType = wireType;
    this.intVal = intVal;
    this.bytesVal = bytesVal;
  }
}

export class ProtoMessage {
  private readonly fields: Map<number, ProtoField[]> = new Map<number, ProtoField[]>();

  static decode(data: Uint8Array): ProtoMessage {
    const msg = new ProtoMessage();
    let pos = 0;
    const len = data.length;

    const readVarint = (): bigint => {
      let result = BigInt(0);
      let shift = BigInt(0);
      while (pos < len) {
        const b = data[pos++];
        result |= BigInt(b & 0x7f) << shift;
        if ((b & 0x80) === 0) {
          break;
        }
        shift += BigInt(7);
        if (shift > BigInt(70)) {
          break;
        }
      }
      return result;
    };

    while (pos < len) {
      const tag = Number(readVarint());
      const fieldNum = tag >>> 3;
      const wireType = tag & 0x07;
      if (fieldNum === 0) {
        break;
      }

      let field: ProtoField | null = null;
      if (wireType === 0) {
        const v = Number(readVarint());
        field = new ProtoField(0, v);
      } else if (wireType === 1) {
        pos += 8;
        field = new ProtoField(1, 0);
      } else if (wireType === 2) {
        const byteLen = Number(readVarint());
        if (byteLen < 0 || pos + byteLen > len) {
          break;
        }
        const slice = data.slice(pos, pos + byteLen);
        pos += byteLen;
        field = new ProtoField(2, 0, slice);
      } else if (wireType === 5) {
        pos += 4;
        field = new ProtoField(5, 0);
      } else {
        break;
      }

      if (field) {
        const arr = msg.fields.get(fieldNum) ?? [];
        arr.push(field);
        msg.fields.set(fieldNum, arr);
      }
    }
    return msg;
  }

  integer(fieldNum: number, fallback: number = 0): number {
    const arr = this.fields.get(fieldNum);
    if (arr && arr.length > 0) {
      return arr[0].intVal;
    }
    return fallback;
  }

  flag(fieldNum: number): boolean {
    return this.integer(fieldNum, 0) !== 0;
  }

  bytes(fieldNum: number): Uint8Array | null {
    const arr = this.fields.get(fieldNum);
    if (arr && arr.length > 0 && arr[0].wireType === 2) {
      return arr[0].bytesVal;
    }
    return null;
  }

  string(fieldNum: number, fallback: string = ''): string {
    const b = this.bytes(fieldNum);
    return b ? bytesToUtf8(b) : fallback;
  }

  message(fieldNum: number): ProtoMessage | null {
    const b = this.bytes(fieldNum);
    return b ? ProtoMessage.decode(b) : null;
  }

  messages(fieldNum: number): ProtoMessage[] {
    const arr = this.fields.get(fieldNum);
    const out: ProtoMessage[] = [];
    if (!arr) {
      return out;
    }
    for (let i = 0; i < arr.length; i++) {
      if (arr[i].wireType === 2) {
        out.push(ProtoMessage.decode(arr[i].bytesVal));
      }
    }
    return out;
  }
}
