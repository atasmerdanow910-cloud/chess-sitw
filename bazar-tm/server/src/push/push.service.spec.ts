import { exportPKCS8, generateKeyPair, jwtVerify } from 'jose';
import type { KeyObject } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FcmSender, pushTexts } from './push.service';

/** Firebase sender against a fake network: signed token exchange, message shape, token caching, errors. */
describe('FcmSender', () => {
  let dir: string;
  let keyFile: string;
  let publicKey: Awaited<ReturnType<typeof generateKeyPair>>['publicKey'] | KeyObject;
  const calls: Array<{ url: string; init: RequestInit }> = [];
  let answer: (url: string) => Response = () => new Response('{}');

  const fakeFetch = (async (url: string | URL, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    return answer(String(url));
  }) as typeof fetch;

  beforeAll(async () => {
    const pair = await generateKeyPair('RS256', { extractable: true });
    publicKey = pair.publicKey;
    dir = await mkdtemp(join(tmpdir(), 'bazar-fcm-'));
    keyFile = join(dir, 'key.json');
    await writeFile(
      keyFile,
      JSON.stringify({
        type: 'service_account',
        project_id: 'bazar-tm-test',
        private_key_id: 'k1',
        private_key: await exportPKCS8(pair.privateKey),
        client_email: 'push@bazar-tm-test.iam.gserviceaccount.com',
        token_uri: 'https://oauth2.googleapis.com/token',
      }),
    );
  });

  afterAll(async () => {
    await rm(dir, { recursive: true, force: true });
  });

  beforeEach(() => {
    calls.length = 0;
    answer = (url) =>
      url.includes('oauth2') ? new Response(JSON.stringify({ access_token: 'access-1', expires_in: 3600 })) : new Response('{"name":"projects/x/messages/1"}');
  });

  const message = { title: 'Новое сообщение', body: 'Покупатель ждёт ответа', data: { type: 'chat', conversationId: 'c1' }, collapseKey: 'chat-c1' };

  it('signs in to Google with the service-account key and sends a notification-only message', async () => {
    const sender = new FcmSender(keyFile, fakeFetch);
    expect(await sender.send('phone-token', message)).toBe('ok');
    expect(calls.map((c) => c.url)).toEqual([
      'https://oauth2.googleapis.com/token',
      'https://fcm.googleapis.com/v1/projects/bazar-tm-test/messages:send',
    ]);

    const form = new URLSearchParams(String(calls[0].init.body));
    expect(form.get('grant_type')).toBe('urn:ietf:params:oauth:grant-type:jwt-bearer');
    const { payload, protectedHeader } = await jwtVerify(form.get('assertion')!, publicKey, { audience: 'https://oauth2.googleapis.com/token' });
    expect(protectedHeader).toMatchObject({ alg: 'RS256', kid: 'k1' });
    expect(payload).toMatchObject({ iss: 'push@bazar-tm-test.iam.gserviceaccount.com', scope: 'https://www.googleapis.com/auth/firebase.messaging' });

    expect((calls[1].init.headers as Record<string, string>).Authorization).toBe('Bearer access-1');
    expect(JSON.parse(String(calls[1].init.body))).toEqual({
      message: {
        token: 'phone-token',
        notification: { title: 'Новое сообщение', body: 'Покупатель ждёт ответа' },
        data: { type: 'chat', conversationId: 'c1' },
        android: { priority: 'HIGH', ttl: '86400s', collapse_key: 'chat-c1', notification: { tag: 'chat-c1', channel_id: 'bazar_main' } },
        apns: { payload: { aps: { 'thread-id': 'chat-c1' } } },
      },
    });

    // The access token is reused for the next messages.
    await sender.send('phone-token', message);
    expect(calls.filter((c) => c.url.includes('oauth2'))).toHaveLength(1);
  });

  it('tells a dead phone token from a temporary failure', async () => {
    const sender = new FcmSender(keyFile, fakeFetch);
    answer = (url) =>
      url.includes('oauth2')
        ? new Response(JSON.stringify({ access_token: 'a', expires_in: 3600 }))
        : new Response('{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}', { status: 404 });
    expect(await sender.send('gone', message)).toBe('invalid_token');
    answer = (url) => (url.includes('oauth2') ? new Response('{}', { status: 500 }) : new Response('{}'));
    expect(await new FcmSender(keyFile, fakeFetch).send('t', message)).toBe('error');
    answer = (url) => (url.includes('oauth2') ? new Response(JSON.stringify({ access_token: 'a' })) : new Response('busy', { status: 503 }));
    expect(await new FcmSender(keyFile, fakeFetch).send('t', message)).toBe('error');
    const offline = (async () => {
      throw new TypeError('fetch failed');
    }) as typeof fetch;
    expect(await new FcmSender(keyFile, offline).send('t', message)).toBe('error');
  });

  it('refuses a file that is not a service-account key', async () => {
    const wrong = join(dir, 'wrong.json');
    await writeFile(wrong, JSON.stringify({ project_info: { project_id: 'x' } }));
    expect(() => new FcmSender(wrong, fakeFetch)).toThrow(/service-account/);
  });

  it('writes push texts in Russian and Turkmen without personal data', () => {
    expect(pushTexts.chatToShop('ru')).toEqual({ title: 'Новое сообщение', body: 'Покупатель ждёт ответа' });
    expect(pushTexts.chatToBuyer('tk', 'Ak Ýol')).toEqual({ title: 'Ak Ýol', body: 'Täze hat' });
    expect(pushTexts.newOrder('tk', 1049).title).toBe('Täze sargyt № 1049');
    expect(pushTexts.orderStatus('ru', 1049, 'shipping')).toEqual({ title: 'Заказ № 1049', body: 'Заказ в пути' });
  });
});
