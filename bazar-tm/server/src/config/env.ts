import { randomBytes } from 'node:crypto';
import { resolve } from 'node:path';

/**
 * Reads and validates environment variables once at startup.
 * The server refuses to start with an invalid configuration instead of failing later at runtime.
 */
export interface AppConfig {
  nodeEnv: 'development' | 'production' | 'test';
  host: string;
  port: number;
  corsOrigins: string[];
  version: string;
  databaseUrl: string;
  /** A ceiling on open connections (day 10, DoS protection), so a flood cannot exhaust memory. */
  maxConnections: number;
  /** Optional: rate-limit counters live in Redis when set, otherwise in memory (one server only). */
  redisUrl: string | null;
  rateLimit: {
    /** Baseline cap for every route that has no stricter rule of its own, per client per minute. */
    globalPerMinute: number;
  };
  media: {
    /** Folder for photos (outside the code folder, kept between updates). */
    dir: string;
    /** Serve photos from Node too. On the server nginx serves them directly and this is off. */
    serve: boolean;
    /** Public path of the photos, e.g. /bazar-media/products/<shop>/<file>.webp */
    urlPrefix: string;
  };
  chat: {
    /** Photos, videos and voice messages of chats: NOT served by nginx, only through signed links. */
    mediaDir: string;
    /** Chat files are deleted after this many days (owner's decision: one year). Text stays. */
    mediaDays: number;
    /** How long a signed link to a chat file works. */
    linkTtlSeconds: number;
    /** Open WebSocket connections at most (each takes some memory on a small server). */
    maxSockets: number;
  };
  push: {
    /** Firebase service-account key file (JSON). Push notifications are off without it. */
    fcmKeyFile: string | null;
    /**
     * The app's public Firebase settings (from google-services.json). The app asks the server for
     * them, so one APK works with whatever Firebase project the owner sets up on the server.
     */
    firebaseClient: FirebaseClientConfig | null;
  };
  auth: {
    /** HMAC key for access tokens, at least 32 characters. */
    jwtSecret: string;
    accessTtlSeconds: number;
    refreshTtlDays: number;
    /** OAuth client IDs whose Google ID tokens we accept (Android, iOS, web). Empty: Google sign-in is off. */
    googleClientIds: string[];
  };
}

export const APP_VERSION = '0.8.0';

export interface FirebaseClientConfig {
  apiKey: string;
  appId: string;
  senderId: string;
  projectId: string;
}

export class ConfigError extends Error {}

function intFrom(env: NodeJS.ProcessEnv, name: string, fallback: number, min: number, max: number): number {
  const raw = env[name];
  const value = raw === undefined || raw === '' ? fallback : Number(raw);
  if (!Number.isInteger(value) || value < min || value > max) {
    throw new ConfigError(`${name} must be an integer between ${min} and ${max}, got "${raw}"`);
  }
  return value;
}

