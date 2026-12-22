// A cart plays a sound by its slot number, and each way that number can go wrong is silent:
//
// - The slot is blank, so the event makes no sound. Fix: write the effect into that slot, or
//   play the one it was meant to be.
// - The slot is one of the cart's music's. The effect then plays a bar of the track, and an edit
//   to either changes both. Fix: move the effect to a free slot. Gem-in-Eye's carts keep effects
//   in 0-15 and the dungeon's own above its track (CLAUDE.md).
// - Gem-in-Eye's shared section plays a slot that holds different sounds in its two carts. Each
//   cart has its own sound memory, so the same line of code sounds different in each room. Fix:
//   copy the effect into the other cart.
//
// A skill's sound is `sound(base + skill)`, so it counts as slots base + 1 to base + the number of
// skill_names.

import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

import { CART_ORDER } from '../src/lib/carts.ts';
import { bundledCarts, sharedSection } from '../scripts/cart-bundle.ts';
import { stripComments } from '../scripts/strip-comments.ts';

const url = (path: string): URL => new URL(`../${path}`, import.meta.url);
const exists = (id: string): boolean => existsSync(url(`carts/${id}.p8`));
const readCart = (id: string): string => readFileSync(url(`carts/${id}.p8`), 'utf8');

const section = (cart: string, name: string): string[] => {
  const m = new RegExp(`^__${name}__\\n([\\s\\S]*?)(?=^__\\w+__$|(?![\\s\\S]))`, 'm').exec(cart);
  return m ? m[1]!.split('\n').filter((l) => l.trim()) : [];
};
const code = (cart: string): string => stripComments(section(cart, 'lua').join('\n'));

/** The slots the code plays: sfx(n, ...) and sound(n), and sound(base + skill) for every skill. */
function played(lua: string, skills: number): number[] {
  const ids = new Set<number>();
  for (const m of lua.matchAll(/\b(?:sfx|sound)\((\d+)[,)]/g)) ids.add(Number(m[1]));
  for (const m of lua.matchAll(/\bsound\((\d+) \+ skill\)/g)) {
    for (let k = 1; k <= skills; k++) ids.add(Number(m[1]) + k);
  }
  return [...ids].sort((a, b) => a - b);
}

const skillCount = (cart: string): number => {
  const names = /\bskill_names = split"([^"]*)"/.exec(code(cart))?.[1];
  return names ? names.split(',').length : 0;
};

/** True if the sfx line has a note with any volume. */
const sounds = (line: string | undefined): boolean =>
  !!line && Array.from({ length: 32 }, (_, i) => line[8 + i * 5 + 3]).some((v) => v !== '0');

/** The slots the cart's music patterns play; a channel byte of 0x40 or more is off. */
const musicSlots = (cart: string): Set<number> =>
  new Set(section(cart, 'music').flatMap((l) => (l.split(' ')[1]?.match(/../g) ?? []).map((h) => parseInt(h, 16)).filter((c) => c < 0x40)));

describe('cart sounds', () => {
  const ids = [...new Set(CART_ORDER.flatMap((id) => [id, ...bundledCarts(id, (o) => (exists(o) ? readCart(o) : ''))]))];
  for (const id of ids.filter(exists)) {
    describe(id, () => {
      const cart = readCart(id);
      const sfx = section(cart, 'sfx');
      const plays = played(code(cart), skillCount(cart));

      it('has notes in every sound its code plays', () => {
        const blank = plays.filter((n) => !sounds(sfx[n]));
        assert.deepEqual(blank, [], `carts/${id}.p8 plays sfx ${blank.join(', ')}, which hold no notes`);
      });

      it("plays no sound its music plays", () => {
        const music = musicSlots(cart);
        const clash = plays.filter((n) => music.has(n));
        assert.deepEqual(clash, [], `carts/${id}.p8 plays sfx ${clash.join(', ')} as effects, but its music plays them too`);
      });
    });
  }

  for (const id of CART_ORDER.filter(exists)) {
    const cart = readCart(id);
    const shared = sharedSection(cart);
    if (shared === null) continue;
    for (const other of bundledCarts(id, (o) => (exists(o) ? readCart(o) : '')).filter(exists)) {
      it(`${id}: its shared section's sounds are the same in ${other}.p8`, () => {
        const mine = section(cart, 'sfx'), theirs = section(readCart(other), 'sfx');
        const differ = played(stripComments(shared), skillCount(cart)).filter((n) => mine[n] !== theirs[n]);
        assert.deepEqual(differ, [], `sfx ${differ.join(', ')} differ between carts/${id}.p8 and carts/${other}.p8; copy them over`);
      });
    }
  }
});
