import { HttpStatus, Inject, Injectable, OnModuleInit } from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { mkdir, statfs, unlink, writeFile } from 'node:fs/promises';
import { join, resolve, sep } from 'node:path';
import sharp, { Metadata, OutputInfo } from 'sharp';
import { ApiError } from '../common/api-error';
import { CONFIG } from '../config/config.module';
import { AppConfig } from '../config/env';

export interface EncodedImage {
  main: Buffer;
  thumb: Buffer;
  width: number;
  height: number;
}

export interface SavedImage {
  /** Relative to the media folder, e.g. products/<shop>/<uuid>.webp */
  path: string;
  thumbPath: string;
  width: number;
  height: number;
  bytes: number;
}

/**
 * Biggest picture we decode: 25 megapixels (a 6000×4000 camera photo). A "picture bomb" (tiny file,
 * huge size) is refused before it eats the memory of a small server.
 */
const MAX_PIXELS = 25_000_000;
const MIN_FREE_BYTES = 300 * 1024 * 1024;
export const MAX_UPLOAD_BYTES = 8 * 1024 * 1024;
const ACCEPTED = new Set(['jpeg', 'png', 'webp']);

/** Largest width and height of a picture (fit inside, or cover and crop). */
interface Box {
  width: number;
  height: number;
}
const square = (size: number): Box => ({ width: size, height: size });

/** Home banners: 2:1, wide enough for a phone screen; a small copy for the owner's list. */
export const BANNER_SIZE: Box = { width: 1200, height: 600 };
const BANNER_THUMB: Box = { width: 480, height: 240 };

export const invalidImage = () => new ApiError('invalid_image', HttpStatus.BAD_REQUEST, 'Only JPEG, PNG or WebP photos are accepted');

/**
 * Photos are never stored as uploaded. Each one is checked by its content (not its name or the
 * phone's word), turned upright, re-encoded to WebP without EXIF data (no GPS location leaks),
 * shrunk to 1280 px plus a 400 px preview for lists, and saved under a random name.
 */
@Injectable()
export class MediaService implements OnModuleInit {
  private readonly root: string;
  /** One photo at a time: a small server must not decode several big pictures at once. */
  private queue: Promise<unknown> = Promise.resolve();

  constructor(@Inject(CONFIG) private readonly config: AppConfig) {
    this.root = resolve(config.media.dir);
    sharp.cache(false);
    sharp.concurrency(1);
  }

  async onModuleInit(): Promise<void> {
    await mkdir(this.root, { recursive: true });
  }

  url(path: string | null): string | null {
    return path ? `${this.config.media.urlPrefix}/${path}` : null;
  }

  saveProductPhoto(shopId: string, data: Buffer): Promise<SavedImage> {
    return this.serial(() => this.save(`products/${shopId}`, data, 'inside', square(1280), square(400)));
  }

  saveLogo(shopId: string, data: Buffer): Promise<SavedImage> {
    return this.serial(() => this.save(`logos/${shopId}`, data, 'cover', square(512), square(128)));
  }

  /** Cut to 2:1 around the middle: every banner fills the same frame on the home screen. */
  saveBanner(data: Buffer): Promise<SavedImage> {
    return this.serial(() => this.save('banners', data, 'cover', BANNER_SIZE, BANNER_THUMB));
  }

  /** Deletes files; a missing file is not an error. Paths outside the media folder are ignored. */
  async remove(...paths: Array<string | null | undefined>): Promise<void> {
    for (const path of paths) {
      if (!path) continue;
      const full = resolve(this.root, path);
      if (!full.startsWith(this.root + sep)) continue;
      await unlink(full).catch(() => undefined);
    }
  }

  private serial<T>(task: () => Promise<T>): Promise<T> {
    const run = this.queue.then(task, task);
    this.queue = run.catch(() => undefined);
    return run;
  }

  /**
   * Checks and re-encodes a picture without saving it (chat photos are stored in their own private
   * folder). One at a time, like product photos.
   */
  encodeImage(data: Buffer, size: number, thumbSize: number): Promise<EncodedImage> {
    return this.serial(() => this.encode(data, 'inside', square(size), square(thumbSize)));
  }

  /** Throws disk_full when less than [reserve] bytes are left in [dir]. */
  async ensureSpace(dir: string, reserve = MIN_FREE_BYTES): Promise<void> {
    const free = await statfs(dir);
    if (free.bavail * free.bsize < reserve) {
      throw new ApiError('disk_full', HttpStatus.INSUFFICIENT_STORAGE, 'The server is out of disk space');
    }
  }

  private async save(dir: string, data: Buffer, fit: 'inside' | 'cover', size: Box, thumbSize: Box): Promise<SavedImage> {
    await this.ensureSpace(this.root);
    const image = await this.encode(data, fit, size, thumbSize);
    const name = randomUUID();
    const folder = join(this.root, dir);
    await mkdir(folder, { recursive: true });
    await writeFile(join(folder, `${name}.webp`), image.main, { mode: 0o644, flag: 'wx' });
    await writeFile(join(folder, `${name}_t.webp`), image.thumb, { mode: 0o644, flag: 'wx' });
    return { path: `${dir}/${name}.webp`, thumbPath: `${dir}/${name}_t.webp`, width: image.width, height: image.height, bytes: image.main.length };
  }

  private async encode(data: Buffer, fit: 'inside' | 'cover', size: Box, thumbSize: Box): Promise<EncodedImage> {
    let metadata: Metadata;
    try {
      metadata = await sharp(data, { limitInputPixels: MAX_PIXELS }).metadata();
    } catch {
      throw invalidImage();
    }
    if (!metadata.format || !ACCEPTED.has(metadata.format) || !metadata.width || !metadata.height) throw invalidImage();
    if (metadata.width * metadata.height > MAX_PIXELS || (metadata.pages ?? 1) > 1) throw invalidImage();

    try {
      // rotate() applies the EXIF orientation; the output carries no metadata at all.
      const source = sharp(data, { limitInputPixels: MAX_PIXELS, failOn: 'error' }).rotate();
      const main: { data: Buffer; info: OutputInfo } = await source
        .clone()
        .resize(size.width, size.height, { fit, withoutEnlargement: fit === 'inside' })
        .webp({ quality: 80 })
        .toBuffer({ resolveWithObject: true });
      const thumb = await source
        .clone()
        .resize(thumbSize.width, thumbSize.height, { fit, withoutEnlargement: fit === 'inside' })
        .webp({ quality: 70 })
        .toBuffer();
      return { main: main.data, thumb, width: main.info.width, height: main.info.height };
    } catch {
      throw invalidImage();
    }
  }
}