export function loadConfig(env: NodeJS.ProcessEnv): AppConfig {
  const nodeEnv = (env.NODE_ENV ?? 'development') as AppConfig['nodeEnv'];
  if (!['development', 'production', 'test'].includes(nodeEnv)) {
    throw new ConfigError(`NODE_ENV must be development, production or test, got "${nodeEnv}"`);
  }
  const production = nodeEnv === 'production';

  const port = intFrom(env, 'PORT', 3000, 1, 65535);

  const corsOrigins = (env.CORS_ORIGINS ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean);
  for (const origin of corsOrigins) {
    if (!/^https?:\/\/[a-z0-9.-]+(:\d+)?$/i.test(origin)) {
      throw new ConfigError(`CORS_ORIGINS has an invalid origin "${origin}"`);
    }
    if (production && origin.startsWith('http://')) {
      throw new ConfigError(`CORS origin "${origin}" must use https in production`);
    }
  }

  const databaseUrl = env.DATABASE_URL ?? '';
  if (production && !databaseUrl) throw new ConfigError('DATABASE_URL is required in production');
  if (databaseUrl && !/^postgres(ql)?:\/\//.test(databaseUrl)) {
    throw new ConfigError('DATABASE_URL must start with postgres:// or postgresql://');
  }

  let jwtSecret = env.JWT_SECRET ?? '';
  if (!jwtSecret) {
    if (production) throw new ConfigError('JWT_SECRET is required in production (at least 32 characters)');
    // Development without a secret: a random one per start, so sign-ins reset after a restart.
    jwtSecret = randomBytes(32).toString('base64url');
  }
  if (jwtSecret.length < 32) throw new ConfigError('JWT_SECRET must be at least 32 characters');

  const redisUrl = env.REDIS_URL?.trim() || null;
  if (redisUrl && !/^rediss?:\/\//.test(redisUrl)) throw new ConfigError('REDIS_URL must start with redis:// or rediss://');

  // Baseline flood protection for routes without their own limit. Browsing the catalog needs no
  // account, and mobile operators put many phones behind one address (CGNAT), so the cap is
  // generous: 600 a minute (10 a second) per address still stops a single source flooding the
  // database. Signed-in requests are counted per user. Raise it if many users share one address.
  const globalPerMinute = intFrom(env, 'RATE_LIMIT_PER_MINUTE', 600, 30, 100_000);

  const googleClientIds = (env.GOOGLE_CLIENT_IDS ?? '')
    .split(',')
    .map((id) => id.trim())
    .filter(Boolean);
  for (const id of googleClientIds) {
    if (!/^[\w.-]+\.apps\.googleusercontent\.com$/.test(id)) {
      throw new ConfigError(`GOOGLE_CLIENT_IDS has an invalid client ID "${id}"`);
    }
  }

  const mediaDir = env.MEDIA_DIR?.trim() || (production ? '/var/lib/bazar-tm/media' : resolve('media'));
  if (!mediaDir.startsWith('/')) throw new ConfigError('MEDIA_DIR must be an absolute path');

  // Chat files are private: a folder of their own, never inside the public photo folder.
  const chatMediaDir = env.CHAT_MEDIA_DIR?.trim() || (production ? '/var/lib/bazar-tm/chat-media' : resolve('chat-media'));
  if (!chatMediaDir.startsWith('/')) throw new ConfigError('CHAT_MEDIA_DIR must be an absolute path');
  const inside = (a: string, b: string) => a === b || a.startsWith(b.endsWith('/') ? b : `${b}/`);
  if (inside(chatMediaDir, mediaDir) || inside(mediaDir, chatMediaDir)) {
    throw new ConfigError('CHAT_MEDIA_DIR must not be inside MEDIA_DIR (that folder is public)');
  }

  const fcmKeyFile = env.FCM_KEY_FILE?.trim() || null;
  if (fcmKeyFile && !fcmKeyFile.startsWith('/')) throw new ConfigError('FCM_KEY_FILE must be an absolute path');
  const firebaseClient = firebaseClientFrom(env);

  return {
    nodeEnv,
    // Bind to localhost by default: in production nginx is the only way in.
    host: env.HOST ?? '127.0.0.1',
    port,
    corsOrigins,
    version: APP_VERSION,
    databaseUrl,
    maxConnections: intFrom(env, 'MAX_CONNECTIONS', 2048, 64, 100_000),
    redisUrl,
    rateLimit: { globalPerMinute },
    media: { dir: mediaDir, serve: env.SERVE_MEDIA !== 'false', urlPrefix: '/bazar-media' },
    chat: {
      mediaDir: chatMediaDir,
      mediaDays: intFrom(env, 'CHAT_MEDIA_DAYS', 365, 7, 3650),
      linkTtlSeconds: intFrom(env, 'CHAT_LINK_TTL_SECONDS', 12 * 3600, 60, 7 * 24 * 3600),
      maxSockets: intFrom(env, 'WS_MAX_CONNECTIONS', 2000, 10, 100_000),
    },
    push: { fcmKeyFile, firebaseClient },
    auth: {
      jwtSecret,
      accessTtlSeconds: intFrom(env, 'ACCESS_TOKEN_TTL_SECONDS', 900, 60, 3600),
      refreshTtlDays: intFrom(env, 'REFRESH_TOKEN_TTL_DAYS', 30, 1, 180),
      googleClientIds,
    },
  };
}

/** All four FIREBASE_* values or none of them (push in the app stays off then). */
function firebaseClientFrom(env: NodeJS.ProcessEnv): FirebaseClientConfig | null {
  const value = {
    apiKey: env.FIREBASE_API_KEY?.trim() ?? '',
    appId: env.FIREBASE_APP_ID?.trim() ?? '',
    senderId: env.FIREBASE_SENDER_ID?.trim() ?? '',
    projectId: env.FIREBASE_PROJECT_ID?.trim() ?? '',
  };
  const given = Object.values(value).filter(Boolean).length;
  if (given === 0) return null;
  if (given < 4) throw new ConfigError('Set all of FIREBASE_API_KEY, FIREBASE_APP_ID, FIREBASE_SENDER_ID and FIREBASE_PROJECT_ID, or none');
  if (!/^[\w-]{20,80}$/.test(value.apiKey)) throw new ConfigError('FIREBASE_API_KEY looks wrong');
  if (!/^\d+:\d+:android:[0-9a-f]+$/.test(value.appId)) throw new ConfigError('FIREBASE_APP_ID must look like 1:1234567890:android:abc123');
  if (!/^\d{5,20}$/.test(value.senderId)) throw new ConfigError('FIREBASE_SENDER_ID must be the project number');
  if (!/^[a-z0-9-]{4,40}$/.test(value.projectId)) throw new ConfigError('FIREBASE_PROJECT_ID looks wrong');
  return value;
}
