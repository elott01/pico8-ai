// Walking the knight through Gem-in-Eye's doors, for doors.spec.ts and volume.spec.ts.
// Underscore-prefixed and not a *.spec.ts, so the runner doesn't take it for tests.
//
// PICO-8's web runtime logs every cart it runs (`run_cart current_filename: <cart>.p8`) just
// after the param that load() handed it (`param_str_pending: ...`), so the switches and the run
// they carry are read off the console. If a PICO-8 update stops logging that, the tests that walk
// through a door fail rather than passing.
//
// Input races the doors. Whatever changes while a cart is loading is lost: a key released then
// stays held in the next cart, and one pressed then never arrives. A keyboard-driven version
// passed about seven runs in ten. So the knight is steered through `pico8_buttons`, the
// export's button state, which the runtime takes up when it changes. It is one number, so the
// first change a cart sees replaces anything stale, and the walk keeps changing it, on and off,
// until a door takes him. (A player can hit the same race by letting go of a key mid-load.)

import { expect } from '@playwright/test';
import type { Page } from '@playwright/test';

export type Run = { cart: string; param: string[] };

/** Every cart the runtime starts, in order, with the param it was handed. */
function watchRuns(page: Page): Run[] {
  const runs: Run[] = [];
  let param: string[] = [];
  page.on('console', (msg) => {
    const text = msg.text();
    const pending = /param_str_pending: (\S*)/.exec(text);
    if (pending) param = pending[1]!.split(',');
    const run = /run_cart current_filename: (\w+)\.p8/.exec(text);
    if (run) runs.push({ cart: run[1]!, param });
  });
  return runs;
}

/** Hold player 1's buttons, as a bitfield; 0 lets go of everything. */
export const hold = (page: Page, buttons: number) =>
  page.evaluate((b) => {
    const cart = (document.querySelector('iframe') as HTMLIFrameElement).contentWindow!;
    (cart as unknown as { pico8_buttons: number[] }).pico8_buttons[0] = b;
  }, buttons);

/**
 * Press `buttons`, on and off, until the runtime starts `cart`. With a direction, that means
 * the knight walked through a door.
 */
export async function pressUntil(page: Page, runs: Run[], buttons: number, cart: string, timeout = 15_000): Promise<Run> {
  const before = runs.length;
  const arrived = () => runs.slice(before).find((r) => r.cart === cart);
  const deadline = Date.now() + timeout;
  try {
    // 150ms held is about 4 pixels; a door is under 8 from where you arrive
    while (!arrived()) {
      if (Date.now() > deadline) throw new Error(`pressing button ${buttons} never loaded ${cart}.p8`);
      await hold(page, buttons);
      await page.waitForTimeout(150);
      await hold(page, 0);
      await page.waitForTimeout(50);
    }
  } finally {
    await hold(page, 0);
  }
  return arrived()!;
}

/** Load the page, start Gem-in-Eye, and wait for the hub. Returns the runs as they come in. */
export async function startHub(page: Page): Promise<Run[]> {
  const runs = watchRuns(page);
  await page.goto('/');
  // The cart the page starts with
  await expect(page.locator('iframe')).toHaveAttribute('src', /gemini/);
  // The export waits for a click before it starts
  await page.frameLocator('iframe').locator('#p8_start_button').click();
  await expect
    .poll(() => runs.map((r) => r.cart), { message: 'the hub never booted', timeout: 20_000 })
    .toContain('gemini');
  return runs;
}
