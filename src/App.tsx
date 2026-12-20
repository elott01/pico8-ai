import { useEffect, useRef, useState } from 'react';
import Pico8Game from './components/Pico8Game.tsx';
import CartCard from './components/CartCard.tsx';
import ThemeToggle from './components/ThemeToggle.tsx';
import About from './components/About.tsx';
import { CART_ORDER, CARTS } from './lib/carts.ts';
import { SITE } from './lib/site.ts';
import type { CartId } from './lib/gpio.ts';
import styles from './App.module.scss';

export default function App() {
  // The shelf's first cart to start with, and null once Eject has emptied the device.
  const [game, setGame] = useState<CartId | null>(CART_ORDER[0]);
  // Each cart is a 1.6MB PICO-8 runtime, so a switch is not instant. Latching here stops a
  // second selection racing the first — two `src` writes in flight would leave the poll loop
  // reading whichever iframe won. Cleared when the new cart reports ready.
  const [swapping, setSwapping] = useState(false);
  const carts = useRef<HTMLDivElement>(null);

  // After an eject, focus goes to the shelf, where the next move is. Left alone it would
  // drop to the page: Eject disables itself once the slot is empty, and a disabled button
  // can't keep focus.
  useEffect(() => {
    if (game === null) carts.current?.querySelector('button')?.focus();
  }, [game]);

  const status =
    game === null ? 'Cartridge ejected' : swapping ? `Loading ${CARTS[game].name}…` : `${CARTS[game].name} loaded`;

  return (
    <main className={styles.page}>
      {/* The header, the carts, the device and the panel share one grid; Pico8Game supplies
          the device and the panel. The header is its own full-width row, so its edges line up
          with the rest at every layout. The grid moves the carts between layouts, but they
          always come before the device in the DOM: the cart's iframe swallows Tab, so Tab
          has to reach them before it. */}
      <div className={styles.arcade}>
        <header className={styles.header}>
          <div className={styles.titles}>
            <h1 className={styles.title}>
              Ethan’s{' '}
              <span className={styles.pun}>
                Pico-<span className={styles.ai}>AI</span>ght
              </span>{' '}
              Arcade
            </h1>
            {/* Has to name PICO-8: without it, anyone who doesn't know the console reads the
                title's pun as "aight". */}
            <p className={styles.tagline}>PICO-8 cartridges with Google Gemini built in.</p>
          </div>
          <div className={styles.tools}>
            <nav className={styles.nav} aria-label="Site">
              {/* The keyboard's way to About too: it comes after the cart, which swallows Tab,
                  and following this moves Tab's starting point there. tabIndex={0} on both
                  links for the reason CartCard gives: WebKit leaves links out of the tab order
                  by default, as it does buttons. */}
              <a className={styles.link} href="#about" tabIndex={0}>
                About
              </a>
              {/* A new tab, against the usual advice, because leaving this one loses what the
                  page can't restore: a game in progress, the panel's turns, a dungeon run.
                  Coming back with Back can start the cart over. So it says so. */}
              <a
                className={`${styles.link} ${styles.source}`}
                href={SITE.repo}
                target="_blank"
                rel="noopener"
                tabIndex={0}
              >
                Source
                {/* Positioned out of flow, so browsers put a space before it in the name */}
                <span className={styles.srOnly}>(opens in a new tab)</span>
                <svg
                  aria-hidden="true"
                  width="12"
                  height="12"
                  viewBox="0 0 12 12"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="1.5"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                >
                  <path d="M4 2h6v6M10 2 2 10" />
                </svg>
              </a>
            </nav>
            <ThemeToggle />
          </div>
        </header>

        <section className={styles.shelf} aria-labelledby="carts-heading">
          <h2 id="carts-heading" className={styles.shelfHeading}>
            Cartridges
          </h2>
          <div ref={carts} className={styles.carts} role="group" aria-label="Choose a cartridge">
            {CART_ORDER.map((id) => (
              <CartCard
                key={id}
                id={id}
                selected={id === game}
                busy={swapping}
                onSelect={(next) => {
                  setSwapping(true);
                  setGame(next);
                }}
              />
            ))}
          </div>
        </section>

        {/* The game area changes underneath the buttons, which is invisible without this. */}
        <p className={styles.srOnly} role="status">
          {status}
        </p>

        <Pico8Game game={game} onReady={() => setSwapping(false)} onEject={() => setGame(null)} />
      </div>

      <About />
    </main>
  );
}
