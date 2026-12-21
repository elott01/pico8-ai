// The security headers in vercel.json. Playwright can't see them, since it boots Vite, which
// never reads vercel.json, so a wrong value would first show on a deploy. These hold the two
// that can break the page outright: the page iframes its own /games/*.html, so a frame header
// of 'none' or DENY blanks every cart.

import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

type Rule = { source: string; headers: { key: string; value: string }[] };

const config = JSON.parse(readFileSync(new URL('../vercel.json', import.meta.url), 'utf8')) as { headers?: Rule[] };

/** The value of a header on every path, or undefined if no rule sets it there. */
function everywhere(key: string): string | undefined {
  const rule = config.headers?.find((r) => r.source === '/(.*)');
  return rule?.headers.find((h) => h.key.toLowerCase() === key.toLowerCase())?.value;
}

describe('vercel.json headers', () => {
  it('lets the page frame its own carts, and only its own', () => {
    assert.equal(everywhere('Content-Security-Policy'), "frame-ancestors 'self'");
    assert.equal(everywhere('X-Frame-Options'), 'SAMEORIGIN');
  });

  it('leaves the features the carts use alone', () => {
    const policy = everywhere('Permissions-Policy') ?? '';
    for (const feature of ['fullscreen', 'gamepad', 'autoplay']) {
      assert.doesNotMatch(policy, new RegExp(`\\b${feature}\\b`), `Permissions-Policy must not restrict ${feature}`);
    }
  });
});
