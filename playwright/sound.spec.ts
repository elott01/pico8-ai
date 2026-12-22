// The cart's sound coming back after the browser stops it. iOS stops it whenever Safari goes to
// the background, and the export restarts it only from a click in its own page, so the page
// restarts it at the next press (wakeSound in Pico8Game.tsx). That only works if the page has
// declared its sound 'ambient' (soundAmbient): otherwise iOS brings it back broken, which no
// desktop engine shows, so the declaration is checked on its own. Nothing here can leave Safari,
// so each restart test stops the sound itself, the way iOS would, and checks what brings it back.
// What iOS accepts as a tap is its own rule, and only a real iPhone shows it; these check that the
// page asks at each press.

import { test, expect, type Page } from '@playwright/test';
import { BOOT_MS } from './_ci.ts';

test.skip(({ isMobile }) => !isMobile, 'iOS is what stops the sound, and a finger what restarts it');

const state = (page: Page) =>
  page.locator('iframe').evaluate((frame: HTMLIFrameElement) => frame.contentWindow!.pico8_audio_context?.state);

/** Stop the cart's sound as iOS does on the way to the background. */
async function stopSound(page: Page) {
  await page.locator('iframe').evaluate((frame: HTMLIFrameElement) => frame.contentWindow!.pico8_audio_context!.suspend());
  // And it stays stopped on its own: PICO-8 never restarts it
  await page.waitForTimeout(300);
  expect(await state(page)).toBe('suspended');
}

/** Load the page and tap the cart's play button, whose click makes the sound. */
async function started(page: Page) {
  await page.goto('/');
  await page.frameLocator('iframe').locator('#p8_start_button').tap();
  await expect.poll(() => state(page), { timeout: BOOT_MS }).toBe('running');
}

test('a tap on the handheld’s controls brings it back', async ({ page }) => {
  await started(page);
  await stopSound(page);
  await page.getByRole('button', { name: 'Left', exact: true }).tap();
  await expect.poll(() => state(page)).toBe('running');
});

test('the page and the cart declare their sound ambient before it starts', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByRole('button', { name: 'Left', exact: true })).toBeEnabled();
  type Session = { audioSession?: { type: string } };
  const types = await page.locator('iframe').evaluate((frame: HTMLIFrameElement) =>
    [window, frame.contentWindow!].map((win) => (win.navigator as Session).audioSession?.type),
  );
  expect(types).toEqual(['ambient', 'ambient']);
});

test('on the overlay, a touch on PICO-8’s controller brings it back', async ({ page }) => {
  await started(page);
  await page.getByRole('button', { name: 'Fullscreen' }).tap();
  await expect(page.getByRole('button', { name: 'Exit', exact: true })).toBeVisible();
  await stopSound(page);
  const { width, height } = page.viewportSize()!;
  await page.touchscreen.tap(width / 2, height * 0.85);
  await expect.poll(() => state(page)).toBe('running');
});
