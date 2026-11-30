import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpStatus,
  INestApplication,
  PayloadTooLargeException,
  RequestMethod,
  ValidationError,
  ValidationPipe,
} from '@nestjs/common';
import { NestExpressApplication } from '@nestjs/platform-express';
import type { Express, Response } from 'express';
import helmet from 'helmet';
import { ApiError } from './common/api-error';
import { AppConfig } from './config/env';

/** Field names only: values (passwords, phones) never go back into an error. */
function fieldNames(errors: ValidationError[], parent = ''): string[] {
  return errors.flatMap((e) => {
    const path = parent ? `${parent}.${e.property}` : e.property;
    return e.children?.length ? fieldNames(e.children, path) : [path];
  });
}

/** A too big upload gets the same error shape as every other error. */
@Catch(PayloadTooLargeException)
class TooLargeFilter implements ExceptionFilter {
  catch(_error: PayloadTooLargeException, host: ArgumentsHost): void {
    host
      .switchToHttp()
      .getResponse<Response>()
      .status(HttpStatus.PAYLOAD_TOO_LARGE)
      .json({ statusCode: HttpStatus.PAYLOAD_TOO_LARGE, error: 'file_too_large', message: 'The file is larger than 8 MB' });
  }
}

/**
 * Security and API settings shared by the real server and the tests,
 * so the tests check exactly what runs in production.
 */
export function configureApp(app: INestApplication, config: AppConfig): void {
  // The shop's link page (/s/<code>, its QR code) lives at the site root, not under the API.
  app.setGlobalPrefix('api/v1', { exclude: [{ path: 's/:code', method: RequestMethod.GET }] });

  // Behind nginx: trust the proxy on the same machine only, so client IPs (rate limits, audit) are real.
  (app.getHttpAdapter().getInstance() as Express).set('trust proxy', 'loopback');

  // Security headers: nosniff, frame-deny, HSTS (when served over HTTPS), no X-Powered-By.
  // Photos may be shown by pages of the same site (the developer preview runs on another port).
  app.use(helmet({ crossOriginResourcePolicy: { policy: 'same-site' } }));

  // Browsers only: the mobile app does not use CORS. Unknown origins get no CORS headers.
  app.enableCors({
    origin: config.corsOrigins,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
    credentials: false,
    maxAge: 600,
  });

  // Every request body is validated against its DTO; unknown fields (for example a forged
  // "role" or "shopId") are rejected, not silently ignored.
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
      exceptionFactory: (errors) =>
        new ApiError('validation_failed', HttpStatus.BAD_REQUEST, 'Request has invalid or unknown fields', { fields: fieldNames(errors) }),
    }),
  );
  app.useGlobalFilters(new TooLargeFilter());

  // Photos: file names are random and never change, so phones may cache them for a long time.
  // On the server nginx serves this folder itself (SERVE_MEDIA=false).
  if (config.media.serve) {
    (app as NestExpressApplication).useStaticAssets(config.media.dir, {
      prefix: `${config.media.urlPrefix}/`,
      immutable: true,
      maxAge: '30d',
      index: false,
      dotfiles: 'deny',
      fallthrough: false,
    });
  }
}
