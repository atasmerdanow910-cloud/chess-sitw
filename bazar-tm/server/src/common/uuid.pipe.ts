import { Injectable, PipeTransform } from '@nestjs/common';
import { isUUID } from 'class-validator';
import { errors } from './api-error';

/**
 * Route ids that are not UUIDs can't belong to anything: answer "not found" (404, same shape as
 * every other error) instead of a framework-specific 400 that would hint at the id format.
 */
@Injectable()
export class UuidPipe implements PipeTransform<string, string> {
  constructor(private readonly what = 'Resource') {}

  transform(value: string): string {
    if (!isUUID(value)) throw errors.notFound(this.what);
    return value;
  }
}
