// Vennebord: privat pokerbord for venner og familie, bare med telefonen.
//
// Ingen innlogging, ingen SMS, ingen rating og ingen lagring. Verten lager et bord og får en lenke
// (/v/KODE). De som har lenken skriver et kallenavn og er med. Serveren er banken: kortene stokkes og
// deles her, og hver telefon får bare se sine egne kort.
//
// Hver deltaker har to id-er:
//   - en hemmelig nøkkel (bare på egen telefon, i localStorage) som brukes for å koble til
//   - en offentlig id («p3», «bot:2») som de andre ser og som TournamentRunner bruker
// Den hemmelige nøkkelen sendes aldri til andre.
//
// Spillet går gjennom den vanlige TournamentRunner (ett bord, 2–10 spillere) med et lager som ikke
// lagrer noe. Bordet slettes etter en tid uten aktivitet.

import { randomBytes, randomInt } from 'node:crypto';
import { STRUCTURES, PokerError, evaluate } from '@arena/poker-core';
import { TournamentRunner } from './tournamentRunner.js';

const KODE_TEGN = 'ABCDEFGHJKLMNPQRSTUVWXYZ'; // uten I og O
const BOTNAVN = ['Ai-Bot Ask', 'Ai-Bot Bjørk', 'Ai-Bot Eik', 'Ai-Bot Furu', 'Ai-Bot Gran', 'Ai-Bot Hegg', 'Ai-Bot Lind', 'Ai-Bot Osp', 'Ai-Bot Rogn'];
export const MAKS_SPILLERE = 10;

/** Valgene verten har. Tempo = minutter per blindnivå. */
export const VALG = {
  stakk: [1000, 1500, 3000],
  tempo: { rask: 5, vanlig: 10, rolig: 15 },
  tenketid: [20, 30, 60],
};

/** Lager som ikke lagrer noe – vennebord etterlater seg ingenting. */
const ingenLagring = {
  kind: 'ingen',
  createTournament: async () => {},
  saveHand: async () => {},
  finishTournament: async () => {},
  getRatings: async () => new Map(),
};

const httpFeil = (status, code, message) => Object.assign(new Error(message), { status, code });

