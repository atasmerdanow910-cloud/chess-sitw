import { Semaphore } from './semaphore';

describe('Semaphore', () => {
  it('never runs more than the allowed number at once', async () => {
    const gate = new Semaphore(2);
    let active = 0;
    let peak = 0;
    const task = () =>
      gate.run(async () => {
        active++;
        peak = Math.max(peak, active);
        await new Promise((r) => setTimeout(r, 15));
        active--;
      });
    await Promise.all(Array.from({ length: 10 }, task));
    expect(peak).toBe(2);
    expect(active).toBe(0);
  });

  it('frees the slot even when a task throws', async () => {
    const gate = new Semaphore(1);
    await expect(gate.run(async () => Promise.reject(new Error('boom')))).rejects.toThrow('boom');
    // If the slot had leaked, this second task would hang and time the test out.
    await expect(gate.run(async () => 'ok')).resolves.toBe('ok');
  });

  it('runs queued tasks in the order they arrived', async () => {
    const gate = new Semaphore(1);
    const order: number[] = [];
    await Promise.all([1, 2, 3].map((n) => gate.run(async () => void order.push(n))));
    expect(order).toEqual([1, 2, 3]);
  });
});
