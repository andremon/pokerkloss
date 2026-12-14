// Lager fasit for Dart-porten fra JS-motoren (poker-core).
// Kjør fra D:\Fl\pokerkloss:  node packages\poker_motor\verktoy\lag_fasit.mjs
// Skriver packages/poker_motor/test/fasit/haender.json og vurderinger.json.

import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Hand } from '../../poker-core/src/hand.js';
import { makeRng } from '../../poker-core/src/bot.js';
import { evaluate } from '../../poker-core/src/evaluator.js';
import { freshDeck } from '../../poker-core/src/cards.js';

const her = dirname(fileURLToPath(import.meta.url));
const ut = join(her, '..', 'test', 'fasit');
mkdirSync(ut, { recursive: true });

const rng = makeRng(2026);
const ANTALL = Number(process.argv[2] ?? 400);
const haender = [];
for (let n = 0; n < ANTALL; n++) {
  const count = 2 + Math.floor(rng() * 8);
  const players = [];
  for (let i = 0; i < count; i++) players.push({ seat: i * 2 + 1, id: `p${i}`, stack: 1 + Math.floor(rng() * 3000) });
  const button = players[Math.floor(rng() * count)].seat;
  const ante = rng() < 0.3 ? 5 : 0;
  const seed = Array.from({ length: 64 }, () => '0123456789abcdef'[Math.floor(rng() * 16)]).join('');
  const h = new Hand({ players, buttonSeat: button, smallBlind: 10, bigBlind: 20, ante, seed });
  const deck = [...h.deck];
  h.start();
  const steg = [];
  let guard = 0;
  while (!h.complete) {
    if (++guard > 500) throw new Error('uendelig løkke');
    const seat = h.toActSeat;
    const l = h.legalActions(seat);
    const r = rng();
    let a;
    if (r < 0.12) a = { type: 'fold' };
    else if (r < 0.2) a = { type: 'timeout' };
    else if (r < 0.55) a = l.canCheck ? { type: 'check' } : { type: 'call' };
    else if (r < 0.9 && l.canRaise) {
      const to = l.minRaiseTo + Math.floor(rng() * (l.maxRaiseTo - l.minRaiseTo + 1));
      a = { type: rng() < 0.5 ? 'raise' : 'bet', amount: to };
    } else if (l.canRaise) a = { type: 'allin' };
    else a = { type: 'call' };
    steg.push({
      seat,
      street: h.street,
      legal: { toCall: l.toCall, canCheck: l.canCheck, canRaise: l.canRaise, minRaiseTo: l.minRaiseTo, maxRaiseTo: l.maxRaiseTo, raiseKind: l.raiseKind },
      action: a,
    });
    h.act(seat, a);
  }
  haender.push({
    players,
    button,
    ante,
    deck,
    steg,
    fasit: {
      showdown: h.result.showdown,
      board: h.result.board,
      stacks: h.result.stacks,
      payouts: h.result.payouts,
      pots: h.result.pots.map((p) => ({ amount: p.amount, eligible: p.eligible, winners: p.winners })),
      hands: h.result.hands.map((x) => ({ seat: x.seat, rank: x.rank, score: x.score })),
      actions: h.actions.map((x) => [x.seat, x.type, x.amount]),
    },
  });
}
writeFileSync(join(ut, 'haender.json'), JSON.stringify(haender));

const vurderinger = [];
for (let n = 0; n < 2000; n++) {
  const d = freshDeck();
  for (let i = 0; i < 7; i++) {
    const j = i + Math.floor(rng() * (d.length - i));
    [d[i], d[j]] = [d[j], d[i]];
  }
  const k = 5 + (n % 3);
  const kort = d.slice(0, k);
  const ev = evaluate(kort);
  vurderinger.push({ kort, score: ev.score, navn: ev.name });
}
writeFileSync(join(ut, 'vurderinger.json'), JSON.stringify(vurderinger));
console.log(`Skrev ${haender.length} hender og ${vurderinger.length} vurderinger til ${ut}`);
