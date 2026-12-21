// Which model the game plays against, where it lives, and how it is asked to decode.
// Underscore-prefixed so Vercel treats it as a helper rather than a route.
//
// Constants only, and deliberately free of imports and side effects, because `bench/`
// imports it too. That is the whole reason it exists: the harness must measure the model
// and decoding settings production actually uses. A second copy of the model id in bench/
// would let the benchmark score a *different* model than the one serving moves, and
// nothing in the output would look wrong — the same silent-drift failure as the wire
// contract in _types.ts.

export const MODEL = 'gemini-3.5-flash-lite';

export const GEMINI_URL = `https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:generateContent`;

// No `temperature` in either config. Google's docs call it deprecated and ignored on 3.5
// Flash-Lite, a warning on the generations after it, and a 400 on some later one. Checked on
// 2026-12-19 through generateContent: five calls at 0 varied as much as five at 2. So a value
// here would be a setting the code says matters and the model never reads.

/** JSON out, not prose. */
export const GENERATION_CONFIG = { responseMimeType: 'application/json' };

/**
 * gem-in-eye's dialogue. The same contents as the move config, kept as its own name because
 * the talk tests and bench check that the control decodes with exactly this. The response
 * schema is added per request in _talk_prompt.ts, because the price enum depends on the list
 * price.
 */
export const TALK_CONFIG = { responseMimeType: 'application/json' };
