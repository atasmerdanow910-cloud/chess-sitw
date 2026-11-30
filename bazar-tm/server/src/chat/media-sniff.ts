import { open } from 'node:fs/promises';

/**
 * What a chat file really is, judged by its first bytes — never by its name or by what the phone
 * says. Videos and voice messages can't be re-encoded on a small server (no ffmpeg), so only
 * well-known containers are accepted and each is served with a fixed, harmless content type.
 */
export type Container = 'mp4' | 'ogg' | 'webm';

export interface Sniffed {
  container: Container;
  /** MP4 family: the "major brand" from the ftyp box (isom, mp42, M4A …). */
  brand: string | null;
}

/** Brands of the MP4 family that phones write for video and voice (Android, iOS, web). */
const MP4_BRANDS = new Set([
  'isom',
  'iso2',
  'iso4',
  'iso5',
  'iso6',
  'mp41',
  'mp42',
  'avc1',
  'M4V ',
  'M4VP',
  'M4A ',
  'M4B ',
  '3gp4',
  '3gp5',
  '3gp6',
  '3g2a',
  'qt  ',
  'MSNV',
  'dash',
]);

export function sniff(head: Buffer): Sniffed | null {
  if (head.length >= 12 && head.toString('latin1', 4, 8) === 'ftyp') {
    const brand = head.toString('latin1', 8, 12);
    return MP4_BRANDS.has(brand) ? { container: 'mp4', brand } : null;
  }
  if (head.length >= 4 && head.toString('latin1', 0, 4) === 'OggS') return { container: 'ogg', brand: null };
  if (head.length >= 4 && head.readUInt32BE(0) === 0x1a45dfa3) return { container: 'webm', brand: null };
  return null;
}

export async function sniffFile(path: string): Promise<Sniffed | null> {
  const fh = await open(path, 'r');
  try {
    const head = Buffer.alloc(32);
    const { bytesRead } = await fh.read(head, 0, 32, 0);
    return sniff(head.subarray(0, bytesRead));
  } finally {
    await fh.close();
  }
}

/** Content type and file extension we serve a chat file with. */
export function mediaType(kind: 'video' | 'voice', s: Sniffed): { mime: string; ext: string } {
  if (kind === 'video') {
    if (s.container === 'webm') return { mime: 'video/webm', ext: 'webm' };
    if (s.brand === 'qt  ') return { mime: 'video/quicktime', ext: 'mov' };
    return { mime: 'video/mp4', ext: 'mp4' };
  }
  if (s.container === 'ogg') return { mime: 'audio/ogg', ext: 'ogg' };
  if (s.container === 'webm') return { mime: 'audio/webm', ext: 'webm' };
  return { mime: 'audio/mp4', ext: 'm4a' };
}

/**
 * Length of an MP4/M4A file from its "mvhd" box, reading only box headers and the "moov" box
 * (the media data itself is skipped). Null when the file has no readable header.
 */
export async function mp4DurationMs(path: string): Promise<number | null> {
  const fh = await open(path, 'r');
  try {
    const size = (await fh.stat()).size;
    const header = Buffer.alloc(16);
    let pos = 0;
    for (let boxes = 0; pos + 8 <= size && boxes < 64; boxes += 1) {
      const { bytesRead } = await fh.read(header, 0, 16, pos);
      if (bytesRead < 8) return null;
      let boxSize = header.readUInt32BE(0);
      const type = header.toString('latin1', 4, 8);
      let headerLength = 8;
      if (boxSize === 1) {
        if (bytesRead < 16) return null;
        boxSize = Number(header.readBigUInt64BE(8));
        headerLength = 16;
      } else if (boxSize === 0) {
        boxSize = size - pos;
      }
      if (boxSize < headerLength) return null;
      if (type === 'moov') {
        const length = Math.min(boxSize - headerLength, size - pos - headerLength, 8 * 1024 * 1024);
        const moov = Buffer.alloc(length);
        await fh.read(moov, 0, length, pos + headerLength);
        return mvhdDuration(moov);
      }
      pos += boxSize;
    }
    return null;
  } finally {
    await fh.close();
  }
}

function mvhdDuration(moov: Buffer): number | null {
  let p = 0;
  while (p + 8 <= moov.length) {
    const size = moov.readUInt32BE(p);
    const type = moov.toString('latin1', p + 4, p + 8);
    if (type === 'mvhd') {
      const version = moov[p + 8];
      if (version === 1) {
        if (p + 40 > moov.length) return null;
        const timescale = moov.readUInt32BE(p + 28);
        const duration = Number(moov.readBigUInt64BE(p + 32));
        return timescale ? Math.round((duration * 1000) / timescale) : null;
      }
      if (p + 28 > moov.length) return null;
      const timescale = moov.readUInt32BE(p + 20);
      const duration = moov.readUInt32BE(p + 24);
      return timescale ? Math.round((duration * 1000) / timescale) : null;
    }
    if (size < 8) return null;
    p += size;
  }
  return null;
}
