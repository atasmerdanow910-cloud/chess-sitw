import { randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import sharp from 'sharp';
import { ChatMediaService } from '../src/chat/chat-media.service';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

/** A tiny MP4/M4A file: ftyp + moov/mvhd saying [durationMs], then some media data. */
function mp4(brand: string, durationMs: number, extra = 2000): Buffer {
  const ftyp = Buffer.alloc(20);
  ftyp.writeUInt32BE(20, 0);
  ftyp.write('ftyp', 4, 'latin1');
  ftyp.write(brand, 8, 'latin1');
  ftyp.write(brand, 16, 'latin1');
  const mvhd = Buffer.alloc(108);
  mvhd.writeUInt32BE(108, 0);
  mvhd.write('mvhd', 4, 'latin1');
  mvhd.writeUInt32BE(1000, 20); // timescale: milliseconds
  mvhd.writeUInt32BE(durationMs, 24);
  const moov = Buffer.concat([Buffer.from([0, 0, 0, 116]), Buffer.from('moov', 'latin1'), mvhd]);
  const mdat = Buffer.alloc(8 + extra, 7);
  mdat.writeUInt32BE(8 + extra, 0);
  mdat.write('mdat', 4, 'latin1');
  return Buffer.concat([ftyp, mdat, moov]);
}

/**
 * Chat files: checked by content, kept outside the public folder, given only by expiring signed
 * links, attached to one message once, deleted after the keeping period (one year).
 */
describe('Chat files (e2e)', () => {
  let ctx: TestContext;
  let shop: Signed & { shopId: string };
  let buyer: Signed;
  let stranger: Signed;
  let chatId: string;
  let photo: Buffer;

  const upload = (who: Signed, id: string, kind: string, file: Buffer, name: string, extra: Record<string, string> = {}) => {
    let req = ctx.api().post(`/api/v1/chats/${id}/media`).set('Authorization', bearer(who)).field('kind', kind);
    for (const [k, v] of Object.entries(extra)) req = req.field(k, v);
    return req.attach('file', file, name);
  };
  const send = (who: Signed, body: Record<string, unknown>) =>
    ctx
      .api()
      .post(`/api/v1/chats/${chatId}/messages`)
      .set('Authorization', bearer(who))
      .send({ clientId: randomUUID(), ...body });
  const fetchLink = (url: string) => ctx.api().get(url);

  beforeAll(async () => {
    ctx = await createTestApp();
    const owner = await signInOwner(ctx);
    shop = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    buyer = await registerBuyer(ctx, 'Aýna');
    stranger = await registerBuyer(ctx, 'Stranger');
    chatId = (await ctx.api().post('/api/v1/chats').set('Authorization', bearer(buyer)).send({ shopId: shop.shopId }).expect(200)).body.id;
    photo = await sharp({ create: { width: 2400, height: 1600, channels: 3, background: '#2f8f5b' } })
      .jpeg()
      .withMetadata({ exif: { IFD0: { Make: 'SecretPhone', Model: 'X1' } } })
      .toBuffer();
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('re-encodes a photo: WebP, 1280 px, no EXIF; served only by a signed link', async () => {
    const media = (await upload(buyer, chatId, 'photo', photo, 'IMG_0001.jpg').expect(201)).body;
    expect(media).toMatchObject({ kind: 'photo', mime: 'image/webp', width: 1280, height: 853, deleted: false });
    expect(media.url).toMatch(/^\/api\/v1\/chat-media\/[0-9a-f-]{36}\/file\?e=\d+&s=[\w-]{32}$/);

    const file = await fetchLink(media.url).expect(200);
    expect(file.headers['content-type']).toBe('image/webp');
    expect(file.headers['cache-control']).toContain('private');
    const meta = await sharp(file.body as Buffer).metadata();
    expect(meta).toMatchObject({ format: 'webp', width: 1280 });
    expect(meta.exif).toBeUndefined();
    expect((await fetchLink(media.thumbUrl).expect(200)).headers['content-type']).toBe('image/webp');

    // The file is in the private folder, not in the public photo folder nginx serves.
    const row = (await ctx.db.pool.query('SELECT path FROM chat_media WHERE id = $1', [media.id])).rows[0];
    expect(existsSync(join(ctx.config.chat.mediaDir, row.path))).toBe(true);
    expect(existsSync(join(ctx.config.media.dir, row.path))).toBe(false);
  });

  it('refuses forged, changed and expired links', async () => {
    const media = (await upload(buyer, chatId, 'photo', photo, 'a.jpg').expect(201)).body;
    const [path, query] = media.url.split('?');
    await fetchLink(path).expect(404);
    await fetchLink(`${path}?${query.replace(/s=[\w-]{4}/, 's=AAAA')}`).expect(404);
    // A signature is for one file and one variant only.
    await fetchLink(media.url.replace('/file?', '/thumb?')).expect(404);
    const other = (await upload(buyer, chatId, 'photo', photo, 'b.jpg').expect(201)).body;
    await fetchLink(`${other.url.split('?')[0]}?${query}`).expect(404);
    // A genuine but old link.
    const old = ctx.app.get(ChatMediaService).link(media.id, 'file', Date.now() - 2 * 24 * 3600_000);
    expect((await fetchLink(old).expect(410)).body.error).toBe('link_expired');
  });

  it('accepts voice messages by their content and reads the length from the file', async () => {
    const m4a = mp4('M4A ', 12_345);
    const voice = (await upload(buyer, chatId, 'voice', m4a, 'voice.bin', { durationMs: '999' }).expect(201)).body;
    expect(voice).toMatchObject({ kind: 'voice', mime: 'audio/mp4', durationMs: 12_345, bytes: m4a.length, thumbUrl: null });
    // Players fetch parts of the file.
    const part = await fetchLink(voice.url).set('Range', 'bytes=0-9').expect(206);
    expect(part.headers['content-length']).toBe('10');

    const ogg = Buffer.concat([Buffer.from('OggS', 'latin1'), Buffer.alloc(500, 1)]);
    const fromWeb = (await upload(buyer, chatId, 'voice', ogg, 'v.ogg', { durationMs: '4000' }).expect(201)).body;
    expect(fromWeb).toMatchObject({ mime: 'audio/ogg', durationMs: 4000 });

    // Longer than 5 minutes, a disguised file, a too big file.
    await upload(buyer, chatId, 'voice', mp4('M4A ', 6 * 60_000), 'long.m4a').expect(400);
    expect((await upload(buyer, chatId, 'voice', Buffer.from('#!/bin/sh\nrm -rf /\n'), 'voice.m4a').expect(400)).body.error).toBe('invalid_media');
    expect((await upload(buyer, chatId, 'voice', mp4('M4A ', 1000, 7 * 1024 * 1024), 'big.m4a').expect(413)).body.error).toBe('file_too_large');
  });

  it('takes a video with its preview picture', async () => {
    const thumb = await sharp({ create: { width: 640, height: 360, channels: 3, background: '#123456' } })
      .jpeg()
      .toBuffer();
    const video = (
      await ctx
        .api()
        .post(`/api/v1/chats/${chatId}/media`)
        .set('Authorization', bearer(shop))
        .field('kind', 'video')
        .attach('file', mp4('isom', 7_500), 'clip.mp4')
        .attach('thumb', thumb, 'thumb.jpg')
        .expect(201)
    ).body;
    expect(video).toMatchObject({ kind: 'video', mime: 'video/mp4', durationMs: 7_500, width: 480, height: 270 });
    expect((await fetchLink(video.thumbUrl).expect(200)).headers['content-type']).toBe('image/webp');
    expect((await fetchLink(video.url).expect(200)).headers['content-type']).toBe('video/mp4');
    await upload(shop, chatId, 'video', Buffer.from('not a video at all, just text'), 'x.mp4').expect(400);
    await upload(shop, chatId, 'gif', photo, 'x.gif').expect(400);
    await upload(shop, chatId, 'photo', Buffer.from('<svg onload=alert(1)>'), 'x.jpg').expect(400);
  });

  it('attaches a file to one message of its own conversation only', async () => {
    const media = (await upload(buyer, chatId, 'photo', photo, 'c.jpg').expect(201)).body;
    // Somebody else can't upload here nor use the file.
    await upload(stranger, chatId, 'photo', photo, 'd.jpg').expect(404);
    await send(shop, { mediaId: media.id }).expect(400);
    const msg = (await send(buyer, { mediaId: media.id, text: 'Вот такой цвет' }).expect(201)).body;
    expect(msg).toMatchObject({ kind: 'photo', text: 'Вот такой цвет', media: { id: media.id, deleted: false } });
    await send(buyer, { mediaId: media.id }).expect(400);

    // The shop sees the photo in the conversation with fresh links.
    const page = (await ctx.api().get(`/api/v1/chats/${chatId}/messages`).set('Authorization', bearer(shop)).expect(200)).body;
    const seen = page.items.find((m: { id: string }) => m.id === msg.id);
    await fetchLink(seen.media.url).expect(200);
    const list = (await ctx.api().get('/api/v1/chats').set('Authorization', bearer(shop)).expect(200)).body;
    expect(list.items[0].last).toMatchObject({ kind: 'photo', text: 'Вот такой цвет' });
  });

  it('deletes files after the keeping period and uploads nobody sent after a day', async () => {
    const files = ctx.app.get(ChatMediaService);
    const kept = (await upload(buyer, chatId, 'photo', photo, 'e.jpg').expect(201)).body;
    const msg = (await send(buyer, { mediaId: kept.id }).expect(201)).body;
    const orphan = (await upload(buyer, chatId, 'photo', photo, 'f.jpg').expect(201)).body;
    const pathOf = async (id: string) => (await ctx.db.pool.query('SELECT path FROM chat_media WHERE id = $1', [id])).rows[0]?.path as string | undefined;
    const keptPath = (await pathOf(kept.id))!;
    const orphanPath = (await pathOf(orphan.id))!;

    // Nothing is due yet.
    expect(await files.cleanup()).toEqual({ expired: 0, orphans: 0 });

    await ctx.db.pool.query("UPDATE chat_media SET created_at = now() - interval '366 days' WHERE id = $1", [kept.id]);
    await ctx.db.pool.query("UPDATE chat_media SET created_at = now() - interval '2 days' WHERE id = $1", [orphan.id]);
    const done = await files.cleanup();
    expect(done.expired).toBeGreaterThanOrEqual(1);
    expect(done.orphans).toBe(1);
    expect(existsSync(join(ctx.config.chat.mediaDir, keptPath))).toBe(false);
    expect(existsSync(join(ctx.config.chat.mediaDir, orphanPath))).toBe(false);
    expect(await pathOf(orphan.id)).toBeUndefined();

    // The message stays and says the file is gone; old links stop working.
    const page = (await ctx.api().get(`/api/v1/chats/${chatId}/messages`).set('Authorization', bearer(buyer)).expect(200)).body;
    const after = page.items.find((m: { id: string }) => m.id === msg.id);
    expect(after.media).toMatchObject({ id: kept.id, deleted: true, url: null, thumbUrl: null });
    await fetchLink(kept.url).expect(404);
  });
});
