import { ConfigError, loadConfig } from './env';

describe('loadConfig', () => {
  // Values built at run time: no secret-looking literals in the repository.
  const strongSecret = 'k'.repeat(48);
  const production = { NODE_ENV: 'production', DATABASE_URL: 'postgres://db.internal/bazar', JWT_SECRET: strongSecret };

  it('uses safe defaults', () => {
    const config = loadConfig({});
    expect(config).toMatchObject({ nodeEnv: 'development', host: '127.0.0.1', port: 3000, corsOrigins: [] });
  });

  it('caps open connections against a flood (day 10), with a safe default', () => {
    expect(loadConfig({}).maxConnections).toBe(2048);
    expect(loadConfig({ MAX_CONNECTIONS: '512' }).maxConnections).toBe(512);
    // A nonsense or dangerously low limit is refused at startup, not silently accepted.
    expect(() => loadConfig({ MAX_CONNECTIONS: '1' })).toThrow(ConfigError);
    expect(() => loadConfig({ MAX_CONNECTIONS: 'abc' })).toThrow(ConfigError);
  });

  it('parses a comma-separated CORS list', () => {
    const config = loadConfig({ CORS_ORIGINS: 'https://a.example.com, https://b.example.com:8443' });
    expect(config.corsOrigins).toEqual(['https://a.example.com', 'https://b.example.com:8443']);
  });

  it.each(['0', '70000', 'abc', '3.5'])('rejects PORT=%s', (port) => {
    expect(() => loadConfig({ PORT: port })).toThrow(ConfigError);
  });

  it('rejects an unknown NODE_ENV', () => {
    expect(() => loadConfig({ NODE_ENV: 'staging' })).toThrow(ConfigError);
  });

  it('rejects malformed origins', () => {
    expect(() => loadConfig({ CORS_ORIGINS: 'javascript:alert(1)' })).toThrow(ConfigError);
  });

  it('requires https origins in production', () => {
    expect(() => loadConfig({ ...production, CORS_ORIGINS: 'http://a.example.com' })).toThrow(ConfigError);
  });

  it('starts in production only with a database and a strong token key', () => {
    expect(loadConfig(production).auth.jwtSecret).toBe(strongSecret);
    expect(() => loadConfig({ ...production, DATABASE_URL: '' })).toThrow(/DATABASE_URL/);
    expect(() => loadConfig({ ...production, JWT_SECRET: '' })).toThrow(/JWT_SECRET/);
    expect(() => loadConfig({ ...production, JWT_SECRET: 'short' })).toThrow(/at least 32/);
  });

  it('makes a random token key in development when none is set', () => {
    const a = loadConfig({}).auth.jwtSecret;
    const b = loadConfig({}).auth.jwtSecret;
    expect(a.length).toBeGreaterThanOrEqual(32);
    expect(a).not.toBe(b);
  });

  it('uses 15-minute access and 30-day refresh tokens by default', () => {
    expect(loadConfig({}).auth).toMatchObject({ accessTtlSeconds: 900, refreshTtlDays: 30, googleClientIds: [] });
    expect(() => loadConfig({ ACCESS_TOKEN_TTL_SECONDS: '86400' })).toThrow(ConfigError);
  });

  it('checks Google client ids, database and Redis addresses', () => {
    expect(loadConfig({ GOOGLE_CLIENT_IDS: 'a1.apps.googleusercontent.com, b2.apps.googleusercontent.com' }).auth.googleClientIds).toHaveLength(2);
    expect(() => loadConfig({ GOOGLE_CLIENT_IDS: 'not-a-client-id' })).toThrow(ConfigError);
    expect(() => loadConfig({ DATABASE_URL: 'mysql://x' })).toThrow(ConfigError);
    expect(() => loadConfig({ REDIS_URL: 'http://x' })).toThrow(ConfigError);
    expect(loadConfig({ REDIS_URL: 'redis://127.0.0.1:6379' }).redisUrl).toBe('redis://127.0.0.1:6379');
  });

  it('keeps chat files private: their folder may not be inside the public photo folder', () => {
    const config = loadConfig({ MEDIA_DIR: '/var/lib/bazar-tm/media', CHAT_MEDIA_DIR: '/var/lib/bazar-tm/chat-media' });
    expect(config.chat).toMatchObject({ mediaDir: '/var/lib/bazar-tm/chat-media', mediaDays: 365 });
    expect(() => loadConfig({ MEDIA_DIR: '/data/media', CHAT_MEDIA_DIR: '/data/media/chat' })).toThrow(/public/);
    expect(() => loadConfig({ MEDIA_DIR: '/data/media', CHAT_MEDIA_DIR: '/data/media' })).toThrow(ConfigError);
    expect(() => loadConfig({ CHAT_MEDIA_DIR: 'chat' })).toThrow(ConfigError);
    expect(() => loadConfig({ CHAT_MEDIA_DAYS: '1' })).toThrow(ConfigError);
  });

  it('takes the app\'s Firebase settings all together or not at all', () => {
    expect(loadConfig({}).push).toEqual({ fcmKeyFile: null, firebaseClient: null });
    const firebase = {
      FIREBASE_API_KEY: 'A'.repeat(39),
      FIREBASE_APP_ID: '1:123456789012:android:0a1b2c3d4e5f',
      FIREBASE_SENDER_ID: '123456789012',
      FIREBASE_PROJECT_ID: 'bazar-tm-1a2b3',
    };
    expect(loadConfig(firebase).push.firebaseClient).toEqual({
      apiKey: 'A'.repeat(39),
      appId: '1:123456789012:android:0a1b2c3d4e5f',
      senderId: '123456789012',
      projectId: 'bazar-tm-1a2b3',
    });
    expect(() => loadConfig({ FIREBASE_API_KEY: 'A'.repeat(39) })).toThrow(/all of/);
    expect(() => loadConfig({ ...firebase, FIREBASE_APP_ID: 'web-app' })).toThrow(ConfigError);
    expect(() => loadConfig({ FCM_KEY_FILE: 'key.json' })).toThrow(ConfigError);
  });
});
