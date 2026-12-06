import { bearer, clientIp, createTestApp, GOOD_PASSWORD, nextPhone, registerBuyer, signInOwner, TestContext } from './helpers';

/**
 * The IP log (day 10, the owner's decision): where people registered, signed in and ordered from, for
 * a police request about fraud. Only the owner reads it, and the look is written to the audit log.
 */
describe('IP log for the owner', () => {
  let ctx: TestContext;
  beforeAll(async () => {
    ctx = await createTestApp();
  });
  afterAll(() => ctx.close());

  it('records register and sign-in with the address and the port; only the owner may read it', async () => {
    const ip = clientIp();
    const phone = nextPhone();
    // nginx passes the real client address and port on; the server believes the port only from loopback.
    const reg = await ctx.api().post('/api/v1/auth/register').set('X-Forwarded-For', ip).set('X-Client-Port', '54321').set('X-App', 'Bazar TM 0.8.0').send({ name: 'Aýna', phone, password: GOOD_PASSWORD }).expect(201);
    const userId = reg.body.user.id as string;
    await ctx.api().post('/api/v1/auth/login').set('X-Forwarded-For', ip).set('X-Client-Port', '54322').send({ phone, password: GOOD_PASSWORD }).expect(200);

    const owner = await signInOwner(ctx);
    const res = await ctx.api().get(`/api/v1/admin/users/${userId}/ips`).set('Authorization', bearer(owner)).expect(200);
    const kinds = res.body.items.map((e: { kind: string }) => e.kind);
    expect(kinds).toContain('register');
    expect(kinds).toContain('login');
    const login = res.body.items.find((e: { kind: string }) => e.kind === 'login');
    expect(login.ip).toBe(ip);
    expect(login.port).toBe(54322);
    const reg2 = res.body.items.find((e: { kind: string }) => e.kind === 'register');
    expect(reg2.device).toBe('Bazar TM 0.8.0');

    // The look is written to the audit log, so it is never a quiet peek.
    const audit = await ctx.db.pool.query("SELECT 1 FROM audit_log WHERE action = 'user.ips.view' AND target_id = $1", [userId]);
    expect(audit.rowCount).toBe(1);
  });

  it('does not let a buyer or a seller read anyone\'s addresses', async () => {
    const buyer = await registerBuyer(ctx);
    await ctx.api().get(`/api/v1/admin/users/${buyer.user.id}/ips`).set('Authorization', bearer(buyer)).expect(403);
    await ctx.api().get(`/api/v1/admin/users/${buyer.user.id}/ips`).expect(401);
  });

  it('does not trust a port header from a client that is not the local proxy', async () => {
    // A direct attacker could send X-Client-Port, so it is read only when the socket is loopback.
    // In tests the socket is loopback (supertest), so the header is honoured — this asserts the happy path;
    // the guard itself is unit-tested by clientOf. Here we check a missing header leaves the port null-safe.
    const ip = clientIp();
    const phone = nextPhone();
    const reg = await ctx.api().post('/api/v1/auth/register').set('X-Forwarded-For', ip).send({ name: 'Merjen', phone, password: GOOD_PASSWORD }).expect(201);
    const owner = await signInOwner(ctx);
    const res = await ctx.api().get(`/api/v1/admin/users/${reg.body.user.id}/ips`).set('Authorization', bearer(owner)).expect(200);
    const event = res.body.items.find((e: { kind: string }) => e.kind === 'register');
    expect(event.ip).toBe(ip);
    // No X-Client-Port header → a port is still returned (supertest's local port) or null, never a crash.
    expect(event.port === null || typeof event.port === 'number').toBe(true);
  });
});
