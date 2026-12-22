# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```sh
vercel dev                                   # local dev — USE THIS, not `npm run dev`
npm test                                     # full suite (node:test, no framework)
npm run typecheck                            # tsc --noEmit; the suite does NOT typecheck
node --test tests/ratelimit.test.ts          # one file
node --test tests/a.test.ts tests/b.test.ts  # several files
node --test --test-name-pattern="fail-open" "tests/**/*.test.{js,ts}"   # filter by name
npm run test:watch                           # watch mode
npm run build                                # production build -> dist/
npm run bench                                # prompt benchmark; SPENDS Gemini quota
node bench/ab.ts --variants current,perception   # A/B prompt variants
node bench/talk.ts --dry                         # gem-in-eye's dialogue bench; drop --dry to spend quota
npm run test:playwright                      # browser suite; boots Vite itself, no API key
npx playwright test --project=webkit         # the engine that catches the real bugs
node scripts/export-cart.ts gemini           # re-export a cart headless; runs the PICO-8 app
node scripts/cart-label.ts png carts/gemini.p8 label.png   # look at a cart's saved label
node scripts/favicon.ts                      # redraw the favicon from gem-in-eye's head (sprite 76)
```

`playwright/` is a separate suite from `npm test`: four projects in three engines, about 2
minutes, and it needs `npx playwright install chromium webkit firefox` once. **WebKit is not
redundant with Chromium**: the cart switcher was keyboard-unreachable in Safari while passing every
Chromium check. **On macOS 27, Playwright's Firefox hangs at launch** unless it has app data of its
own, which `playwright.config.ts` gives it. See `playwright/README.md`.

`bench/` calls Gemini for real, reading `GEMINI_API_KEY` straight out of `.env.local`. It is a
local tool only: CI never runs it, and it burns free-tier quota, so set `--runs`/`--gap`
deliberately. Results land in `bench/results/`; read the README there before comparing two files.

Everything under `src/`, `api/` and `tests/` is TypeScript. The test glob still spans `{js,ts}` so
a stray `.js` test would not be skipped silently, and it must stay **quoted**: Node expands it, and
zsh would fail on the braces first. `tests/_mocks.ts` holds the shared `VercelRequest`,
`VercelResponse` and `fetch` fakes; it isn't a `*.test.*` file, so the runner skips it.

**`npm run dev` runs Vite only**, so `/api/move` and `/api/talk` 404 and the AI silently does
nothing. Only `vercel dev` runs the serverless functions. It reads `.env.local` and `api/` **at
boot**: after editing either, fully restart it (a Vite hot-restart is not enough).

## Architecture

A PICO-8 cart cannot make network calls, so the AI opponent is driven across four layers:

```
cart (Lua) ⇄ pico8_gpio (128 bytes) ⇄ React poll loop ⇄ /api/move ⇄ Gemini
```

- **`carts/tic_tac_toe.p8`** owns all game logic (turns, win detection) and a local minimax.
  On the CPU's turn it publishes the board to GPIO and waits.
- **Gem-in-Eye is two carts in one export.** `carts/gemini.p8` boots: the hub, gem-in-eye's shop,
  Claude's talk and skill shop, and the GPIO bridge. `carts/gemini_dungeon.p8` is the combat,
  every skill's effect included, and never touches GPIO. Each door is a `load()` that resets the
  machine, so the run crosses in `load()`'s param string, packed in `carry`'s order and read back
  with `stat(6)`. A load costs about a frame on the web. Desktop PICO-8 is noticeably slower, so
  judge speed in an export, not the editor.
- **`src/components/Pico8Game.tsx`** embeds the cart's *exported `.html`* in an iframe (not the
  `.js` — the export needs its own shell) and polls `contentWindow.pico8_gpio` every 100ms.
  **`Handheld.tsx`** draws the device around it: the shell, the slot, the lights, the controls
  and the bottom row. `Pico8Game` passes the screen in as `children` and keeps everything about
  the cart. **`App.tsx`** owns the page's grid (header, carts, device,
  panel, About), rearranged at the widths in `src/styles/_breakpoints.scss`.
- **`src/lib/gpio.ts`** is the byte-protocol source of truth, one `PROTOCOLS` entry per game
  cart and one `TALK_PROTOCOLS` entry for the shop cart (see `docs/gpio-protocol.md`);
  each cart's Lua half must match its entry, and `tests/gpio-protocol.test.ts` parses the Lua
  to check that it does. Nothing outside this file may hardcode a byte offset or board size.
- **`api/move.ts`** holds the API key, calls Gemini, and returns the move plus the model's own
  analysis, which `TurnPanel.tsx` renders as evidence a real LLM chose it. It is
  **game-agnostic**: everything per-cart comes from `api/_games.ts`.
- **`api/talk.ts`** voices gem-in-eye, the shopkeeper in `carts/gemini.p8`: on a purchase it
  judges the agent, prices the sale and speaks. It is a sibling of `move.ts`, not a game in
  `_games.ts`, because a speech has no legal set or right answer.
  - **`api/_talk_prompt.ts`** holds the prompt: only the voice that ships. The versions the
    bench compared to get there are in git history at `e3b5902`, and the digit rules tried
    on 3.5 Flash-Lite at `936982a`, beside their results in `bench/results/`.
  - **`api/_talk_text.ts`** cleans the speech and pages it to the cart's own `wrap_text`.
  - **`api/_talk_request.ts`** validates the request.
  - Both endpoints share the Gemini call, retry, quota and origin rules in
    **`api/_ask_gemini.ts`**.
  - **Only `/api/talk` hedges, on purpose.** If the first call has not answered at
    `HEDGE_MS` (5s), an identical second one goes out and the first success wins. `/api/move`
    goes without because slow calls are rare on 3.5 (2 of 398 benched) and the cart's minimax
    plays a slow turn, not because moves are known to be faster. A call already retrying 503s
    is never hedged.
  - On the page, `Pico8Game.tsx` runs a second poll loop for talk carts. **`src/lib/talk.ts`**
    holds the client and gem-in-eye's memory in `localStorage`, keyed per speaker, and
    **`TalkPanel.tsx`** shows what he was shown and what he said.
- **`api/_games.ts`** is the per-cart dispatch table — board size, prompt, decoding config,
  move parsing, legality, and which analysis fields that game returns. Adding a cart should
  mean one entry here plus one in `PROTOCOLS`, and no edit to `move.ts`.
- **`api/_prompt.ts`** (tic-tac-toe) and **`api/_connect_four.ts`** own the prompts. They live
  outside `move.ts` so `bench/` can import the *real* prompt instead of a copy that would
  drift.

### Byte 10 has two meanings in one handshake

The page writes the move to play (or `NO_MOVE`, 255). The cart then **overwrites byte 10 with
the cell it actually played** before returning to idle, so the page can read back what really
happened. Understanding this requires `gpio.ts`, `Pico8Game.tsx` (`readCartPlayedMove`) and the
cart's `update_ai()` together.

### The fallback is the cart's minimax, not a random move

When Gemini is rate-limited, times out, errors, or returns an illegal cell, the page sends
`NO_MOVE` and the cart plays its own minimax. The LLM is the player; minimax exists only for
availability. The panel labels these turns explicitly — never present a fallback move as the
model's.

## Cross-file invariants

Breaking any of these fails silently, so verify them when touching the relevant code:

- **JSON key order in `buildPrompt` (`api/_prompt.ts`) is load-bearing.** Keys generate in
  order, so each field is conditioned on the ones above it. `commentary` must stay **last**,
  after `move`, or flavour text starts steering the game. `bench/ab.ts` checks this per call
  and reports it as `commentaryLastAlways`.
- **Timeout budget chain:** `getAiTurn` (12s, `src/lib/ai.ts`) must stay *below* the cart's
  `ai_max_frames` (450 frames ≈ 15s). If the cart gives up first it self-plays and the
  read-back finds nothing, so the panel loses the played cell. `CLIENT_ABORT_MS` in
  `api/_ask_gemini.ts` (shared by both endpoints) is a third copy of the same number — it only
  drives the `TOO-LATE` log marker, but if it disagrees the logs misreport which turns the player
  actually saw. Raising the client side past ~13s means raising `ai_max_frames` too, which costs
  a cart re-export (`/reexport-cart`).
- **The quota cap counts Gemini calls, not requests.** `reserveGeminiCall()` sits *inside* the
  retry loop in `askGemini` (`api/_ask_gemini.ts`) — one request can issue several calls.
- **`EXPIRE … NX`, never a plain EXPIRE** in `_ratelimit.ts`; refreshing the TTL each increment
  would push the window out forever and the counter would never reset.
- **Rate limiting fails open.** Any KV error degrades to a per-instance memory Map. A limiter
  outage must never break the game.
- **The model id and decoding settings live in `api/_gemini.ts` and nowhere else.** `move.ts`
  and `bench/_shared.ts` both import them, so the harness cannot benchmark a different model
  than production serves. `bench/variants.ts` builds its `current` control by spreading
  `GENERATION_CONFIG`; restating a decoding field there would make the control not a control.
- **The panel may only present as evidence what the model actually produced.** `TurnPanel`
  exists to show a real LLM chose the move, so anything it renders as reasoning must have
  been *generated*, not supplied. Tic-tac-toe's `lines` qualify — the model derives them.
  Connect Four's threat lines do **not**: `api/_connect_four.ts` computes them and puts them
  in the prompt, so echoing them back would be our own numbers dressed as the model's. Only
  its `reasoning` string is the model's own. Any future cart that moves more derivation into
  code moves the same content out of the evidence column, and the panel has to follow.
- **Analysis fields are per-game, and each game sends only its own.** Tic-tac-toe fills
  `lines`/`winMove`/`blockMove`; Connect Four fills `reasoning`. `TurnPanel` picks its layout
  from which is present, so a game emitting both would render two contradictory records of
  one move. `spec.analysis()` in `_games.ts` is the single place that decides.
- **`game` is sent explicitly and checked against the board length.** Never infer the cart
  from `board.length` — a third cart with 42 cells would then be silently misread. A
  mismatch is a 400.
- **`memory.lastSpeeches` in a `/api/talk` request is untrusted.** The page keeps gem-in-eye's
  past speeches in `localStorage`, which a player can edit, so they are the one route by which
  typed text could reach a prompt. `_talk_request.ts` cleans them to the cart's character set,
  keeps the last 3, caps their length, and the prompt quotes them as data. Don't loosen that.
- **The `/api/move` and `/api/talk` wire contracts live in `api/_types.ts` and nowhere else.**
  `move.ts` annotates its response bodies with it and `src/lib/ai.ts` imports it, so the producer
  and consumer break together. Restating the shape on either side reintroduces silent drift —
  that is how `emptyCell` vs `emptyCells` shipped past typecheck, tests and build.
- **Gem-in-Eye's two carts share a section byte for byte.** `-- >> shared` to `-- << shared`
  holds the knight, the hud, collision, doors and `carry`. It must be identical in both carts,
  and it draws only from sprites 0-63, which must match too. Edit it in one cart and copy it to
  the other; `tests/cart-bundle.test.ts` fails otherwise. `carry`'s order is the param's format,
  so a key added on one side shifts every value after it. What crosses must be a number or a
  word, because `split` leaves `"false"` a truthy string: a flag goes as 0/1.
- **A Claude skill's id is its place in `skill_names`** (shared section). `skill_costs`, the hub's
  `skill_shop` rows, the icons (sprite 19 + id) and the dungeon's sounds (sfx 47 + id) all go by
  position, and so do `skills` (a bitmask) and `skill` in `carry`. Add a skill at the end of all
  five together, and never remove one from the middle. `skill_fx` in the dungeon is keyed by name
  instead, so a skill sold without an effect fails `tests/skills.test.ts` rather than firing
  another's. A full charge (a held ❎)
  always fires and always costs, even with nothing to act on: an effect run again starts over, or
  adds another (zero-shot's beams), and never refuses. Effects live only in the dungeon: the hub is
  short of tokens, and in the lore skills don't run on main.

## Gotchas

### Carts and PICO-8

- **Cart edits need a PICO-8 re-export.** After editing a `.p8`'s code, sprites, map, sound or
  label, tell the user to run `/reexport-cart <cart>`, which exports through PICO-8's headless
  `-export` and checks the result. It runs the PICO-8 app outside the repo, so it's manual-only:
  Claude can't invoke it, and shouldn't run `scripts/export-cart.ts` unasked.
  Comment-only edits need no re-export. An edit to `gemini_dungeon.p8` means
  `/reexport-cart gemini`, since the export bundles every cart the code loads by name.
  - **A label edit needs one too.** The `.html` embeds the label as the play button's poster, and
    `tests/cart-labels.test.ts` fails until the two agree. It also checks the cart switcher's
    picture, `public/labels/<cart>.png`, which the export rewrites and a `cart-label.ts restore`
    skips; regenerate it with
    `node scripts/cart-label.ts png carts/<cart>.p8 public/labels/<cart>.png 1`.
  - **Gem-in-Eye's label is composed, not captured.** Its title is on no game screen, so a Ctrl-7
    capture would silently drop it. Redraw only the changed pixels with `cart-label.ts`'s
    `readLabelPng` and `withLabel`, as `29f28bd` did.
- **`carts/` is the only copy of a cart that counts.** PICO-8 resolves a bare `load` against its
  *own* carts folder, which has already left two tic-tac-toe carts drifting apart unnoticed. Run
  Gem-in-Eye with `pico8 -root_path <repo>/carts`, or the hub's door finds no dungeon.
- **Never name a global after a PICO-8 built-in.** A global `flip` replaced the function PICO-8's
  main loop calls every frame and crashed the cart, with no warning beforehand.
- **Input that changes during a `load()` is lost.** A key released mid-load stays held in the next
  cart, and one pressed then never arrives. So the specs that walk through a door steer through
  `pico8_buttons`, not the keyboard, with the helpers in `playwright/_doors.ts`.
- **Gem-in-Eye's shop backdrop is the hub's sprites 128-255**, one `memcpy` to the screen's top
  half, so anything drawn there shows up behind gem-in-eye.
- **Gem-in-Eye's sfx slots are split**: effects in 0-15, each cart's track from 16, the
  dungeon's own effects above its track (35-52), and its rollback screen's theme above those
  (53 up), which a death starts in place of the fight. `music(n, fade, 7)` keeps channels 0-2 for the
  track, so a track has three voices, and every effect goes through `sound(n)`, which plays it on
  channel 3, each cutting off the last. `tests/cart-sound.test.ts` fails if an effect played is
  blank or a music slot, or if a slot the shared section plays differs between the carts.
  - **An effect's length is its LEN** (loop start, with loop end 0), so channel 3 frees as it
    ends. The text blip and the wave warning wait for that (`stat(49)`); without it they'd go
    quiet for the whole 32 notes after every other effect.
  - **A `load()` cuts off any sound**, so a door's plays in the cart it arrives at (`arrive()`),
    and every door stops the music, so each cart starts its own.

### Tooling and deploys

- **Files in `api/` become public routes** unless underscore-prefixed, which is why the limiter
  lives in `api/_ratelimit.ts`.
- **Never prefix an env var with `VITE_`**: those are inlined into the browser bundle.
- **`allowImportingTsExtensions` and `rewriteRelativeImportExtensions` are a pair.** Imports carry
  explicit `.ts`/`.tsx` extensions so Node can strip types for `npm test`. Vercel's builder emits
  `.js`, and without the rewrite flag the emitted `api/move.js` still imports `./_ratelimit.ts`,
  which isn't in the bundle, so every request dies with `FUNCTION_INVOCATION_FAILED`. `npm test`,
  `typecheck`, `build` and `vercel dev` all pass either way; only a real deploy fails.
- **TypeScript must stay on 5.x.** Vercel's builder compiles `api/*.ts` with the project's local
  TypeScript ("local user-provided" in the build log), and TypeScript 7 (the Go rewrite) lacks the
  compiler-host API it calls. The deploy dies with `Cannot read properties of undefined (reading
  'readFile')` after `vite build` has succeeded, so it looks like a frontend problem. Everything
  local passes on 7; reproduce deploy issues with `vercel build`, not `npm run build`.
- **Node runs `.ts` tests by stripping types, not compiling them**, so `npm test` passes on code
  that doesn't typecheck, and only *erasable* syntax works: no `enum`, `namespace` or parameter
  properties. `erasableSyntaxOnly` in `tsconfig.json` makes that a typecheck error; don't remove
  it. Type-only imports need `import type`.
- **Module state doesn't survive `vercel dev`'s per-request reload**, which is why rate-limit
  counters live in KV, not memory.
- **If the AI always plays the first empty cell**, `GEMINI_API_KEY` is unset and `api/move.ts`
  took its no-key branch.
- **A hot reload of `Pico8Game.tsx` turns POWER off.** It resets the cart's status to `loading`
  but keeps the iframe, so `onLoad` never fires again and both poll loops skip every tick: the AI
  stops answering. It's dev-only; reload the page.

### The page

- **The theme storage key is duplicated on purpose.** `index.html`'s inline pre-paint script and
  `STORAGE_KEY` in `ThemeToggle.tsx` must agree. The script can't be a module: a deferred one runs
  after first paint, so a stored choice that disagrees with the OS would flash the wrong theme on
  every load.
- **`tabIndex={0}` on a `<button>` or a link is required, not redundant.** Default Safari leaves
  buttons and links out of the tab order, so without it the carts, the theme control, the
  handheld's bottom row and every link are unreachable by keyboard. It looks like something a
  linter should strip; deleting it silently makes the page mouse-only in Safari. The handheld's
  D-pad, keys and pause button are `-1` on purpose (The handheld, below).
- **The PICO-8 export swallows Tab**, so once focus is in a running cart only a mouse click gets
  it out. Catching Tab from the page was tried and reverted, because it moved focus invisibly; a
  way out would have to be a visible control. **So Tab reaches only what comes before the iframe
  in the DOM.** The carts come first in the DOM at every width, the handheld's bottom row is first
  in `Handheld`'s DOM (CSS `order` draws it at the bottom), and the header's `#about` link is the
  keyboard's way to About. A new control the keyboard needs goes before the iframe.
  `eject.spec.ts` and `about.spec.ts` check these paths.
- **Body text sizes are `calc(Npx + var(--text-step))`.** On a `$big` window that adds 2px and
  `--page-width` grows with it, so a bare `font-size` in the page's text silently misses the step.
  Silkscreen, the handheld and the cartridges stay out of it: they keep their scale.
- **Colours belong in `src/styles/`, never in a `.tsx`**, where a hex code is invisible to the
  light/dark switch. Badges carry a semantic `kind` (`win`/`threat`/`notice`) that maps to a
  class. The handheld's and the cartridges' colours sit outside the theme mixins in `tokens.scss`
  on purpose: the device looks the same in both themes.
- **Silkscreen is set only at multiples of 8px, and in px.** A font pixel is 1/8 em, so any other
  size, a `rem` or a `clamp()`, blurs, and any `letter-spacing` pushes letters off the grid. It's
  bundled from `@fontsource/silkscreen` in `main.tsx`.
- **`src/lib/site.ts`, the bio and links in About, is Ethan's to fill in by hand.** An empty field
  is left off the page, so leave one empty rather than inventing a placeholder.

### The handheld

The reasons behind these rules are in the comments beside the code they guard, and in the commits
that wrote it. Read those before changing the screen, the controls, the bottom row, fullscreen,
the phone overlay or the CRT filter. These are the rules that fail silently:

- **The screen is a crop of PICO-8's page, at PICO-8's numbers.** From `$full-device` up, the
  iframe is 540 × 539 behind a 512px window, because the export draws a whole multiple of 128 only
  when its frame is at least 512px. `screen.spec.ts` fails if a new PICO-8 moves the game. The
  window is `overflow: clip`, not `hidden`, which focus scrolls. **`scrolling="no"` on the iframe
  is required**: headless browsers draw no scrollbars, so only the spec's check of the attribute
  would notice it gone.
- **`--device-height` is the shell's height, copied by hand.** On a short window the handheld is a
  `transform` at 0.75, the only scale that keeps 4px blocks on whole pixels, and a transform
  leaves the box full-size, so `.device` sizes itself from it. `$full-height`, `$tight-height` and
  `layout.spec.ts`'s shortest window are measured from it too, so a change to the shell's height
  (the bezel, the glass, a caption row) moves all four; `screen.spec.ts` fails if they drift.
  Never shrink `--stage-size` instead: PICO-8 has to keep measuring a 540px iframe, or it blurs.
- **Touches inside the cart's page are stopped** outside the phone's overlay, by `keepTouchOut`
  (`Pico8Game.tsx`). At its first touch PICO-8 switches to its own touch layout, which breaks the
  crop and zeroes `pico8_buttons`. `controls.spec.ts` checks it on the mobile project.
- **The D-pad, keys and pause button write `pico8_buttons[0]`** (bits in `src/lib/buttons.ts`)
  and never take focus: every handheld button keeps it on a mouse press (`keepFocus`), and the
  controls are `tabIndex -1`. They let go of everything on a cart change and when the tab is
  hidden, but not on window blur, which fires whenever focus enters the cart. Pause (`0x40`) is
  the only way a player without a keyboard reaches the board games' two-player switch. Its
  caption names P, never Enter, which presses whatever page button has focus.
- **The keyboard only draws on the controls** (`watchKeys`). It must never write
  `pico8_buttons`: the runtime already has the key, and `pressButtons` overwrites the whole int.
- **The D-pad's tilt rules use `:has()`** and fail silently without it. Playwright's WebKit paints
  3D flat in screenshots, so measure it with `getBoundingClientRect`, as `controls.spec.ts` does.
- **Each bottom-row button is named by visually hidden text (`.name`)**, which screen readers and
  every spec find it by. CRT's light is lit by `.shell:has(.crtButton[aria-pressed='true'])`, so
  it can't disagree with what a screen reader hears; don't give it state of its own.
- **The volume slider is a gain after PICO-8's own volume**, which the export won't let the page
  set. `routeAudio` (`src/lib/volume.ts`) must wrap `AudioNode.prototype.connect` before the cart
  starts, so `Pico8Game` calls it from the iframe's `onLoad`; a cart started earlier plays at full
  volume.
- **The cart's sound is declared `ambient`, and restarted at the next press** (`soundAmbient` and
  `wakeSound` in `Pico8Game.tsx`). iOS stops it whenever Safari goes to the background, and at the
  default `auto` it comes back saying `running` but silent, past anything the page can do. No
  desktop engine shows that, so `sound.spec.ts` checks the declaration itself. A change here needs
  a real iPhone, through Safari's Web Inspector, whose Emulate User Gesture runs console lines as
  a tap.
- **Fullscreen is the export's own `p8_request_fullscreen()`**, called in the iframe.
  `iframe.requestFullscreen()` works, but PICO-8 can't tell and draws 768 where 1024 fits. Focus
  the iframe by hand: `p8_give_focus` targets a hidden textarea here, leaving a cart that takes no
  keys. The cart must stay in this page's iframe, where the poll loops live: `/games/<cart>.html`
  opened directly plays with no AI at all.
- **In real fullscreen, a control has to be inside the cart's page**, since the iframe takes every
  click. `FullscreenLayer.tsx` portals into `p8_playarea` and carries its own CSS and Silkscreen.
- **The phone's overlay** (`(hover: none), (pointer: coarse)`) is a popover with
  `position: fixed`, and must stay in the DOM. Set `p8_touch_detected` only after `p8_run_cart`,
  or the export boots its touch path. `holdPageStill` needs `passive: false`, or Safari ignores
  the cancel. The specs run in an engine without Safari's bars, so anything about them needs a
  real iPhone. Only Chromium's touch emulation can drag (`Input.synthesizeScrollGesture`);
  WebKit's can't.
- **`matchHandheld` (`src/lib/controller.ts`) swaps the overlay's O and X** to match the shell.
  The picture and the bits trade together or not at all, and `tests/controller.test.ts` reads
  every export, so a PICO-8 that redraws its controller fails there.
- **A broken CRT shader is silent**, because the CSS fallback (`_crt.scss`) still looks like a CRT
  filter. Test it by reading its buffer, not a screenshot (`crt.spec.ts`). Never lose the WebGL
  context in an effect's cleanup: StrictMode's second mount gets the dead one back. Row reads
  force mip level 0, or WebKit smears every line sideways, which headless Chromium doesn't show.

## Known limitation — two-ply sight, in both carts

The move priority (win → block → center → corner) has no concept of forks, so a player taking
two opposite corners can still win at tic-tac-toe. See Known limits, under Design decisions in
`README.md`.

This is not a tic-tac-toe quirk. Connect Four reproduces it exactly: the `double-threat`
fixture, where one column creates two winning threats at once, is **0/9 across every prompt
variant tested** — always answered with the centre column. Two carts, two prompt styles, the
same blind spot, measured (`bench/results/README.md`).

Treat it as a property of the model rather than a prompt that needs more work. The only
variant that ever solved a fork did so by having the answer computed for it — which is a
decision about how much the code plays, not a prompt fix. The cart's own fallback shares the
blind spot, which is one reason strengthening it would misrepresent where the intelligence is.