export function rensNavn(navn) {
  const n = String(navn ?? '').trim().replace(/\s+/g, ' ');
  if (!/^[\p{L}\p{N} ._'-]{2,16}$/u.test(n)) throw httpFeil(400, 'navn', 'Navnet må være 2–16 tegn: bokstaver, tall og mellomrom.');
  if (/^ai-bot/i.test(n)) throw httpFeil(400, 'navn', 'Det navnet er reservert for datamaskinspillerne.');
  return n;
}

const PENE = [10, 20, 30, 40, 50, 60, 80, 100, 120, 150, 200, 250, 300, 400, 500, 600, 800, 1000, 1200, 1500, 2000, 2500, 3000, 4000, 5000, 6000, 8000, 10000];
const naermestPen = (v) => PENE.reduce((best, x) => (Math.abs(x - v) < Math.abs(best - v) ? x : best), PENE[0]);
const rund5 = (v) => Math.round(v / 5) * 5;

/** Blindstruktur for et vennebord: nivåene fra SNG-strukturen, skalert til startstakken og rundet til pene tall. */
export function lagStruktur(stakk, minutter) {
  const faktor = stakk / STRUCTURES.sng.startingStack;
  let forrige = 0;
  const levels = STRUCTURES.sng.levels.map((l) => {
    let bb = naermestPen(l.bb * faktor);
    if (bb <= forrige) bb = PENE.find((x) => x > forrige) ?? forrige * 2;
    forrige = bb;
    const sb = Math.max(5, rund5(bb / 2));
    const ante = l.ante ? Math.min(sb, Math.max(5, rund5(l.ante * faktor))) : 0;
    return { sb, bb, ante };
  });
  return { name: `Vennebord (${minutter} min)`, startingStack: stakk, levelMinutes: minutter, levels };
}

/**
 * @param {object} o
 * @param {object} [o.timing]  Overstyrer tidene (tester).
 * @param {() => number} [o.now]
 * @param {object} [o.log]
 */
export function createVenner({ timing = {}, now = () => Date.now(), log = console, maksBord = 500, levetidMs = 3 * 3600_000 } = {}) {
  const bordene = new Map(); // kode -> bord
  const nokler = new Map(); // hemmelig nøkkel -> { kode, pid }
  const opprettet = new Map(); // ip -> [tidspunkt] (enkel bremse mot misbruk)

  function nyKode() {
    for (let forsok = 0; forsok < 50; forsok++) {
      let k = '';
      for (let i = 0; i < 4; i++) k += KODE_TEGN[randomInt(KODE_TEGN.length)];
      if (!bordene.has(k)) return k;
    }
    throw httpFeil(503, 'full', 'Fant ingen ledig bordkode. Prøv igjen.');
  }

  const nyNokkel = () => randomBytes(18).toString('base64url');

  function bremse(ip) {
    const t = now();
    const liste = (opprettet.get(ip) ?? []).filter((x) => t - x < 3600_000);
    if (liste.length >= 30) throw httpFeil(429, 'bremse', 'Du har laget mange bord den siste timen. Vent litt.');
    liste.push(t);
    opprettet.set(ip, liste);
  }

  function hent(kode) {
    const b = bordene.get(String(kode ?? '').toUpperCase());
    if (!b) throw httpFeil(404, 'ukjent', 'Fant ikke bordet. Sjekk lenken, eller be verten lage et nytt.');
    return b;
  }

  function leggTil(b, { navn, bot = false }) {
    if (b.spillere.size >= MAKS_SPILLERE) throw httpFeil(409, 'fullt', `Bordet er fullt (${MAKS_SPILLERE}).`);
    if (!bot && [...b.spillere.values()].some((s) => s.navn.toLowerCase() === navn.toLowerCase())) {
      throw httpFeil(409, 'navn', 'Det navnet er tatt ved dette bordet.');
    }
    const nr = b.nesteNr++;
    const pid = bot ? `bot:${nr}` : `p${nr}`;
    const s = { pid, nr, navn, bot, nokkel: bot ? null : nyNokkel(), medFraRunde: b.status === 'spill' ? b.runde + 1 : b.runde };
    b.spillere.set(pid, s);
    if (s.nokkel) nokler.set(s.nokkel, { kode: b.kode, pid });
    return s;
  }

  // ---------- REST-delen (kalles fra app.js) ----------

  function lagBord({ vertNavn, bordNavn, stakk, tempo, tenketid, alder16 }, ip) {
    if (alder16 !== true) throw httpFeil(400, 'alder', 'Poker er for 16 år og eldre. Bekreft at alle som skal spille, er 16 eller eldre.');
    if (bordene.size >= maksBord) throw httpFeil(503, 'full', 'Det er mange bord i gang akkurat nå. Prøv igjen litt senere.');
    bremse(ip ?? '?');
    const navn = rensNavn(vertNavn);
    const b = {
      kode: nyKode(),
      navn: String(bordNavn ?? '').trim().slice(0, 40) || `${navn} sitt bord`,
      status: 'lobby', // lobby | spill | ferdig
      runde: 1,
      nesteNr: 1,
      vert: null,
      spillere: new Map(),
      innstillinger: {
        stakk: VALG.stakk.includes(Number(stakk)) ? Number(stakk) : 1500,
        tempo: VALG.tempo[tempo] ? tempo : 'vanlig',
        tenketid: VALG.tenketid.includes(Number(tenketid)) ? Number(tenketid) : 30,
      },
      runner: null,
      resultat: null,
      sockets: new Map(), // pid -> Set<ws>
      sist: now(),
    };
    const vert = leggTil(b, { navn });
    b.vert = vert.pid;
    bordene.set(b.kode, b);
    return { kode: b.kode, nokkel: vert.nokkel };
  }

  function bliMed(kode, { navn, alder16 }) {
    const b = hent(kode);
    if (alder16 !== true) throw httpFeil(400, 'alder', 'Poker er for 16 år og eldre.');
    const s = leggTil(b, { navn: rensNavn(navn) });
    b.sist = now();
    sendLobby(b);
    return { kode: b.kode, nokkel: s.nokkel, iGang: b.status === 'spill' };
  }

  function info(kode) {
    const b = hent(kode);
    return { kode: b.kode, navn: b.navn, status: b.status, antall: b.spillere.size, fullt: b.spillere.size >= MAKS_SPILLERE };
  }

  // ---------- visning ----------

  function offentligSpiller(b, s) {
    return {
      nr: s.nr,
      navn: s.navn,
      bot: s.bot,
      vert: s.pid === b.vert,
      tilkoblet: s.bot || (b.sockets.get(s.pid)?.size ?? 0) > 0,
      venter: !s.bot && s.medFraRunde > b.runde,
    };
  }

  function lobbyFor(b, pid) {
    const meg = b.spillere.get(pid);
    return {
      type: 'bord',
      bord: {
        kode: b.kode,
        navn: b.navn,
        status: b.status,
        runde: b.runde,
        innstillinger: { ...b.innstillinger, minutter: VALG.tempo[b.innstillinger.tempo] },
        valg: { stakk: VALG.stakk, tempo: Object.keys(VALG.tempo), tenketid: VALG.tenketid },
        maks: MAKS_SPILLERE,
        spillere: [...b.spillere.values()].map((s) => offentligSpiller(b, s)),
        meg: meg ? { nr: meg.nr, navn: meg.navn, vert: pid === b.vert, iSpillet: !!b.runner?.hasPlayer(pid) } : null,
        resultat: b.resultat,
        avsluttetTidlig: !!b.avsluttetTidlig,
      },
    };
  }

  /** Bordtilstanden for én spiller, med frist for den som har tur og navnet på egen hånd. */
  function tilstandFor(b, pid) {
    const r = b.runner;
    if (!r) return null;
    const iSpillet = r.hasPlayer(pid);
    let state = iSpillet ? r.stateFor(pid) : null;
    if (!state || state.tableId == null) {
      // Tilskuer (kom etter start) eller ute av spillet: ser bordet, men ingen hullkort.
      const table = r.mtt.tables.get('T1');
      state = {
        tournamentId: r.id,
        name: r.name,
        status: r.status,
        tableId: 'T1',
        level: r.mtt.startedAt != null ? r.mtt.currentLevel(table) : null,
        mySeat: null,
        myPlace: state?.myPlace ?? null,
        seats: table
          ? r.mtt.seatsOf('T1').map((x) =>
              x == null ? null : { ...x, userId: x.id, bot: r.meta.get(x.id).bot, sittingOut: r.meta.get(x.id).sittingOut, connected: r.meta.get(x.id).connected },
            )
          : [],
        hand: table?.hand ? table.hand.viewFor(null) : null,
        results: r.finalResults,
      };
    }
    const table = r.mtt.tables.get(state.tableId ?? 'T1');
    const hand = table?.hand;
    let frist = null;
    if (hand && !hand.complete) {
      const seat = hand.toActSeat;
      const uid = table.seats[seat] ?? hand.players.find((p) => p.seat === seat)?.id;
      const m = r.meta.get(uid);
      const start = r.turnStartedAt.get(table.id);
      if (m && !m.bot && !m.sittingOut && start != null) frist = start + r.timing.turnMs + m.timebankMs;
    }
    let minHand = null;
    const mine = hand?.players.find((p) => p.id === pid);
    if (mine && !mine.folded && hand.board.length >= 3) minHand = evaluate([...mine.holeCards, ...hand.board]).name;
    // Nivå: tid til neste blindnivå.
    let nesteNivaa = null;
    if (r.mtt.startedAt != null && state.level && state.level.index < r.structure.levels.length - 1) {
      nesteNivaa = { ...r.structure.levels[state.level.index + 1], om: r.mtt.startedAt + (state.level.index + 1) * r.structure.levelMinutes * 60_000 - now() };
    }
    const meta = iSpillet ? r.meta.get(pid) : null;
    // Ikke send offentlige id-er som ikke trengs, men de er ikke hemmelige.
    return { ...state, frist, naa: now(), minHand, nesteNivaa, satOver: !!meta?.sittingOut };
  }

  function sendTil(b, pid, msg) {
    for (const ws of b.sockets.get(pid) ?? []) ws.sendJson(msg);
  }

  function sendLobby(b) {
    for (const pid of b.sockets.keys()) sendTil(b, pid, lobbyFor(b, pid));
  }

  /** Etter hver endring ved bordet: alle får ny tilstand (spillere og tilskuere). */
  function sendTilstand(b) {
    for (const pid of b.sockets.keys()) {
      const state = tilstandFor(b, pid);
      if (state) sendTil(b, pid, { type: 'table.state', state });
    }
  }

  // ---------- spillet ----------

  function start(b, pid, { alder16 } = {}) {
    if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan starte.');
    if (b.status === 'spill') throw new PokerError('state', 'Spillet er allerede i gang.');
    if (alder16 !== true) throw new PokerError('alder', 'Bekreft at alle som spiller, er 16 år eller eldre.');
    const deltakere = [...b.spillere.values()];
    if (deltakere.length < 2) throw new PokerError('players', 'Det trengs minst to spillere. Del lenken, eller legg til en datamaskinspiller.');
    if (deltakere.every((s) => s.bot)) throw new PokerError('players', 'Minst ett menneske må være med.');
    for (const s of deltakere) s.medFraRunde = Math.min(s.medFraRunde, b.runde);
    // Tilfeldig seteplassering.
    const stokket = [...deltakere];
    for (let i = stokket.length - 1; i > 0; i--) {
      const j = randomInt(i + 1);
      [stokket[i], stokket[j]] = [stokket[j], stokket[i]];
    }
    const t = b.innstillinger;
    const runner = new TournamentRunner({
      id: `venn-${b.kode}-${b.runde}`,
      name: b.navn,
      format: 'venn',
      rated: false,
      players: stokket.map((s) => ({ userId: s.pid, name: s.navn, bot: s.bot })),
      store: ingenLagring,
      timing: {
        turnMs: t.tenketid * 1000,
        timebankMs: 30_000,
        botDelayMs: 1300,
        sitOutActMs: 1500,
        nextHandDelayMs: 6000,
        ...timing,
      },
      structure: lagStruktur(t.stakk, VALG.tempo[t.tempo]),
      maxSeats: MAKS_SPILLERE,
      handsPerLevel: timing.handsPerLevel,
      waitForDisconnected: true,
      now,
    });
    runner.on('error', (e) => log.error?.(`[vennebord ${b.kode}]`, e));
    // Tilskuere og de som er ute får ikke hendelser fra runneren – de får ny tilstand her.
    runner.on('events', () => {
      for (const [spid, set] of b.sockets) {
        if (runner.hasPlayer(spid) && runner.mtt.tableOf(spid) != null) continue;
        const state = tilstandFor(b, spid);
        for (const ws of set) ws.sendJson({ type: 'table.state', state });
      }
    });
    // Ny tur: alle får fristen til den som skal handle.
    runner.on('turn', () => sendTilstand(b));
    runner.on('finished', (res) => {
      b.status = 'ferdig';
      b.resultat = res.map((x) => ({ plass: x.place, navn: x.name, nr: b.spillere.get(x.userId)?.nr ?? null, stakk: runner.mtt.players.get(x.userId)?.stack ?? 0 }));
      sendLobby(b);
    });
    b.runner = runner;
    b.status = 'spill';
    b.resultat = null;
    b.avsluttetTidlig = false;
    // Hver telefon som er koblet til, abonnerer på bordet.
    for (const [spid, set] of b.sockets) for (const ws of set) abonner(b, spid, ws);
    sendLobby(b);
    runner.start();
  }

  /** Kobler en websocket til runneren. Etter hver melding fra bordet sendes en fersk tilstand. */
  function abonner(b, pid, ws) {
    const r = b.runner;
    if (!r || ws.venn.runner === r) return;
    ws.venn.runner = r;
    if (!r.hasPlayer(pid)) {
      ws.venn.send = null;
      const state = tilstandFor(b, pid);
      if (state) ws.sendJson({ type: 'table.state', state });
      return;
    }
    const send = (msg) => {
      if (msg.type === 'table.state') return ws.sendJson({ type: 'table.state', state: tilstandFor(b, pid) });
      ws.sendJson(msg);
      if (msg.type === 'events' || msg.type === 'sitout' || msg.type === 'eliminated') ws.sendJson({ type: 'table.state', state: tilstandFor(b, pid) });
    };
    ws.venn.send = send;
    r.subscribe(pid, send);
  }

  function avslutt(b, pid) {
    if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan avslutte.');
    const r = b.runner;
    if (!r || b.status !== 'spill') throw new PokerError('state', 'Ingen spill å avslutte.');
    r.stop();
    // Plassering: de som er ute har plass fra før; resten rangeres etter stakk nå.
    const alle = [...r.mtt.players.values()];
    const igjen = alle.filter((p) => !r.mtt.placements.has(p.id)).sort((a, x) => x.stack - a.stack);
    const res = igjen.map((p, i) => ({ plass: i + 1, navn: p.name, nr: b.spillere.get(p.id)?.nr ?? null, stakk: p.stack }));
    for (const p of alle.filter((x) => r.mtt.placements.has(x.id))) {
      res.push({ plass: r.mtt.placements.get(p.id), navn: p.name, nr: b.spillere.get(p.id)?.nr ?? null, stakk: 0 });
    }
    res.sort((a, x) => a.plass - x.plass);
    b.resultat = res;
    b.status = 'ferdig';
    b.avsluttetTidlig = true;
    sendLobby(b);
  }

  function nyRunde(b, pid) {
    if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan starte en ny runde.');
    if (b.status !== 'ferdig') throw new PokerError('state', 'Runden er ikke ferdig.');
    b.runner?.stop();
    b.runner = null;
    b.runde += 1;
    b.status = 'lobby';
    for (const set of b.sockets.values()) {
      for (const ws of set) {
        ws.venn.runner = null;
        ws.venn.send = null;
      }
    }
    sendLobby(b);
  }

  function fjern(b, pid, nr) {
    if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan fjerne spillere.');
    if (b.status === 'spill') throw new PokerError('state', 'Vent til runden er ferdig.');
    const s = [...b.spillere.values()].find((x) => x.nr === Number(nr));
    if (!s) throw new PokerError('nr', 'Fant ikke spilleren.');
    if (s.pid === b.vert) throw new PokerError('vert', 'Verten kan ikke fjerne seg selv.');
    b.spillere.delete(s.pid);
    if (s.nokkel) nokler.delete(s.nokkel);
    for (const ws of b.sockets.get(s.pid) ?? []) {
      ws.sendJson({ type: 'fjernet', message: 'Verten tok deg ut av bordet.' });
      ws.close();
    }
    b.sockets.delete(s.pid);
    sendLobby(b);
  }

  // ---------- websocket ----------

  /** Gir { bord, pid } for en gyldig nøkkel, ellers null. */
  function finnNokkel(nokkel) {
    const n = nokler.get(String(nokkel ?? ''));
    if (!n) return null;
    const b = bordene.get(n.kode);
    if (!b || !b.spillere.has(n.pid)) return null;
    return { b, pid: n.pid };
  }

  function koble(ws, nokkel) {
    const funnet = finnNokkel(nokkel);
    if (!funnet) {
      ws.sendJson({ type: 'ukjent', message: 'Fant ikke plassen din ved bordet. Bli med på nytt fra lenken.' });
      ws.close();
      return;
    }
    const { b, pid } = funnet;
    ws.venn = { kode: b.kode, pid, runner: null, send: null };
    if (!b.sockets.has(pid)) b.sockets.set(pid, new Set());
    b.sockets.get(pid).add(ws);
    b.sist = now();
    sendLobby(b);
    if (b.runner) abonner(b, pid, ws);

    ws.on('message', (raw) => {
      let msg;
      try {
        msg = JSON.parse(raw.toString());
      } catch {
        return ws.sendJson({ type: 'error', message: 'Ugyldig melding' });
      }
      try {
        b.sist = now();
        if (!b.spillere.has(pid)) throw new PokerError('ute', 'Du er ikke med ved bordet lenger.');
        switch (msg.type) {
          case 'ping':
            return ws.sendJson({ type: 'pong', t: msg.t ?? null, naa: now() });
          case 'action':
            if (!b.runner || b.status !== 'spill') throw new PokerError('state', 'Ingen hånd pågår.');
            b.runner.handleAction(pid, msg.action);
            return;
          case 'sitout':
          case 'sitin':
            if (!b.runner || !b.runner.hasPlayer(pid)) throw new PokerError('state', 'Du er ikke med i spillet.');
            b.runner.setSittingOut(pid, msg.type === 'sitout');
            return sendTilstand(b);
          case 'start':
            return start(b, pid, msg);
          case 'leggTilBot': {
            if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan legge til datamaskinspillere.');
            if (b.status === 'spill') throw new PokerError('state', 'Vent til runden er ferdig.');
            const brukt = new Set([...b.spillere.values()].map((s) => s.navn));
            leggTil(b, { navn: BOTNAVN.find((n) => !brukt.has(n)) ?? `Ai-Bot ${b.nesteNr}`, bot: true });
            return sendLobby(b);
          }
          case 'fjern':
            return fjern(b, pid, msg.nr);
          case 'innstillinger': {
            if (pid !== b.vert) throw new PokerError('vert', 'Bare verten kan endre innstillingene.');
            if (b.status === 'spill') throw new PokerError('state', 'Vent til runden er ferdig.');
            const t = b.innstillinger;
            if (VALG.stakk.includes(Number(msg.stakk))) t.stakk = Number(msg.stakk);
            if (VALG.tempo[msg.tempo]) t.tempo = msg.tempo;
            if (VALG.tenketid.includes(Number(msg.tenketid))) t.tenketid = Number(msg.tenketid);
            return sendLobby(b);
          }
          case 'avslutt':
            return avslutt(b, pid);
          case 'nyRunde':
            return nyRunde(b, pid);
          case 'forlat': {
            if (b.status === 'spill' && b.runner?.hasPlayer(pid)) {
              // Midt i spillet: sitt over resten (stakken blåses ned), men behold plassen.
              b.runner.setSittingOut(pid, true);
              return sendTilstand(b);
            }
            if (pid === b.vert) throw new PokerError('vert', 'Verten kan ikke forlate bordet.');
            const s = b.spillere.get(pid);
            b.spillere.delete(pid);
            if (s?.nokkel) nokler.delete(s.nokkel);
            ws.sendJson({ type: 'fjernet', message: 'Du har forlatt bordet.' });
            for (const w of b.sockets.get(pid) ?? []) w.close();
            b.sockets.delete(pid);
            return sendLobby(b);
          }
          default:
            throw new PokerError('type', `Ukjent meldingstype: ${msg.type}`);
        }
      } catch (e) {
        ws.sendJson({ type: 'error', code: e.code ?? 'error', message: e.message, ref: msg?.type });
      }
    });

    ws.on('close', () => {
      const set = b.sockets.get(pid);
      set?.delete(ws);
      if (set && set.size === 0) b.sockets.delete(pid);
      if (ws.venn.send && b.runner) b.runner.unsubscribe(pid, ws.venn.send);
      if (bordene.get(b.kode) === b) sendLobby(b);
    });
  }

  // ---------- rydding ----------

  function rydd() {
    const t = now();
    for (const [kode, b] of bordene) {
      const tomt = b.sockets.size === 0;
      if (t - b.sist > levetidMs || (tomt && t - b.sist > 30 * 60_000)) {
        b.runner?.stop();
        for (const s of b.spillere.values()) if (s.nokkel) nokler.delete(s.nokkel);
        bordene.delete(kode);
      }
    }
  }
  const ryddTimer = setInterval(rydd, 60_000);
  ryddTimer.unref?.();

  return {
    bordene,
    lagBord,
    bliMed,
    info,
    koble,
    rydd,
    close() {
      clearInterval(ryddTimer);
      for (const b of bordene.values()) b.runner?.stop();
    },
  };
}
