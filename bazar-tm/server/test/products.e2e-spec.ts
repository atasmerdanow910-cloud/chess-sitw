import { existsSync } from 'node:fs';
import { join } from 'node:path';
import sharp from 'sharp';
import { bearer, createTestApp, makeSeller, registerBuyer, signInOwner, Signed, TestContext } from './helpers';

type Seller = Signed & { shopId: string };

const jpeg = (width: number, height: number, withGps = false) => {
  const image = sharp({ create: { width, height, channels: 3, background: '#1a8a5a' } }).jpeg({ quality: 80 });
  return (withGps ? image.withExif({ IFD0: { Make: 'TestPhone', Copyright: 'GPS 37.95N 58.38E' } }) : image).toBuffer();
};

describe('Seller products and photos (e2e)', () => {
  let ctx: TestContext;
  let sellerA: Seller;
  let sellerB: Seller;
  let buyer: Signed;

  const product = { title: 'Redmi Note 14 Pro 8/256 ГБ', description: 'Новый.\nГарантия 6 месяцев.', categoryId: 'phones', price: 4850.5, stock: 7, colors: ['Синий', 'Чёрный'] };
  const create = (who: Signed, body: object = product) => ctx.api().post('/api/v1/seller/products').set('Authorization', bearer(who)).send(body);
  const upload = (who: Signed, id: string, data: Buffer, name = 'photo.jpg', type = 'image/jpeg') =>
    ctx.api().post(`/api/v1/seller/products/${id}/photos`).set('Authorization', bearer(who)).attach('file', data, { filename: name, contentType: type });

  beforeAll(async () => {
    ctx = await createTestApp();
    const owner = await signInOwner(ctx);
    sellerA = await makeSeller(ctx, owner, 'Ak Ýol Trade');
    sellerB = await makeSeller(ctx, owner, 'Merjen Moda');
    buyer = await registerBuyer(ctx);
  });

  afterAll(async () => {
    await ctx.close();
  });

  it('lists categories in Russian and Turkmen without signing in', async () => {
    const res = await ctx.api().get('/api/v1/categories').expect(200);
    expect(res.body.items).toHaveLength(8);
    expect(res.body.items[0]).toEqual({ id: 'clothes', parentId: null, nameRu: 'Одежда', nameTk: 'Eşikler', icon: 'checkroom' });
  });

  describe('products', () => {
    it('creates a product with variants and a price in manat and tenge', async () => {
      const res = await create(sellerA).expect(201);
      expect(res.body).toMatchObject({ ...product, visible: true, sizes: [], photos: [], views: 0 });
      const row = await ctx.db.pool.query('SELECT price_tenge, shop_id FROM products WHERE id = $1', [res.body.id]);
      expect(row.rows[0]).toEqual({ price_tenge: '485050', shop_id: sellerA.shopId });
    });

    it.each([
      ['a zero price', { price: 0 }],
      ['three decimals', { price: 10.555 }],
      ['a negative stock', { stock: -1 }],
      ['an empty title', { title: '  ' }],
      ['a repeated colour', { colors: ['Синий', 'Синий'] }],
      ['a forged shop', { shopId: '00000000-0000-4000-8000-000000000000' }],
    ])('rejects %s', async (_name, patch) => {
      const res = await create(sellerA, { ...product, ...patch }).expect(400);
      expect(res.body.error).toBe('validation_failed');
    });

    it('rejects an unknown category', async () => {
      const res = await create(sellerA, { ...product, categoryId: 'weapons' }).expect(400);
      expect(res.body.error).toBe('unknown_category');
    });

    it('updates only what is sent, hides and shows', async () => {
      const { body: created } = await create(sellerA).expect(201);
      const res = await ctx
        .api()
        .patch(`/api/v1/seller/products/${created.id}`)
        .set('Authorization', bearer(sellerA))
        .send({ price: 4700, sizes: ['M', 'L'], colors: [], visible: false })
        .expect(200);
      expect(res.body).toMatchObject({ title: product.title, price: 4700, sizes: ['M', 'L'], colors: [], visible: false });
      const hidden = await ctx.api().get('/api/v1/seller/products?status=hidden').set('Authorization', bearer(sellerA)).expect(200);
      expect(hidden.body.items.map((p: { id: string }) => p.id)).toContain(created.id);
    });

    it('lists and searches the own shop only', async () => {
      await create(sellerB, { ...product, title: 'Пальто женское' }).expect(201);
      const a = await ctx.api().get('/api/v1/seller/products?search=redmi').set('Authorization', bearer(sellerA)).expect(200);
      expect(a.body.total).toBeGreaterThan(0);
      expect(a.body.items.every((p: { title: string }) => p.title.startsWith('Redmi'))).toBe(true);
      const b = await ctx.api().get('/api/v1/seller/products?search=redmi').set('Authorization', bearer(sellerB)).expect(200);
      expect(b.body.total).toBe(0);
    });

    it('deletes: the product disappears from the shop', async () => {
      const { body: created } = await create(sellerA).expect(201);
      await ctx.api().delete(`/api/v1/seller/products/${created.id}`).set('Authorization', bearer(sellerA)).expect(204);
      await ctx.api().get(`/api/v1/seller/products/${created.id}`).set('Authorization', bearer(sellerA)).expect(404);
      const list = await ctx.api().get('/api/v1/seller/products').set('Authorization', bearer(sellerA)).expect(200);
      expect(list.body.items.map((p: { id: string }) => p.id)).not.toContain(created.id);
    });

    it('another seller can’t see, change, delete or add photos to the product', async () => {
      const { body: created } = await create(sellerA).expect(201);
      const path = `/api/v1/seller/products/${created.id}`;
      await ctx.api().get(path).set('Authorization', bearer(sellerB)).expect(404);
      await ctx.api().patch(path).set('Authorization', bearer(sellerB)).send({ price: 1 }).expect(404);
      await ctx.api().delete(path).set('Authorization', bearer(sellerB)).expect(404);
      await upload(sellerB, created.id, await jpeg(100, 100)).expect(404);
      const still = await ctx.api().get(path).set('Authorization', bearer(sellerA)).expect(200);
      expect(still.body.price).toBe(product.price);
    });

    it('buyers and guests have no seller panel', async () => {
      await ctx.api().get('/api/v1/seller/products').set('Authorization', bearer(buyer)).expect(403);
      await ctx.api().get('/api/v1/seller/products').expect(401);
      await create(buyer).expect(403);
    });

    it('a blocked shop can look but not change', async () => {
      const owner = await signInOwner(ctx);
      const seller = await makeSeller(ctx, owner, 'Blocked shop');
      await ctx.db.pool.query("UPDATE shops SET status = 'blocked' WHERE id = $1", [seller.shopId]);
      const res = await create(seller).expect(403);
      expect(res.body.error).toBe('shop_blocked');
      await ctx.api().get('/api/v1/seller/products').set('Authorization', bearer(seller)).expect(200);
    });
  });

  describe('photos', () => {
    let productId: string;

    beforeAll(async () => {
      productId = (await create(sellerA).expect(201)).body.id;
    });

    it('stores an upright WebP of at most 1280 px and a 400 px preview, without EXIF', async () => {
      const res = await upload(sellerA, productId, await jpeg(3000, 2000, true)).expect(201);
      const photo = res.body.photos[0];
      expect(photo).toMatchObject({ width: 1280, height: 853 });
      expect(photo.url).toMatch(new RegExp(`^/bazar-media/products/${sellerA.shopId}/[0-9a-f-]{36}\\.webp$`));

      const served = await ctx.api().get(photo.url).buffer(true).parse((r, cb) => {
        const chunks: Buffer[] = [];
        r.on('data', (c: Buffer) => chunks.push(c));
        r.on('end', () => cb(null, Buffer.concat(chunks)));
      });
      expect(served.status).toBe(200);
      expect(served.headers['content-type']).toBe('image/webp');
      expect(served.headers['cache-control']).toMatch(/immutable/);
      const meta = await sharp(served.body as Buffer).metadata();
      expect(meta).toMatchObject({ format: 'webp', width: 1280, height: 853 });
      expect(meta.exif).toBeUndefined();
      expect(served.body.toString('latin1')).not.toContain('GPS 37.95N');

      const thumb = await sharp(join(ctx.config.media.dir, photo.thumbUrl.replace('/bazar-media/', ''))).metadata();
      expect(Math.max(thumb.width!, thumb.height!)).toBe(400);
    });

    it('keeps small photos small', async () => {
      const res = await upload(sellerA, productId, await jpeg(800, 600)).expect(201);
      expect(res.body.photos.at(-1)).toMatchObject({ width: 800, height: 600 });
    });

    it('refuses a file that only pretends to be a photo', async () => {
      const res = await upload(sellerA, productId, Buffer.from('<?php echo "hi"; ?>'), 'evil.jpg', 'image/jpeg').expect(400);
      expect(res.body.error).toBe('invalid_image');
    });

    it('refuses a picture too big to decode safely', async () => {
      const bomb = await sharp({ create: { width: 7000, height: 6000, channels: 3, background: '#fff' } })
        .png({ compressionLevel: 9 })
        .toBuffer();
      const res = await upload(sellerA, productId, bomb, 'big.png', 'image/png').expect(400);
      expect(res.body.error).toBe('invalid_image');
    });

    it('refuses files over 8 MB', async () => {
      const res = await upload(sellerA, productId, Buffer.alloc(9 * 1024 * 1024, 1)).expect(413);
      expect(res.body).toEqual({ statusCode: 413, error: 'file_too_large', message: 'The file is larger than 8 MB' });
    });

    it('asks for the file when none is attached', async () => {
      const res = await ctx.api().post(`/api/v1/seller/products/${productId}/photos`).set('Authorization', bearer(sellerA)).expect(400);
      expect(res.body.fields).toEqual(['file']);
    });

    it('reorders photos: the first one is shown in the catalog', async () => {
      const { body } = await ctx.api().get(`/api/v1/seller/products/${productId}`).set('Authorization', bearer(sellerA)).expect(200);
      const ids: string[] = body.photos.map((p: { id: string }) => p.id).reverse();
      const res = await ctx.api().put(`/api/v1/seller/products/${productId}/photos/order`).set('Authorization', bearer(sellerA)).send({ ids }).expect(200);
      expect(res.body.photos.map((p: { id: string }) => p.id)).toEqual(ids);
      await ctx.api().put(`/api/v1/seller/products/${productId}/photos/order`).set('Authorization', bearer(sellerA)).send({ ids: ids.slice(1) }).expect(400);
    });

    it('deletes a photo together with its files', async () => {
      const { body } = await ctx.api().get(`/api/v1/seller/products/${productId}`).set('Authorization', bearer(sellerA)).expect(200);
      const photo = body.photos[0];
      const file = join(ctx.config.media.dir, photo.url.replace('/bazar-media/', ''));
      expect(existsSync(file)).toBe(true);
      const res = await ctx.api().delete(`/api/v1/seller/products/${productId}/photos/${photo.id}`).set('Authorization', bearer(sellerA)).expect(200);
      expect(res.body.photos.map((p: { id: string }) => p.id)).not.toContain(photo.id);
      expect(existsSync(file)).toBe(false);
      expect(existsSync(file.replace('.webp', '_t.webp'))).toBe(false);
    });

    it('allows at most 10 photos per product', async () => {
      const { body } = await create(sellerA).expect(201);
      const small = await jpeg(60, 60);
      for (let i = 0; i < 10; i++) await upload(sellerA, body.id, small).expect(201);
      const res = await upload(sellerA, body.id, small).expect(400);
      expect(res.body.error).toBe('too_many_photos');
    });
  });

  describe('shop profile', () => {
    it('shows and updates the own shop', async () => {
      const res = await ctx
        .api()
        .patch('/api/v1/seller/shop')
        .set('Authorization', bearer(sellerB))
        .send({ name: 'Merjen Moda', description: 'Женская одежда.\nНовинки каждую неделю.', address: 'Aşgabat, «Gündogar» bazary', phone: '62 112233', hours: '10:00–20:00', legalName: 'ИП Мерджен' })
        .expect(200);
      expect(res.body).toMatchObject({ name: 'Merjen Moda', phone: '+99362112233', hours: '10:00–20:00', status: 'active', productCount: 1, logoUrl: null });
      const cleared = await ctx.api().patch('/api/v1/seller/shop').set('Authorization', bearer(sellerB)).send({ hours: '', phone: '+993 ' }).expect(200);
      expect(cleared.body).toMatchObject({ hours: '', phone: '' });
    });

    it('rejects a phone that is not Turkmen', async () => {
      await ctx.api().patch('/api/v1/seller/shop').set('Authorization', bearer(sellerB)).send({ phone: '+7 999 1234567' }).expect(400);
    });

    it('replaces the logo and removes the old file', async () => {
      const first = await ctx.api().post('/api/v1/seller/shop/logo').set('Authorization', bearer(sellerB)).attach('file', await jpeg(900, 600), 'logo.jpg').expect(200);
      const firstFile = join(ctx.config.media.dir, first.body.logoUrl.replace('/bazar-media/', ''));
      expect((await sharp(firstFile).metadata()).width).toBe(512);
      const second = await ctx.api().post('/api/v1/seller/shop/logo').set('Authorization', bearer(sellerB)).attach('file', await jpeg(300, 300), 'logo.jpg').expect(200);
      expect(second.body.logoUrl).not.toBe(first.body.logoUrl);
      expect(existsSync(firstFile)).toBe(false);
    });
  });
});
