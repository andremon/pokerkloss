import { test } from 'node:test';
import assert from 'node:assert/strict';
import WebSocket from 'ws';
import { loadConfig } from '../src/config.js';
import { createAuth } from '../src/auth.js';
import { createMembership } from '../src/membership.js';
import { createMemoryStore } from '../src/store/memory.js';
import { createPokerServer } from '../src/app.js';
import { lagStruktur, rensNavn } from '../src/venner.js';

const RASK = { turnMs: 4000, timebankMs: 0, botDelayMs: 0, sitOutActMs: 0, nextHandDelayMs: 0, handsPerLevel: 3 };

async function startServer(timing = RASK) {
  const config = loadConfig({ POKER_MM_TICK_MS: '1000', POKER_SCHEDULER_TICK_MS: '60000' });
  const poker = createPokerServer({
    config,
    store: createMemoryStore(),
    auth: createAuth(config),
    membership: createMembership(config),
    log: { error: () => {} },
    vennerValg: { timing },
  });
  await new Promise((r) => poker.server.listen(0, r));
  const port = poker.server.address().port;
  return { poker, port, base: `http://127.0.0.1:${port}` };
}

async function post(base, path, body) {
  const res = await fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  return { status: res.status, body: await res.json() };
}

async function koble(port, nokkel) {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/venn/ws?nokkel=${encodeURIComponent(nokkel)}`);
  const meldinger = [];
  const ventere = [];
  ws.on('message', (raw) => {
    const m = JSON.parse(raw.toString());
    meldinger.push(m);
    for (const w of [...ventere]) {
      if (w.pred(m)) {
        ventere.splice(ventere.indexOf(w), 1);
        w.resolve(m);
      }
    }
  });
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  return {
    ws,
    meldinger,
    send: (m) => ws.send(JSON.stringify(m)),
    /** Venter på en ny melding (eller en som alt har kommet, med fraStart). */
    vent(pred, { ms = 20_000, fraStart = false } = {}) {
      if (fraStart) {
        const hit = meldinger.find(pred);
        if (hit) return Promise.resolve(hit);
      }
      const kall = new Error('Tidsavbrudd');
      return new Promise((resolve, reject) => {
        const w = { pred, resolve };
        ventere.push(w);
        setTimeout(() => {
          const i = ventere.indexOf(w);
          if (i >= 0) {
            ventere.splice(i, 1);
            reject(kall);
          }
        }, ms).unref();
      });
    },
    sistTilstand: () => meldinger.findLast((m) => m.type === 'table.state')?.state,
    sistBord: () => meldinger.findLast((m) => m.type === 'bord')?.bord,
    lukk: () => ws.close(),
  };
}

/** Spiller av seg selv: sjekker eller syner alltid. */
function autospill(k) {
  let sist = '';
  k.ws.on('message', (raw) => {
    const m = JSON.parse(raw.toString());
    if (m.type !== 'table.state') return;
    const s = m.state;
    const h = s.hand;
    if (!h || h.complete || h.toActSeat == null || h.toActSeat !== s.mySeat || !h.legal) return;
    const nokkel = `${h.handId}-${h.street}-${h.currentBet}-${h.pot}`;
    if (nokkel === sist) return;
    sist = nokkel;
    k.send({ type: 'action', action: h.legal.canCheck ? { type: 'check' } : { type: 'call' } });
  });
}

test('blindstrukturen skaleres til startstakken, og navn sjekkes', () => {
  const s = lagStruktur(1000, 10);
  assert.equal(s.startingStack, 1000);
  assert.equal(s.levelMinutes, 10);
  for (const l of s.levels) {
    assert.ok(l.sb > 0 && l.sb <= l.bb, JSON.stringify(l));
    assert.equal(l.bb % 5, 0);
  }
  assert.equal(lagStruktur(1500, 5).levels[0].bb, 20);
  assert.equal(lagStruktur(3000, 5).levels[0].bb, 40);
  assert.equal(rensNavn('  Ola   Nordmann '), 'Ola Nordmann');
  assert.throws(() => rensNavn('x'));
  assert.throws(() => rensNavn('Ai-Bot Lur'));
});

test('vennebord: lag bord, bli med via lenke, spill til ferdig – ingen ser andres kort eller nøkler', async () => {
  const { poker, port, base } = await startServer();
  try {
    assert.equal((await post(base, '/venn/bord', { vertNavn: 'Anne' })).status, 400, 'krever 16+-bekreftelse');
    const laget = await post(base, '/venn/bord', { vertNavn: 'Anne', bordNavn: 'Fredagspoker', stakk: 1000, tempo: 'rask', alder16: true });
    assert.equal(laget.status, 201);
    const { kode } = laget.body;
    assert.match(kode, /^[A-Z]{4}$/);

    const info = await fetch(`${base}/venn/bord/${kode.toLowerCase()}`).then((r) => r.json());
    assert.equal(info.navn, 'Fredagspoker');
    assert.equal(info.status, 'lobby');
    assert.equal((await fetch(`${base}/venn/bord/QQQQ`)).status, 404);

    assert.equal((await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'Bjørn' })).status, 400, 'krever 16+');
    const bjorn = await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'Bjørn', alder16: true });
    assert.equal(bjorn.status, 201);
    assert.equal((await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'bjørn', alder16: true })).status, 409, 'navnet er tatt');
    const cecilie = await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'Cecilie', alder16: true });

    const nokler = [laget.body.nokkel, bjorn.body.nokkel, cecilie.body.nokkel];
    const [a, b, c] = await Promise.all(nokler.map((n) => koble(port, n)));
    const lobby = await a.vent((m) => m.type === 'bord' && m.bord.spillere.length === 3, { fraStart: true });
    assert.equal(lobby.bord.meg.vert, true);
    assert.equal(lobby.bord.innstillinger.stakk, 1000);

    // Bare verten styrer.
    b.send({ type: 'start', alder16: true });
    assert.match((await b.vent((m) => m.type === 'error')).message, /verten/i);
    a.send({ type: 'start' });
    assert.match((await a.vent((m) => m.type === 'error')).message, /16/);
    a.send({ type: 'leggTilBot' });
    await a.vent((m) => m.type === 'bord' && m.bord.spillere.length === 4);

    for (const k of [a, b, c]) autospill(k);
    a.send({ type: 'start', alder16: true });
    const tilstand = await b.vent((m) => m.type === 'table.state' && m.state.hand);
    assert.equal(tilstand.state.seats.filter(Boolean).length, 4);
    assert.equal(tilstand.state.seats.find(Boolean).stack <= 1000, true);
    const mine = tilstand.state.hand.players.find((p) => p.seat === tilstand.state.mySeat);
    assert.equal(mine.cards.length, 2);
    assert.ok(!mine.cards.includes('??'));
    assert.ok(tilstand.state.hand.players.filter((p) => p.seat !== tilstand.state.mySeat).every((p) => p.cards.every((x) => x === '??')));

    const ferdig = await a.vent((m) => m.type === 'bord' && m.bord.status === 'ferdig', { ms: 120_000 });
    assert.equal(ferdig.bord.resultat.length, 4);
    const plasser = ferdig.bord.resultat.map((r) => r.plass);
    assert.equal(plasser[0], 1);
    assert.deepEqual([...plasser].sort((x, y) => x - y), plasser, 'sortert etter plass (likt ved samme stakk er lov)');

    // Ingen fikk andres hemmelige nøkkel, og private kort gikk bare til eieren.
    for (const [i, k] of [a, b, c].entries()) {
      const alt = JSON.stringify(k.meldinger);
      nokler.forEach((n, j) => {
        if (i !== j) assert.ok(!alt.includes(n), 'nøkkelen lekket');
      });
      const seter = new Set(k.meldinger.filter((m) => m.type === 'table.state' && m.state.mySeat != null).map((m) => m.state.mySeat));
      const priv = k.meldinger.filter((m) => m.type === 'events').flatMap((m) => m.events).filter((e) => e.type === 'cards.private');
      assert.ok(priv.length > 0);
      assert.ok(priv.every((e) => seter.has(e.seat)));
    }

    // Ny runde: alle er med igjen.
    b.send({ type: 'nyRunde' });
    await b.vent((m) => m.type === 'error');
    a.send({ type: 'nyRunde' });
    const ny = await a.vent((m) => m.type === 'bord' && m.bord.status === 'lobby');
    assert.equal(ny.bord.runde, 2);
    assert.equal(ny.bord.spillere.length, 4);
    for (const k of [a, b, c]) k.lukk();
  } finally {
    await poker.close();
  }
});

test('vennebord: tilskuer etter start, frakoblet spiller får tenketiden, verten kan avslutte', async () => {
  const { poker, port, base } = await startServer({ ...RASK, turnMs: 1500, sitOutActMs: 300, handsPerLevel: 50 });
  try {
    const laget = await post(base, '/venn/bord', { vertNavn: 'Vert', alder16: true });
    const { kode } = laget.body;
    const gjest = await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'Gjest', alder16: true });
    const v = await koble(port, laget.body.nokkel);
    const g = await koble(port, gjest.body.nokkel);
    await v.vent((m) => m.type === 'bord' && m.bord.spillere.length === 2, { fraStart: true });
    v.send({ type: 'start', alder16: true });
    const s0 = await g.vent((m) => m.type === 'table.state' && m.state.hand && !m.state.hand.complete);

    // Den som har tur, kobler fra: hånden venter (ingen umiddelbar autohandling), frist er satt.
    const tur = s0.state.hand.toActSeat;
    const [paaTur, annen] = s0.state.mySeat === tur ? [g, v] : [v, g];
    const tilstandFor = annen.sistTilstand();
    assert.ok(tilstandFor.frist > tilstandFor.naa, 'fristen vises for alle');
    paaTur.lukk();
    await new Promise((r) => setTimeout(r, 400));
    assert.equal(annen.sistTilstand().hand.toActSeat, tur, 'frakoblet spiller fikk tenke videre');
    // Når fristen går ut, handles det for hen (sjekk/kast) og hen blir satt over.
    await annen.vent((m) => m.type === 'table.state' && m.state.seats.some((x) => x?.sittingOut), { ms: 5000 });

    // Kobler til igjen (samme nøkkel) – plassen er der fortsatt.
    const tilbake = await koble(port, paaTur === v ? laget.body.nokkel : gjest.body.nokkel);
    const igjen = await tilbake.vent((m) => m.type === 'table.state', { fraStart: true });
    assert.equal(igjen.state.mySeat, tur);
    const vert = paaTur === v ? tilbake : v;

    // Tilskuer kommer midt i spillet.
    const sen = await post(base, `/venn/bord/${kode}/bli-med`, { navn: 'Sen', alder16: true });
    assert.equal(sen.body.iGang, true);
    const t = await koble(port, sen.body.nokkel);
    const ts = await t.vent((m) => m.type === 'table.state', { fraStart: true });
    assert.equal(ts.state.mySeat, null);
    assert.ok((ts.state.hand?.players ?? []).every((p) => p.cards.every((x) => x === '??')));
    const tb = await t.vent((m) => m.type === 'bord', { fraStart: true });
    assert.equal(tb.bord.spillere.find((s) => s.navn === 'Sen').venter, true);

    // Verten avslutter: plassering etter stakk.
    vert.send({ type: 'avslutt' });
    const ferdig = await t.vent((m) => m.type === 'bord' && m.bord.status === 'ferdig');
    assert.equal(ferdig.bord.resultat.length, 2);
    assert.equal(ferdig.bord.resultat[0].plass, 1);
    assert.ok(ferdig.bord.resultat[0].stakk >= ferdig.bord.resultat[1].stakk);

    // Ny runde: den sene er med.
    vert.send({ type: 'nyRunde' });
    const ny = await t.vent((m) => m.type === 'bord' && m.bord.status === 'lobby');
    assert.equal(ny.bord.spillere.find((s) => s.navn === 'Sen').venter, false);

    // Ukjent nøkkel avvises.
    const feil = await koble(port, 'finnes-ikke');
    await feil.vent((m) => m.type === 'ukjent', { fraStart: true });
    for (const k of [v, g, tilbake, t]) k.lukk();
  } finally {
    await poker.close();
  }
});
