# Ethan's Pico-AIght Arcade

**[▶ Play it](https://pico-aight.vercel.app)** &nbsp;·&nbsp; [![tests](https://github.com/elott01/pico8-ai/actions/workflows/test.yml/badge.svg)](https://github.com/elott01/pico8-ai/actions/workflows/test.yml)

PICO-8 cartridges with Google Gemini built in.

[![The arcade: a lavender handheld running Gem-in-Eye's shop, with the shelf of carts on its left and, on its right, the Gemini panel showing gem-in-eye's verdict on a purchase](docs/screenshot.png)](https://pico-aight.vercel.app)

PICO-8 games embedded in a React app and played in a handheld drawn around the cart, with
Gemini on the other side of each: the opponent in two board games, and the shopkeeper in a
dungeon crawler. One Vercel deploy: a static Vite/React frontend plus two serverless
functions (`api/move.ts` and `api/talk.ts`) that hold the API key.

Three carts, on a shelf beside the handheld:

| cart | why it is here |
| --- | --- |
| **Tic-tac-toe** | 3×3. Solved by 40 lines of minimax, so it proves the pipeline — not the model |
| **Connect Four** | 7×6. No cheap perfect play, so the model's judgement does real work |
| **Gem-in-Eye** | A dungeon crawler whose shopkeeper is Gemini. No board and no right answer, so the model does what code can't: judge the run and talk about it, in character. Its second shopkeeper, Claude, is scripted for now |

The side panel shows the model's own output for every turn — its analysis of a move, or
what gem-in-eye was shown and what he said — so you can see what it saw, and when the cart
stood in for it instead. Which prompt each cart ships was **chosen by measurement**, not
taste: see [`bench/`](bench/results/README.md).

## Architecture

One Vercel project: static frontend + two serverless functions sharing an origin (no CORS,
one URL). The Gemini key lives only in the functions' environment, never in the browser.

```
┌─ Vercel ─────────────────────────────────────────────────────────┐
│                                                                  │
│  Browser                          Serverless                     │
│  ┌───────────────────────┐  fetch ┌─────────────────────────┐    │
│  │ React app (static)    │ ──────►│ /api/move               │──┐ │
│  │                       │◄────── │ board → move + analysis │  │ │
│  │  ┌─────────────────┐  │  JSON  └─────────────────────────┘  │ │
│  │  │ PICO-8 player   │  │                                     │ │
│  │  │ cart ⇄ gpio     │  │  fetch ┌─────────────────────────┐  │ │
│  │  └─────────────────┘  │ ──────►│ /api/talk               │──┤ │
│  │    ▲ poll + r/w       │◄────── │ stats → price + speech  │  │ │
│  └────┴──────────────────┘  JSON  └─────────────────────────┘  │ │
│                                   same key, quota and retries  │ │
└────────────────────────────────────────────────────────────────┼─┘
                                                           HTTPS ▼
                                                            Gemini API
```

**The core trick:** a PICO-8 cart can't make network calls. It talks to the page through
its GPIO memory (128 bytes at `0x5f80`–`0x5fff`), which the web export mirrors to a JS
array (`pico8_gpio`). The cart pokes/peeks; the JS reads/writes the same array and does the
networking. The cart is embedded via an iframe, so that array lives on the iframe's
same-origin `contentWindow`.

Gem-in-Eye uses the same 128 bytes with no board in them. When the player's knight (an
"agent", in the game's fiction) buys an upgrade, the cart publishes the agent's record
(kills and deaths, which the game calls *pruned* and *rollbacks*, plus uptime, depth,
tokens, upgrade tiers, and the item and its list price) and gets back a verdict, a price
and a page of speech. It is the one cart where text crosses the
bridge, and only into the cart. The server cleans the speech and pages it to the cart's own
word wrap, so one `/api/talk` call serves every page, and the panel shows exactly what the
cart printed.

Claude, the rival shopkeeper, sells skills the knight uses in the dungeon by holding the X
button (X on a keyboard), the one that swings his sword: held, it charges the skill, and let go,
fires it. His shop is scripted for now: it sends nothing over the bridge and
calls no model, so the panel shows nothing for it. Voicing him through `/api/talk` is planned.

The two functions are siblings rather than one with a branch: a speech has no legal move
and no right answer, which is everything `api/_games.ts` dispatches on. They share the
Gemini call, its retries, the origin check and the rate limiter (`api/_ask_gemini.ts`), so
both spend one quota under one set of rules.

Two processes with no shared clock, coordinating through 128 bytes, need a protocol —
[docs/gpio-protocol.md](docs/gpio-protocol.md) walks the whole handshake end to end: the
byte layout for each cart, why the move byte carries two different values in one exchange,
and the timeout budget that keeps the cart and the page from both giving up at once.

## Design decisions

**The LLM is the player, not a solver.** Tic-tac-toe is solved, so a minimax opponent
would be unbeatable and beside the point. The cart ships one anyway, but strictly as an
availability fallback: when Gemini is rate-limited, times out, or returns an illegal move,
the page hands control back and the cart plays its own minimax so the game never stalls.
The panel says so explicitly, so a fallback move is never passed off as the model's.

**Reliability came from restructuring the output, not from a longer prompt.** A
flash-class model would transcribe a line correctly and then miscount it — it once emitted
`[1,4,7]: 0,2,2` and still concluded no line had two 2s, missing the win. The fix was to
make each derivation an explicit output field (per-line `twos`/`ones`, then `winMove`,
`blockMove`, `legalCells`) so the model selects from a list it just wrote instead of
re-deriving in its head. Since JSON keys generate in order, that ordering is load-bearing:
`commentary` comes last, after `move`, so flavour text can never steer the game.

**Handing tic-tac-toe the facts made it play worse.** A perception layer that computed the
line facts in code was built, benchmarked and rejected. Generating the derivation buys the
model's *attention*, not its arithmetic: handed the same facts as a table, it skimmed them
and missed an immediate block. Connect Four ships a facts-based prompt because it won its
own A/B; tic-tac-toe does not because it lost. See
[`bench/results/README.md`](bench/results/README.md).

**Code supplies the facts; the model supplies the words.** In the board carts, code owns
the rules and the model picks the move. Gem-in-Eye makes the same split on a different
kind of task. The cart owns every number: the agent's record, the list price, and a price
band of half to full list. The band only discounts, because pressing buy agreed to list
price. The response schema makes a price outside it unrepresentable, and the Lua clamps
the quote to it anyway. Gemini gets the raw stats and owns what code can't produce: a
verdict on the agent, a price inside the band, and a line in character about *this*
agent's numbers. The prompt never says whether the agent is doing well; that judgement is
the model's, and it is what the panel shows. The board carts ask the model to count lines,
which code does better. The shop asks it for speech grounded in real state, which nothing
else in the stack can do. If the call fails, the cart charges list price and says its own
line, and the panel labels it as the cart's.

**Nothing the player types reaches a prompt.** The cart has no text entry, and everything
it sends is a number from a fixed range. `api/_talk_request.ts` rebuilds each request field
by field and rejects any record the cart could not have produced, such as a stash bigger
than its chest or a tier bought out of order. The one free text in the prompt is
gem-in-eye's memory: his last three speeches, which the page keeps in `localStorage` so he
doesn't repeat himself. A player can edit those, so they arrive untrusted: cleaned to the
cart's character set, capped in count and length, and quoted as data. That confines an edit
to the player's own session, but it can't tell a forged speech from a real one.

**Known limits.** Neither board cart sees two moves ahead. Tic-tac-toe's move priority
(win → block → center → corner) has no concept of forks, so a player who takes two
opposite corners can still win. Connect Four answers the equivalent position, one move
creating two winning threats, with the centre column **0 out of 9 times, across every
prompt variant tested**. Two carts, two prompt styles, the same blind spot, so it belongs
to the model rather than the prompt. Closing it means computing "this move creates two
threats" in code, which is a decision about how much the program plays, not a prompt to
tune.

Gemini's free-tier quota is per-project rather than per-key, so both endpoints share one
budget, limited two ways: per IP, and a global cap counted in *actual Gemini calls* rather
than requests. One request can retry several times, and `/api/talk` sends a second call
when the first is slow.

## Setup

Requires **Node 24.x**, the **Vercel CLI**, and a **Gemini API key** from
[Google AI Studio](https://aistudio.google.com) (free tier).

```sh
npm install
npm i -g vercel
vercel login
cp .env.example .env.local  # paste your GEMINI_API_KEY into it
```

Without a key, `api/move.ts` answers with the first empty cell, and `api/talk.ts` answers
with nothing, so the shop sells at list price in the cart's own words. That is enough to
exercise every loop, and obviously not the model.

## Commands

| Command | What it does |
|---|---|
| `vercel dev` | **Local dev — use this.** Serves the frontend *and* the `api/` functions on `localhost:3000`. The only local command where the AI works. |
| `npm run dev` | Frontend only. `/api/move` and `/api/talk` 404, so no AI — fine for pure UI work. |
| `npm test` | Unit suite (`node --test`), ~3s, needs nothing. `npm run test:watch` to watch. |
| `npm run test:playwright` | Browser suite across Chromium, WebKit, Firefox and mobile Safari. Boots Vite itself; no API key needed. |
| `npm run bench` | Prompt benchmark against the real model. **Spends Gemini quota.** |
| `node bench/talk.ts` | gem-in-eye's dialogue benchmark. Writes every speech to `bench/results/talk.md` for reading. `--dry` spends nothing. |
| `npm run build` | Production build → `dist/`. Vercel runs this on deploy. |
| `vercel` | One-off preview of the working tree, uncommitted files included. Production comes from pushing `main`, not `vercel --prod`. |

## Deploy

Deploys come from Git. Pushing `main` deploys production; every other branch gets a preview
at a stable `<project>-git-<branch>-<scope>.vercel.app` URL, linked from its pull request.

1. Import the repo in Vercel, or connect an existing project under Settings → Git. That
   installs the Vercel GitHub App — give it this repository only, not every repository.
2. Set these for **both Production and Preview** in Vercel → Settings → Environment
   Variables — previews call Gemini too, and `.env.local` is local-only and does not ship:
   - `GEMINI_API_KEY`
   - `KV_REST_API_URL` and `KV_REST_API_TOKEN` (from the Upstash/KV integration). Without
     them the rate limiter falls back to per-instance memory, which cannot enforce a
     global cap. Its keys carry no environment, so environments sharing one KV store share
     one daily Gemini cap.
3. Leave Deployment Protection on for previews and Git fork protection on. The repo is
   public and every preview build runs with the key: an open preview is a public copy of
   the game on your quota, and an unreviewed fork PR is a stranger's code holding the key.
   To let a tester in, send a share link for that deployment rather than lifting protection.
4. Smoke-test the live URL on desktop and mobile.

Only committed files ship, so a re-exported cart in `public/games/` goes out when it is
pushed. Don't mix in `vercel --prod`: production would flip between a hand-deployed working
tree and whatever `main` last built. `vercel rollback` undoes a bad production deploy, and a
deploy that fails where `npm run build` passes reproduces with `vercel build`, which compiles
`api/` the way the real deploy does.

## Project layout

```
api/move.ts               board carts' proxy — game-agnostic; per-cart bits live in _games.ts
api/talk.ts               gem-in-eye's voice: judges the agent, prices the sale, speaks
api/_talk_*.ts            his prompt, request checks, and paging speech to the cart's wrap
api/_ask_gemini.ts        the Gemini call both endpoints share: retries, quota, origin check
api/_games.ts             per-cart dispatch: board size, prompt, schema, legality, analysis
api/_ratelimit.ts         per-IP + global quota limiting, KV-backed, fails open
api/_types.ts             the /api/move and /api/talk wire contracts, shared with the client
carts/*.p8                PICO-8 sources; exported into public/games/
carts/gemini*.p8          Gem-in-Eye: the hub (both shops, GPIO) loads the dungeon; one export
public/games/*.{html,js}  exported carts; the iframe loads the .html
public/labels/*.png       each cart's label for the shelf, checked against the cart by a test
src/components/           the handheld, iframe embed, GPIO poll loops, cart shelf, move and
                          talk panels, theme control, About
src/lib/                  gpio.ts (byte protocol per cart), ai.ts + talk.ts (API clients),
                          gem-in-eye's memory in localStorage, carts.ts (each cart's name
                          and description), buttons.ts (the handheld's controls), crt.ts
                          (the CRT filter's shader), volume.ts (the volume slider's gain),
                          controller.ts (O and X on the phone's fullscreen controller),
                          site.ts (About's bio and links)
src/styles/               design tokens (PICO-8 palette, geometry, the handheld's colours),
                          breakpoints + global reset
tests/                    node:test suites — fast, no browser, no network
playwright/               browser suite — Chromium, WebKit, Firefox, mobile Safari
bench/                    prompt benchmarks against the real model + recorded results
scripts/                  headless cart re-export (bundles Gem-in-Eye's two carts), label tool,
                          cart budget against PICO-8's limits, favicon from gem-in-eye's head
LICENSE / NOTICE          MIT, plus the Lexaloffle carve-out for public/games/
```

> `vercel.json` holds a few security headers and nothing else. Its frame headers allow
> `'self'`, never `'none'`: the page iframes its own `/games/*.html`, and a stricter value
> blanks every cart. There's no script policy, since PICO-8's exports need inline scripts. It
> has no rewrites on purpose: a catch-all SPA rewrite breaks `vercel dev` by intercepting
> Vite's dev modules (`/src/main.tsx`, `/@vite/client`) and returning HTML for them. Only add
> a dev-safe rewrite if client-side routing is introduced.

## Roadmap

Gem-in-Eye is where the work is now. Nothing here has a date.

- **More conversation with the shopkeepers.** Gem-in-eye speaks only when you buy
  something, and Claude's lines are scripted. The plan is to experiment with talking to
  both more often, as far as a free-tier budget allows.
- **Sound effects and music.** The hub has its music; the dungeon has none yet, and neither
  cart has sound effects.

## License

[MIT](LICENSE), except `public/games/`. Those are PICO-8 export artifacts: each cart ships
~1.7 MB of PICO-8 web player runtime, © Lexaloffle Games LLP, redistributed under PICO-8's
terms for exported carts rather than relicensed. [NOTICE](NOTICE) lists the files.

The games themselves are not third-party content — the Lua in [carts/](carts/) is MIT like
the rest of the source. Only the player runtime that PICO-8's HTML export wraps around it
belongs to Lexaloffle.
