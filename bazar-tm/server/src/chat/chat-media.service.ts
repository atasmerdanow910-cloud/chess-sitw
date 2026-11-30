import { HttpStatus, Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { and, eq, inArray, isNull, lt } from 'drizzle-orm';
import type { Request, Response } from 'express';
import multer, { MulterError } from 'multer';
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';
import { mkdir, readdir, readFile, rename, rm, stat, unlink, writeFile } from 'node:fs/promises';
import { join, resolve, sep } from 'node:path';
import { ApiError, errors } from '../common/api-error';
import { CONFIG } from '../config/config.module';
import { AppConfig } from '../config/env';
import { DB, Db } from '../db/db.module';
import { ChatMediaRow, chatMedia, MessageKind } from '../db/schema';
import { MediaService } from '../media/media.service';
import { mediaType, mp4DurationMs, sniffFile } from './media-sniff';

/** Limits per kind. The phone shrinks photos to 1280 px and compresses videos before sending. */
export const CHAT_LIMITS = {
  photo: 8 * 1024 * 1024,
  video: 30 * 1024 * 1024,
  voice: 6 * 1024 * 1024,
  thumb: 1024 * 1024,
  voiceMs: 5 * 60_000 + 2_000,
  videoMs: 10 * 60_000,
} as const;

const DAY_MS = 24 * 3600 * 1000;
const RESERVE_BYTES = 500 * 1024 * 1024;

export type MediaVariant = 'file' | 'thumb';

export interface MediaView {
  id: string;
  kind: MessageKind;
  /** Temporary signed links (relative to the API host); null once the file is deleted. */
  url: string | null;
  thumbUrl: string | null;
  mime: string;
  bytes: number;
  width: number | null;
  height: number | null;
  durationMs: number | null;
  /** The file was deleted after the keeping period (one year): show "file deleted". */
  deleted: boolean;
}

const invalidMedia = (message = 'This file type is not accepted') => new ApiError('invalid_media', HttpStatus.BAD_REQUEST, message);
const tooLarge = (limit: number) =>
  new ApiError('file_too_large', HttpStatus.PAYLOAD_TOO_LARGE, `The file is larger than ${Math.round(limit / 1024 / 1024)} MB`);

interface Incoming {
  file?: Express.Multer.File;
  thumb?: Express.Multer.File;
  fields: Record<string, unknown>;
}

/**
 * Photos, videos and voice messages of chats.
 *
 * - Stored in their own folder (CHAT_MEDIA_DIR), which nginx does not serve. A file can only be
 *   fetched with a signed link that the server gives to the two people of the conversation, and
 *   the link stops working after a few hours.
 * - Checked by content: photos are re-encoded like product photos (WebP, no EXIF/GPS); videos and
 *   voice must be MP4/M4A, Ogg or WebM by their first bytes, within the size limits.
 * - Kept for CHAT_MEDIA_DAYS (owner's decision: one year), then deleted; the message stays and says
 *   "file deleted". Uploads never attached to a message are removed after a day.
 */
@Injectable()
export class ChatMediaService implements OnModuleInit, OnModuleDestroy {
  private readonly log = new Logger('ChatMedia');
  private readonly root: string;
  private readonly incoming: string;
  private readonly key: Buffer;
  private readonly upload: ReturnType<ReturnType<typeof multer>['fields']>;
  private timer: NodeJS.Timeout | null = null;

  constructor(
    @Inject(CONFIG) private readonly config: AppConfig,
    @Inject(DB) private readonly db: Db,
    private readonly images: MediaService,
  ) {
    this.root = resolve(config.chat.mediaDir);
    this.incoming = join(this.root, '.incoming');
    this.key = createHmac('sha256', config.auth.jwtSecret).update('bazar-tm chat media links').digest();
    this.upload = multer({
      storage: multer.diskStorage({ destination: this.incoming, filename: (_req, _file, cb) => cb(null, randomUUID()) }),
      limits: { fileSize: CHAT_LIMITS.video, files: 2, fields: 4, parts: 8, fieldSize: 200 },
    }).fields([
      { name: 'file', maxCount: 1 },
      { name: 'thumb', maxCount: 1 },
    ]);
  }

  async onModuleInit(): Promise<void> {
    await mkdir(this.incoming, { recursive: true, mode: 0o700 });
    // Clean up once a few minutes after start, then every hour.
    this.timer = setTimeout(() => void this.cleanupLoop(), 5 * 60_000);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearTimeout(this.timer);
  }

  /** Reads a multipart upload (fields "file", optional "thumb", "kind", "durationMs") to temporary files. */
  async receive(req: Request, res: Response): Promise<Incoming> {
    await this.images.ensureSpace(this.root, RESERVE_BYTES);
    try {
      await new Promise<void>((done, fail) => this.upload(req, res, (error?: unknown) => (error ? fail(error) : done())));
    } catch (error) {
      await this.discard(req);
      if (error instanceof MulterError && error.code === 'LIMIT_FILE_SIZE') throw tooLarge(CHAT_LIMITS.video);
      throw invalidMedia('The upload could not be read');
    }
    const files = (req.files ?? {}) as Record<string, Express.Multer.File[]>;
    return { file: files.file?.[0], thumb: files.thumb?.[0], fields: (req.body ?? {}) as Record<string, unknown> };
  }

  /** Checks the received files and keeps them as a new, not yet attached chat file. */
  async store(conversationId: string, uploaderId: string, input: Incoming): Promise<ChatMediaRow> {
    const temp = [input.file?.path, input.thumb?.path].filter((p): p is string => !!p);
    try {
      const kind = input.fields.kind;
      if (kind !== 'photo' && kind !== 'video' && kind !== 'voice') {
        throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'kind must be photo, video or voice', { fields: ['kind'] });
      }
      if (!input.file) throw new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Attach the file in the "file" field', { fields: ['file'] });
      const folder = join(this.root, conversationId);
      await mkdir(folder, { recursive: true, mode: 0o700 });
      const name = randomUUID();
      const row = kind === 'photo' ? await this.photo(input.file, folder, name) : await this.av(kind, input, folder, name);
      const [saved] = await this.db
        .insert(chatMedia)
        .values({ conversationId, uploaderId, kind, ...row, path: `${conversationId}/${row.path}`, thumbPath: row.thumbPath && `${conversationId}/${row.thumbPath}` })
        .returning();
      return saved;
    } finally {
      for (const path of temp) await unlink(path).catch(() => undefined);
    }
  }

  view(row: ChatMediaRow | undefined | null): MediaView | null {
    if (!row) return null;
    const deleted = row.deletedAt !== null;
    return {
      id: row.id,
      kind: row.kind,
      url: deleted ? null : this.link(row.id, 'file'),
      thumbUrl: deleted || !row.thumbPath ? null : this.link(row.id, 'thumb'),
      mime: row.mime,
      bytes: row.bytes,
      width: row.width,
      height: row.height,
      durationMs: row.durationMs,
      deleted,
    };
  }

  /**
   * A link valid for CHAT_LINK_TTL_SECONDS. The expiry is rounded up to ten minutes, so loading the
   * same conversation twice gives the same links and the phone's cache is reused.
   */
  link(id: string, variant: MediaVariant, now = Date.now()): string {
    const step = 600;
    const expires = Math.ceil((now / 1000 + this.config.chat.linkTtlSeconds) / step) * step;
    return `/api/v1/chat-media/${id}/${variant}?e=${expires}&s=${this.sign(id, variant, expires)}`;
  }

  /** Sends the file if the link is genuine and still valid. Supports Range (video and voice players). */
  async serve(id: string, variant: string, expires: unknown, signature: unknown, res: Response): Promise<void> {
    if (variant !== 'file' && variant !== 'thumb') throw errors.notFound('File');
    const e = Number(expires);
    if (!Number.isInteger(e) || typeof signature !== 'string' || !this.genuine(id, variant, e, signature)) throw errors.notFound('File');
    if (e * 1000 < Date.now()) throw new ApiError('link_expired', HttpStatus.GONE, 'The link has expired: load the conversation again');
    const [row] = await this.db
      .select()
      .from(chatMedia)
      .where(and(eq(chatMedia.id, id), isNull(chatMedia.deletedAt)))
      .limit(1);
    const path = variant === 'thumb' ? row?.thumbPath : row?.path;
    if (!row || !path) throw errors.notFound('File');
    res.setHeader('Content-Type', variant === 'thumb' ? 'image/webp' : row.mime);
    res.setHeader('Cache-Control', 'private, max-age=86400, immutable');
    res.setHeader('Content-Disposition', 'inline');
    await new Promise<void>((done) =>
      res.sendFile(path, { root: this.root, dotfiles: 'deny', lastModified: false }, (error) => {
        if (error && !res.headersSent) res.status(404).json({ statusCode: 404, error: 'not_found', message: 'File not found' });
        done();
      }),
    );
  }

  /** Deletes the files of these rows; paths outside the chat folder are ignored. */
  async remove(rows: Array<Pick<ChatMediaRow, 'path' | 'thumbPath'>>): Promise<void> {
    for (const row of rows) {
      for (const path of [row.path, row.thumbPath]) {
        if (!path) continue;
        const full = resolve(this.root, path);
        if (full.startsWith(this.root + sep)) await unlink(full).catch(() => undefined);
      }
    }
  }

  /** Deletes files past the keeping period and uploads nobody attached. Returns how many of each. */
  async cleanup(now = new Date()): Promise<{ expired: number; orphans: number }> {
    const cutoff = new Date(now.getTime() - this.config.chat.mediaDays * DAY_MS);
    let expired = 0;
    for (;;) {
      const rows = await this.db
        .select({ id: chatMedia.id, path: chatMedia.path, thumbPath: chatMedia.thumbPath })
        .from(chatMedia)
        .where(and(isNull(chatMedia.deletedAt), lt(chatMedia.createdAt, cutoff)))
        .limit(200);
      if (rows.length === 0) break;
      await this.remove(rows);
      await this.db
        .update(chatMedia)
        .set({ deletedAt: now })
        .where(
          inArray(
            chatMedia.id,
            rows.map((r) => r.id),
          ),
        );
      expired += rows.length;
    }
    const orphans = await this.db
      .delete(chatMedia)
      .where(and(eq(chatMedia.attached, false), lt(chatMedia.createdAt, new Date(now.getTime() - DAY_MS))))
      .returning({ path: chatMedia.path, thumbPath: chatMedia.thumbPath });
    await this.remove(orphans);
    // Half-received uploads (a dropped connection) left in the incoming folder.
    for (const name of await readdir(this.incoming).catch(() => [] as string[])) {
      const full = join(this.incoming, name);
      const info = await stat(full).catch(() => null);
      if (info && now.getTime() - info.mtimeMs > 3600_000) await rm(full, { force: true });
    }
    return { expired, orphans: orphans.length };
  }

  private async cleanupLoop(): Promise<void> {
    try {
      const done = await this.cleanup();
      if (done.expired || done.orphans) this.log.log(`Chat files removed: ${done.expired} past the keeping period, ${done.orphans} never sent`);
    } catch (error) {
      this.log.warn(`Chat file cleanup failed: ${(error as Error).message}`);
    }
    this.timer = setTimeout(() => void this.cleanupLoop(), 3600_000);
    this.timer.unref();
  }

  private async photo(file: Express.Multer.File, folder: string, name: string) {
    if (file.size > CHAT_LIMITS.photo) throw tooLarge(CHAT_LIMITS.photo);
    const image = await this.images.encodeImage(await readFile(file.path), 1280, 400);
    await writeFile(join(folder, `${name}.webp`), image.main, { mode: 0o600, flag: 'wx' });
    await writeFile(join(folder, `${name}_t.webp`), image.thumb, { mode: 0o600, flag: 'wx' });
    return {
      path: `${name}.webp`,
      thumbPath: `${name}_t.webp`,
      mime: 'image/webp',
      bytes: image.main.length,
      width: image.width,
      height: image.height,
      durationMs: null,
    };
  }

  private async av(kind: 'video' | 'voice', input: Incoming, folder: string, name: string) {
    const file = input.file!;
    const limit = kind === 'video' ? CHAT_LIMITS.video : CHAT_LIMITS.voice;
    if (file.size > limit) throw tooLarge(limit);
    const sniffed = await sniffFile(file.path);
    if (!sniffed) throw invalidMedia(kind === 'video' ? 'Only MP4 or WebM videos are accepted' : 'Only M4A, Ogg or WebM voice messages are accepted');
    const type = mediaType(kind, sniffed);

    // The real length from the file when it says so; otherwise the phone's word, within the limits.
    const maxMs = kind === 'video' ? CHAT_LIMITS.videoMs : CHAT_LIMITS.voiceMs;
    const measured = sniffed.container === 'mp4' ? await mp4DurationMs(file.path) : null;
    const claimed = Number(input.fields.durationMs);
    const durationMs = measured ?? (Number.isInteger(claimed) && claimed >= 0 ? Math.min(claimed, maxMs) : null);
    if (durationMs !== null && durationMs > maxMs) {
      throw invalidMedia(kind === 'voice' ? 'A voice message is at most 5 minutes' : 'A video is at most 10 minutes');
    }

    let thumbPath: string | null = null;
    let width: number | null = null;
    let height: number | null = null;
    if (kind === 'video' && input.thumb) {
      if (input.thumb.size > CHAT_LIMITS.thumb) throw tooLarge(CHAT_LIMITS.thumb);
      const image = await this.images.encodeImage(await readFile(input.thumb.path), 480, 480);
      await writeFile(join(folder, `${name}_t.webp`), image.main, { mode: 0o600, flag: 'wx' });
      thumbPath = `${name}_t.webp`;
      width = image.width;
      height = image.height;
    }
    await rename(file.path, join(folder, `${name}.${type.ext}`));
    return { path: `${name}.${type.ext}`, thumbPath, mime: type.mime, bytes: file.size, width, height, durationMs };
  }

  private async discard(req: Request): Promise<void> {
    const files = Object.values((req.files ?? {}) as Record<string, Express.Multer.File[]>).flat();
    for (const f of files) await unlink(f.path).catch(() => undefined);
  }

  private sign(id: string, variant: MediaVariant, expires: number): string {
    return createHmac('sha256', this.key).update(`${id}.${variant}.${expires}`).digest('base64url').slice(0, 32);
  }

  private genuine(id: string, variant: MediaVariant, expires: number, signature: string): boolean {
    const expected = Buffer.from(this.sign(id, variant, expires));
    const given = Buffer.from(signature);
    return expected.length === given.length && timingSafeEqual(expected, given);
  }
}
