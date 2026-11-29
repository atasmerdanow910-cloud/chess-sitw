/**
 * Limits how many heavy operations run at the same time. Extra callers wait in line.
 * Used to keep password hashing (Argon2id, ~19 MiB each) from exhausting a small server's
 * memory under a burst of sign-ins: the work is queued, never run all at once.
 */
export class Semaphore {
  private active = 0;
  private readonly waiting: Array<() => void> = [];

  constructor(private readonly max: number) {}

  private async acquire(): Promise<void> {
    if (this.active < this.max) {
      this.active++;
      return;
    }
    await new Promise<void>((resolve) => this.waiting.push(resolve));
    this.active++;
  }

  private release(): void {
    this.active--;
    this.waiting.shift()?.();
  }

  /** Runs the task once a slot is free, releasing the slot even if it throws. */
  async run<T>(task: () => Promise<T>): Promise<T> {
    await this.acquire();
    try {
      return await task();
    } finally {
      this.release();
    }
  }
}
