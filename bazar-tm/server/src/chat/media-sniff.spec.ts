import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { mediaType, mp4DurationMs, sniff } from './media-sniff';

function box(type: string, body: Buffer): Buffer {
  const head = Buffer.alloc(8);
  head.writeUInt32BE(8 + body.length, 0);
  head.write(type, 4, 'latin1');
  return Buffer.concat([head, body]);
}

function mvhd(version: 0 | 1, timescale: number, duration: number): Buffer {
  const body = Buffer.alloc(version === 1 ? 112 : 100);
  body[0] = version;
  if (version === 1) {
    body.writeUInt32BE(timescale, 20);
    body.writeBigUInt64BE(BigInt(duration), 24);
  } else {
    body.writeUInt32BE(timescale, 12);
    body.writeUInt32BE(duration, 16);
  }
  return box('mvhd', body);
}

const ftyp = (brand: string) => box('ftyp', Buffer.from(`${brand}\0\0\0\0${brand}`, 'latin1'));

describe('Chat file checks', () => {
  let dir: string;
  beforeAll(async () => {
    dir = await mkdtemp(join(tmpdir(), 'bazar-sniff-'));
  });
  afterAll(async () => {
    await rm(dir, { recursive: true, force: true });
  });

  const file = async (name: string, data: Buffer) => {
    const path = join(dir, name);
    await writeFile(path, data);
    return path;
  };

  it('knows containers by their first bytes, not by names', () => {
    expect(sniff(ftyp('isom'))).toEqual({ container: 'mp4', brand: 'isom' });
    expect(sniff(ftyp('M4A '))).toEqual({ container: 'mp4', brand: 'M4A ' });
    expect(sniff(ftyp('heic'))).toBeNull();
    expect(sniff(Buffer.from('OggS\0\x02', 'latin1'))).toEqual({ container: 'ogg', brand: null });
    expect(sniff(Buffer.from([0x1a, 0x45, 0xdf, 0xa3, 0x01]))).toEqual({ container: 'webm', brand: null });
    expect(sniff(Buffer.from('<html><script>alert(1)</script>'))).toBeNull();
    expect(sniff(Buffer.from([0xff, 0xd8, 0xff, 0xe0]))).toBeNull();
    expect(sniff(Buffer.alloc(0))).toBeNull();
  });

  it('serves each kind with a fixed content type', () => {
    expect(mediaType('video', { container: 'mp4', brand: 'mp42' })).toEqual({ mime: 'video/mp4', ext: 'mp4' });
    expect(mediaType('video', { container: 'mp4', brand: 'qt  ' })).toEqual({ mime: 'video/quicktime', ext: 'mov' });
    expect(mediaType('voice', { container: 'mp4', brand: 'M4A ' })).toEqual({ mime: 'audio/mp4', ext: 'm4a' });
    expect(mediaType('voice', { container: 'webm', brand: null })).toEqual({ mime: 'audio/webm', ext: 'webm' });
  });

  it('reads the length of MP4 files with the header at the start or at the end, 32- and 64-bit', async () => {
    const data = box('mdat', Buffer.alloc(5000, 1));
    expect(await mp4DurationMs(await file('start.m4a', Buffer.concat([ftyp('M4A '), box('moov', mvhd(0, 44_100, 44_100 * 3)), data])))).toBe(3000);
    expect(await mp4DurationMs(await file('end.mp4', Buffer.concat([ftyp('isom'), data, box('moov', mvhd(1, 600, 600 * 75))])))).toBe(75_000);
    // A 64-bit box size (size field = 1).
    const big = Buffer.alloc(16);
    big.writeUInt32BE(1, 0);
    big.write('free', 4, 'latin1');
    big.writeBigUInt64BE(16n, 8);
    expect(await mp4DurationMs(await file('large.mp4', Buffer.concat([ftyp('isom'), big, box('moov', mvhd(0, 1000, 1234))])))).toBe(1234);
  });

  it('gives up on broken files instead of reading past them', async () => {
    expect(await mp4DurationMs(await file('no-moov.mp4', Buffer.concat([ftyp('isom'), box('mdat', Buffer.alloc(100))])))).toBeNull();
    const broken = Buffer.concat([ftyp('isom'), Buffer.from([0, 0, 0, 3]), Buffer.from('junk', 'latin1')]);
    expect(await mp4DurationMs(await file('broken.mp4', broken))).toBeNull();
    const cut = Buffer.concat([ftyp('isom'), box('moov', mvhd(0, 1000, 1000))]).subarray(0, 40);
    expect(await mp4DurationMs(await file('cut.mp4', cut))).toBeNull();
    expect(await mp4DurationMs(await file('zero.mp4', Buffer.concat([ftyp('isom'), box('moov', mvhd(0, 0, 100))])))).toBeNull();
  });
});
