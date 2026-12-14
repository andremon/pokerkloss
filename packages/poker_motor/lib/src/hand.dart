// Tilstandsmaskin for én hånd Texas Hold'em (no-limit).
//
// Port av poker-core/src/hand.js. Ren logikk: ingen nettverk, ingen klokke, ingen database.
// Appen kaller start() og act(), bruker hendelsene som returneres, og bruker viewFor(seat)
// for å bygge det hver enkelt spiller får se.
//
// Forskjell fra JS: stokkingen er vanlig Fisher-Yates med Random.secure() (eller en Random du
// sender inn), ikke commit–reveal med seed/seedHash. Det trengs ikke når nettbrettet selv er
// banken og det bare spilles om poeng.

import 'dart:math';

import 'cards.dart';
import 'evaluator.dart';
import 'pots.dart';

const List<String> streets = ['preflop', 'flop', 'turn', 'river'];
const List<String> actionTypes = ['fold', 'check', 'call', 'bet', 'raise', 'allin'];

class PokerError implements Exception {
  PokerError(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// En spiller som er med i hånden.
class HandSeat {
  const HandSeat({required this.seat, required this.id, required this.stack});
  final int seat;
  final String id;
  final int stack;
}

/// En handling. [amount] = totalt beløp denne gaten («høyn til») for bet/raise.
class PokerAction {
  const PokerAction(this.type, [this.amount]);
  final String type;
  final int? amount;
}

class HandPlayer {
  HandPlayer(this.seat, this.id, this.stack) : startStack = stack;
  final int seat;
  final String id;
  final int startStack;
  int stack;
  int bet = 0;
  int committed = 0;
  bool folded = false;
  bool allIn = false;
  bool hasActed = false;
  final List<String> holeCards = [];
}

class LegalActions {
  const LegalActions({
    required this.seat,
    required this.canCheck,
    required this.toCall,
    required this.canRaise,
    required this.raiseKind,
    required this.minRaiseTo,
    required this.maxRaiseTo,
  });
  final int seat;
  final bool canFold = true;
  final bool canCheck;
  final int toCall;
  final bool canRaise;

  /// 'bet' når ingen har satset på gaten ennå, ellers 'raise'.
  final String raiseKind;
  final int? minRaiseTo;
  final int? maxRaiseTo;

  Map<String, dynamic> toJson() => {
        'seat': seat,
        'canFold': canFold,
        'canCheck': canCheck,
        'toCall': toCall,
        'canRaise': canRaise,
        'raiseKind': raiseKind,
        'minRaiseTo': minRaiseTo,
        'maxRaiseTo': maxRaiseTo,
      };
}

class ShowdownHand {
  const ShowdownHand({required this.seat, required this.cards, required this.best, required this.rank, required this.score});
  final int seat;
  final List<String> cards;
  final List<String> best;

  /// Norsk navn, f.eks. «Hus».
  final String rank;
  final int score;

  Map<String, dynamic> toJson() => {'seat': seat, 'cards': cards, 'best': best, 'rank': rank, 'score': score};
}

class HandResult {
  const HandResult({
    required this.showdown,
    required this.board,
    required this.hands,
    required this.pots,
    required this.payouts,
    required this.stacks,
    required this.startStacks,
  });
  final bool showdown;
  final List<String> board;
  final List<ShowdownHand> hands;
  final List<PotResult> pots;
  final Map<int, int> payouts;
  final Map<int, int> stacks;
  final Map<int, int> startStacks;
}

class Hand {
  Hand({
    required List<HandSeat> players,
    required int buttonSeat,
    required this.smallBlind,
    required this.bigBlind,
    this.ante = 0,
    this.handId,
    List<String>? deck,
    Random? rng,
  }) {
    if (players.length < 2) throw PokerError('players', 'Minst to spillere kreves');
    if (!(bigBlind > 0) || !(smallBlind > 0) || smallBlind > bigBlind) throw PokerError('blinds', 'Ugyldige blinds');
    final seats = <int>{};
    for (final p in players) {
      if (!(p.stack > 0)) throw PokerError('stack', 'Sete ${p.seat} har ingen sjetonger');
      if (!seats.add(p.seat)) throw PokerError('seat', 'Sete ${p.seat} er brukt to ganger');
    }
    this.players = [for (final p in players) HandPlayer(p.seat, p.id, p.stack)];
    buttonIndex = this.players.indexWhere((p) => p.seat == buttonSeat);
    if (buttonIndex < 0) throw PokerError('button', 'Knappen må stå på en spiller i hånden');
    // deck er kun for tester (forhåndsbestemt kortrekkefølge).
    this.deck = deck != null ? List.of(deck) : _shuffle(rng ?? Random.secure());
    minRaise = bigBlind;
  }

  static List<String> _shuffle(Random rng) {
    final d = freshDeck();
    for (var i = d.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final t = d[i];
      d[i] = d[j];
      d[j] = t;
    }
    return d;
  }

  final String? handId;
  final int smallBlind;
  final int bigBlind;
  final int ante;
  late final List<HandPlayer> players;
  late final int buttonIndex;
  late final List<String> deck;
  int deckPos = 0;
  final List<String> board = [];
  String street = 'preflop';
  int currentBet = 0;
  late int minRaise;
  int toActIndex = -1;
  bool complete = false;
  HandResult? result;

  /// Håndhistorikk: {street, seat, type, amount}.
  final List<Map<String, dynamic>> actions = [];
  bool started = false;

  // ---------- hjelpere ----------

  int get n => players.length;

  int next(int i) => (i + 1) % n;

  HandPlayer playerBySeat(int seat) {
    for (final p in players) {
      if (p.seat == seat) return p;
    }
    throw PokerError('seat', 'Sete $seat er ikke med i hånden');
  }

  int get sbIndex => n == 2 ? buttonIndex : next(buttonIndex);

  int get bbIndex => next(sbIndex);

  int get buttonSeat => players[buttonIndex].seat;

  /// Seter fra første etter knappen – brukes for rest-sjetonger og visningsrekkefølge.
  List<int> seatOrderFromButton() {
    final order = <int>[];
    var i = next(buttonIndex);
    for (var k = 0; k < n; k++) {
      order.add(players[i].seat);
      i = next(i);
    }
    return order;
  }

  List<HandPlayer> livePlayers() => [for (final p in players) if (!p.folded) p];

  List<HandPlayer> canActPlayers() => [for (final p in players) if (!p.folded && !p.allIn) p];

  bool needsAction(HandPlayer p) {
    if (p.folded || p.allIn) return false;
    if (p.bet < currentBet) return true;
    if (p.hasActed) return false;
    // Ingen andre kan svare → ingen grunn til å handle (f.eks. alle andre er all-in).
    return players.any((o) => !identical(o, p) && !o.folded && !o.allIn);
  }

  String draw() => deck[deckPos++];

  int put(HandPlayer p, int amount) {
    final a = amount < p.stack ? amount : p.stack;
    p.stack -= a;
    p.bet += a;
    p.committed += a;
    if (p.stack == 0) p.allIn = true;
    return a;
  }

  // ---------- start ----------

  List<Map<String, dynamic>> start() {
    if (started) throw PokerError('state', 'Hånden er allerede startet');
    started = true;
    final events = <Map<String, dynamic>>[];
    events.add({
      'type': 'hand.start',
      'handId': handId,
      'buttonSeat': buttonSeat,
      'smallBlind': smallBlind,
      'bigBlind': bigBlind,
      'ante': ante,
      'seats': [for (final p in players) {'seat': p.seat, 'id': p.id, 'stack': p.stack}],
    });

    // Ante er død innsats: teller i potten, men ikke mot currentBet.
    if (ante > 0) {
      for (final p in players) {
        final a = ante < p.stack ? ante : p.stack;
        p.stack -= a;
        p.committed += a;
        if (p.stack == 0) p.allIn = true;
        actions.add({'street': 'preflop', 'seat': p.seat, 'type': 'ante', 'amount': a});
        events.add({'type': 'post', 'seat': p.seat, 'kind': 'ante', 'amount': a});
      }
    }

    final sb = players[sbIndex];
    final bb = players[bbIndex];
    final sbAmt = sb.allIn ? 0 : put(sb, smallBlind);
    final bbAmt = bb.allIn ? 0 : put(bb, bigBlind);
    actions.add({'street': 'preflop', 'seat': sb.seat, 'type': 'sb', 'amount': sbAmt});
    actions.add({'street': 'preflop', 'seat': bb.seat, 'type': 'bb', 'amount': bbAmt});
    events.add({'type': 'post', 'seat': sb.seat, 'kind': 'sb', 'amount': sbAmt});
    events.add({'type': 'post', 'seat': bb.seat, 'kind': 'bb', 'amount': bbAmt});
    // Innsatsen å møte er alltid minst big blind, selv om BB er short.
    var hoyest = bigBlind;
    for (final p in players) {
      if (p.bet > hoyest) hoyest = p.bet;
    }
    currentBet = hoyest;
    minRaise = bigBlind;

    // Del to kort, ett om gangen, fra første etter knappen.
    var i = next(buttonIndex);
    for (var round = 0; round < 2; round++) {
      for (var k = 0; k < n; k++) {
        players[i].holeCards.add(draw());
        i = next(i);
      }
    }
    for (final p in players) {
      events.add({'type': 'cards.private', 'seat': p.seat, 'cards': List.of(p.holeCards), 'private': true});
    }

    // Preflop starter spilleren etter BB.
    toActIndex = bbIndex;
    advance(events);
    return events;
  }

  // ---------- handlinger ----------

  int? get toActSeat => toActIndex >= 0 && !complete ? players[toActIndex].seat : null;

  /// Lovlige handlinger for spilleren som står for tur, ellers null.
  LegalActions? legalActions(int seat) {
    if (complete || seat != toActSeat) return null;
    final p = playerBySeat(seat);
    final mangler = currentBet - p.bet;
    final toCall = mangler < p.stack ? mangler : p.stack;
    final maxTo = p.bet + p.stack;
    // Har spilleren allerede handlet og møter bare en ufullstendig all-in-høyning, kan hen ikke høyne igjen.
    final reopened = !p.hasActed;
    final canRaise =
        reopened && maxTo > currentBet && players.any((o) => !identical(o, p) && !o.folded && !o.allIn);
    final minTo = currentBet == 0 ? bigBlind : currentBet + minRaise;
    return LegalActions(
      seat: seat,
      canCheck: p.bet >= currentBet,
      toCall: toCall,
      canRaise: canRaise,
      raiseKind: currentBet == 0 ? 'bet' : 'raise',
      minRaiseTo: canRaise ? (minTo < maxTo ? minTo : maxTo) : null,
      maxRaiseTo: canRaise ? maxTo : null,
    );
  }

  /// Utfører en handling og gir hendelsene. Kaster [PokerError] ved ulovlig handling.
  List<Map<String, dynamic>> act(int seat, PokerAction action) {
    if (complete) throw PokerError('state', 'Hånden er ferdig');
    if (seat != toActSeat) throw PokerError('turn', 'Det er ikke sete $seat sin tur');
    final legal = legalActions(seat)!;
    final p = playerBySeat(seat);
    final events = <Map<String, dynamic>>[];
    var type = action.type;
    var amount = action.amount;

    if (type == 'timeout') type = legal.canCheck ? 'check' : 'fold';
    if (!actionTypes.contains(type)) throw PokerError('action', 'Ukjent handling: $type');

    // Normaliser: bet/raise til hele stacken = all-in; all-in som bare dekker call = call.
    if ((type == 'bet' || type == 'raise') && amount != null && amount >= p.bet + p.stack) type = 'allin';
    if (type == 'allin' && p.bet + p.stack <= currentBet) type = 'call';
    if (type == 'call' && legal.toCall == 0) type = 'check';

    switch (type) {
      case 'fold':
        p.folded = true;
        amount = 0;
      case 'check':
        if (!legal.canCheck) throw PokerError('action', 'Kan ikke checke – det er en innsats å møte');
        amount = 0;
      case 'call':
        amount = put(p, legal.toCall);
      case 'bet':
      case 'raise':
        // bet og raise behandles likt; typen rettes etter situasjonen.
        type = currentBet == 0 ? 'bet' : 'raise';
        if (!legal.canRaise) throw PokerError('action', 'Høyning er ikke tillatt her');
        if (amount == null) throw PokerError('amount', 'Beløp må være et heltall');
        if (amount < legal.minRaiseTo!) throw PokerError('amount', 'Minste $type er ${legal.minRaiseTo}');
        raiseTo(p, amount);
      case 'allin':
        final to = p.bet + p.stack;
        if (!legal.canRaise) {
          throw PokerError('action', 'Høyning er ikke tillatt her – du kan bare calle eller folde');
        }
        raiseTo(p, to);
        amount = to;
    }
    p.hasActed = true;
    actions.add({'street': street, 'seat': seat, 'type': type, 'amount': amount ?? 0});
    events.add({
      'type': 'action.applied',
      'seat': seat,
      'action': type,
      'amount': amount ?? 0,
      'stack': p.stack,
      'bet': p.bet,
      'pot': potTotal(),
    });
    advance(events);
    return events;
  }

  void raiseTo(HandPlayer p, int to) {
    final raiseSize = to - currentBet;
    put(p, to - p.bet);
    if (raiseSize >= minRaise) {
      // Full høyning: åpner runden igjen for alle andre.
      minRaise = raiseSize;
      for (final o in players) {
        if (!identical(o, p)) o.hasActed = false;
      }
    }
    // Ufullstendig all-in-høyning: andre må svare, men de som allerede har handlet kan ikke høyne igjen.
    if (to > currentBet) currentBet = to;
  }

  int potTotal() {
    var s = 0;
    for (final p in players) {
      s += p.committed;
    }
    return s;
  }

  // ---------- flyt ----------

  void advance(List<Map<String, dynamic>> events) {
    if (livePlayers().length == 1) {
      returnUncalled(events);
      finish(events, false);
      return;
    }
    // Neste som må handle, fra spilleren etter den som sist handlet.
    var i = next(toActIndex);
    for (var k = 0; k < n; k++) {
      if (needsAction(players[i])) {
        toActIndex = i;
        events.add(turnEvent());
        return;
      }
      i = next(i);
    }
    // Runden er ferdig.
    returnUncalled(events);
    if (street == 'river') {
      finish(events, true);
      return;
    }
    if (canActPlayers().length <= 1) {
      // Alle (unntatt maks én) er all-in: del resten av bordet og gå til showdown.
      events.add({
        'type': 'allin.runout',
        'hands': [for (final p in livePlayers()) {'seat': p.seat, 'cards': List.of(p.holeCards)}],
      });
      while (street != 'river') {
        dealNextStreet(events);
      }
      finish(events, true);
      return;
    }
    dealNextStreet(events);
    // Etter floppen starter første aktive spiller etter knappen.
    toActIndex = buttonIndex;
    advance(events);
  }

  void dealNextStreet(List<Map<String, dynamic>> events) {
    street = streets[streets.indexOf(street) + 1];
    draw(); // brennkort
    final count = street == 'flop' ? 3 : 1;
    final cards = [for (var k = 0; k < count; k++) draw()];
    board.addAll(cards);
    for (final p in players) {
      p.bet = 0;
      p.hasActed = false;
    }
    currentBet = 0;
    minRaise = bigBlind;
    events.add({'type': 'board', 'street': street, 'cards': cards, 'board': List.of(board), 'pot': potTotal()});
  }

  /// Gir tilbake den delen av en innsats som ingen har møtt.
  void returnUncalled(List<Map<String, dynamic>> events) {
    HandPlayer? top;
    for (final p in players) {
      if (top == null || p.bet > top.bet) top = p;
    }
    var second = 0;
    for (final p in players) {
      if (!identical(p, top) && p.bet > second) second = p.bet;
    }
    if (top != null && top.bet > second) {
      final refund = top.bet - second;
      top.bet -= refund;
      top.committed -= refund;
      top.stack += refund;
      if (top.stack > 0) top.allIn = false;
      currentBet = second;
      events.add({'type': 'uncalled.returned', 'seat': top.seat, 'amount': refund});
    }
  }

  void finish(List<Map<String, dynamic>> events, bool showdown) {
    final live = livePlayers();
    final pots = buildPots([
      for (final p in players) PotEntry(seat: p.seat, committed: p.committed, folded: p.folded),
    ]);
    final scores = <int, int>{};
    final hands = <ShowdownHand>[];
    if (showdown) {
      for (final p in live) {
        final ev = evaluate([...p.holeCards, ...board]);
        scores[p.seat] = ev.score;
        hands.add(ShowdownHand(seat: p.seat, cards: List.of(p.holeCards), best: ev.cards, rank: ev.name, score: ev.score));
      }
    } else {
      scores[live[0].seat] = 1;
    }
    final award = awardPots(pots, scores, seatOrderFromButton());
    for (final e in award.payouts.entries) {
      playerBySeat(e.key).stack += e.value;
    }
    for (final p in players) {
      p.bet = 0;
      p.allIn = false;
    }
    if (showdown) street = 'showdown';
    complete = true;
    toActIndex = -1;
    result = HandResult(
      showdown: showdown,
      board: List.of(board),
      hands: hands,
      pots: award.results,
      payouts: award.payouts,
      stacks: {for (final p in players) p.seat: p.stack},
      startStacks: {for (final p in players) p.seat: p.startStack},
    );
    if (showdown) {
      events.add({'type': 'showdown', 'hands': [for (final h in hands) h.toJson()], 'board': List.of(board)});
    }
    events.add({
      'type': 'pots.awarded',
      'pots': [for (final r in award.results) r.toJson()],
      'payouts': {for (final e in award.payouts.entries) '${e.key}': e.value},
    });
    events.add({'type': 'hand.end', 'handId': handId, 'stacks': {for (final p in players) '${p.seat}': p.stack}});
  }

  Map<String, dynamic> turnEvent() {
    final p = players[toActIndex];
    final legal = legalActions(p.seat)!;
    return {
      'type': 'turn',
      'seat': p.seat,
      'toCall': legal.toCall,
      'canCheck': legal.canCheck,
      'canRaise': legal.canRaise,
      'minRaiseTo': legal.minRaiseTo,
      'maxRaiseTo': legal.maxRaiseTo,
      'pot': potTotal(),
    };
  }

  // ---------- visning ----------

  /// Tilstanden sett fra ett sete. Andres hullkort vises kun etter showdown. seat=null gir tilskuervisning.
  Map<String, dynamic> viewFor(int? seat) {
    final r = result;
    final revealed = <int>{if (r != null && r.showdown) for (final h in r.hands) h.seat};
    return {
      'handId': handId,
      'street': street,
      'board': List.of(board),
      'pot': potTotal(),
      'currentBet': currentBet,
      'buttonSeat': buttonSeat,
      'toActSeat': toActSeat,
      'complete': complete,
      'players': [
        for (final p in players)
          {
            'seat': p.seat,
            'id': p.id,
            'stack': p.stack,
            'bet': p.bet,
            'folded': p.folded,
            'allIn': p.allIn,
            'cards': p.seat == seat || revealed.contains(p.seat)
                ? List.of(p.holeCards)
                : (p.holeCards.isNotEmpty ? ['??', '??'] : <String>[]),
          },
      ],
      'legal': seat != null ? legalActions(seat)?.toJson() : null,
    };
  }
}

/// Fjerner private hendelser som ikke tilhører et gitt sete.
List<Map<String, dynamic>> eventsFor(List<Map<String, dynamic>> events, int seat) =>
    [for (final e in events) if (e['private'] != true || e['seat'] == seat) e];
