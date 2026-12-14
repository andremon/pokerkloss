// Port av de viktigste testene i poker-core/test/hand.test.js, pluss botten.
import 'dart:math';

import 'package:poker_motor/poker_motor.dart';
import 'package:test/test.dart';

/// Kortstokk som gir bestemte kort. [holes] i delerekkefølge (første etter knappen først).
List<String> riggetStokk(List<List<String>> holes, [List<String> board = const []]) {
  final order = <String>[];
  for (var r = 0; r < 2; r++) {
    for (final h in holes) {
      order.add(h[r]);
    }
  }
  final used = {...order, ...board};
  final spare = [for (final c in freshDeck()) if (!used.contains(c)) c];
  String neste() => spare.removeAt(0);
  String b(int i) => i < board.length ? board[i] : neste();
  order.addAll([neste(), b(0), b(1), b(2)]);
  order.addAll([neste(), b(3)]);
  order.addAll([neste(), b(4)]);
  return [...order, ...spare];
}

Hand tre([List<int> stacks = const [1000, 1000, 1000], List<String>? deck]) => Hand(
      players: [for (var i = 0; i < stacks.length; i++) HandSeat(seat: i, id: 'p$i', stack: stacks[i])],
      buttonSeat: 0,
      smallBlind: 10,
      bigBlind: 20,
      deck: deck,
      rng: Random(7),
    );

int sjetonger(Hand h) => h.players.fold(0, (s, p) => s + p.stack + (h.complete ? 0 : p.committed));

void main() {
  test('heads-up: knappen poster SB og handler først preflop, sist etter floppen', () {
    final h = Hand(
      players: const [HandSeat(seat: 3, id: 'a', stack: 500), HandSeat(seat: 7, id: 'b', stack: 500)],
      buttonSeat: 3,
      smallBlind: 10,
      bigBlind: 20,
    );
    final ev = h.start();
    final posts = [for (final e in ev) if (e['type'] == 'post') [e['seat'], e['kind'], e['amount']]];
    expect(posts, [
      [3, 'sb', 10],
      [7, 'bb', 20],
    ]);
    expect(h.toActSeat, 3);
    h.act(3, const PokerAction('call'));
    expect(h.toActSeat, 7, reason: 'BB har option');
    h.act(7, const PokerAction('check'));
    expect(h.street, 'flop');
    expect(h.toActSeat, 7, reason: 'BB handler først etter floppen');
  });

  test('alle folder: vinneren får potten, umøtt innsats tilbake', () {
    final h = tre()..start();
    final total = sjetonger(h);
    h.act(0, const PokerAction('raise', 100));
    h.act(1, const PokerAction('fold'));
    final ev = h.act(2, const PokerAction('fold'));
    expect(h.complete, isTrue);
    expect(ev.any((e) => e['type'] == 'uncalled.returned' && e['seat'] == 0 && e['amount'] == 80), isTrue);
    expect(h.result!.stacks, {0: 1030, 1: 990, 2: 980});
    expect(sjetonger(h), total);
    expect(h.result!.showdown, isFalse);
  });

  test('minste høyning håndheves og full høyning åpner runden', () {
    final h = tre()..start();
    expect(() => h.act(0, const PokerAction('raise', 30)), throwsA(isA<PokerError>().having((e) => e.code, 'code', 'amount')));
    h.act(0, const PokerAction('raise', 60));
    expect(h.legalActions(1)!.minRaiseTo, 100);
    h.act(1, const PokerAction('raise', 100));
    h.act(2, const PokerAction('call'));
    expect(h.toActSeat, 0);
    expect(h.legalActions(0)!.canRaise, isTrue);
  });

  test('ufullstendig all-in-høyning åpner ikke for den som allerede har handlet', () {
    final h = tre([1000, 1000, 130])..start();
    h.act(0, const PokerAction('raise', 100));
    h.act(1, const PokerAction('fold'));
    h.act(2, const PokerAction('allin'));
    final l = h.legalActions(0)!;
    expect(l.toCall, 30);
    expect(l.canRaise, isFalse);
    expect(() => h.act(0, const PokerAction('raise', 400)), throwsA(isA<PokerError>()));
    h.act(0, const PokerAction('call'));
    expect(h.complete, isTrue);
  });

  test('all-in med side-poter og riggede kort gir riktig utbetaling', () {
    final deck = riggetStokk([
      ['Ah', 'Ad'],
      ['Kh', 'Kd'],
      ['Qh', 'Qd'],
    ], ['2c', '7s', '9d', '3h', '4s']);
    final h = tre([1000, 200, 500], deck)..start();
    final total = sjetonger(h);
    h.act(0, const PokerAction('allin'));
    h.act(1, const PokerAction('allin'));
    final ev = h.act(2, const PokerAction('allin'));
    expect(h.complete, isTrue);
    expect(ev.any((e) => e['type'] == 'allin.runout'), isTrue);
    expect([for (final p in h.result!.pots) [p.amount, p.winners]], [
      [600, [1]],
      [600, [2]],
    ]);
    expect(h.result!.stacks, {0: 500, 1: 600, 2: 600});
    expect(sjetonger(h), total);
  });

  test('delt pot når bordet spiller', () {
    final deck = riggetStokk([
      ['2c', '3d'],
      ['4c', '5d'],
      ['6c', '7d'],
    ], ['Ah', 'Kh', 'Qs', 'Jc', 'Td']);
    final h = tre(const [1000, 1000, 1000], deck)..start();
    h.act(0, const PokerAction('call'));
    h.act(1, const PokerAction('call'));
    h.act(2, const PokerAction('check'));
    for (var s = 0; s < 3; s++) {
      h.act(1, const PokerAction('check'));
      h.act(2, const PokerAction('check'));
      h.act(0, const PokerAction('check'));
    }
    expect(h.complete, isTrue);
    expect(List.of(h.result!.pots[0].winners)..sort(), [0, 1, 2]);
    expect(h.result!.stacks, {0: 1000, 1: 1000, 2: 1000});
  });

  test('tidsavbrudd: check når mulig, ellers fold', () {
    final h = tre()..start();
    h.act(0, const PokerAction('timeout'));
    expect(h.playerBySeat(0).folded, isTrue);
    h.act(1, const PokerAction('call'));
    h.act(2, const PokerAction('timeout'));
    expect(h.playerBySeat(2).folded, isFalse);
    expect(h.street, 'flop');
  });

  test('visning skjuler andres kort til showdown', () {
    final h = tre();
    final ev = h.start();
    final v = h.viewFor(1);
    final spillere = (v['players'] as List).cast<Map<String, dynamic>>();
    expect((spillere.firstWhere((p) => p['seat'] == 1)['cards'] as List).contains('??'), isFalse);
    expect(spillere.firstWhere((p) => p['seat'] == 0)['cards'], ['??', '??']);
    final mine = eventsFor(ev, 1).where((e) => e['type'] == 'cards.private').toList();
    expect(mine.length, 1);
    expect(h.viewFor(null)['legal'], isNull);
  });

  test('fuzz: tilfeldige lovlige handlinger bevarer sjetonger i 2000 hender', () {
    final rng = Random(42);
    for (var n = 0; n < 2000; n++) {
      final antall = 2 + rng.nextInt(8);
      final spillere = [for (var i = 0; i < antall; i++) HandSeat(seat: i * 2, id: 'p$i', stack: 1 + rng.nextInt(3000))];
      final h = Hand(
        players: spillere,
        buttonSeat: spillere[rng.nextInt(antall)].seat,
        smallBlind: 10,
        bigBlind: 20,
        ante: rng.nextDouble() < 0.3 ? 5 : 0,
        rng: rng,
      );
      final total = spillere.fold(0, (s, p) => s + p.stack);
      h.start();
      var vakt = 0;
      while (!h.complete) {
        expect(++vakt, lessThan(500));
        final seat = h.toActSeat!;
        final l = h.legalActions(seat)!;
        final r = rng.nextDouble();
        PokerAction a;
        if (r < 0.15) {
          a = const PokerAction('fold');
        } else if (r < 0.55) {
          a = PokerAction(l.canCheck ? 'check' : 'call');
        } else if (r < 0.9 && l.canRaise) {
          a = PokerAction('raise', l.minRaiseTo! + rng.nextInt(l.maxRaiseTo! - l.minRaiseTo! + 1));
        } else if (l.canRaise) {
          a = const PokerAction('allin');
        } else {
          a = const PokerAction('call');
        }
        h.act(seat, a);
        for (final p in h.players) {
          expect(p.stack, greaterThanOrEqualTo(0));
        }
      }
      expect(h.result!.stacks.values.fold(0, (a, b) => a + b), total, reason: 'sjetonger forsvant i hånd $n');
    }
  });

  test('botten spiller lovlig til hånden er ferdig', () {
    final rng = Random(3);
    for (var n = 0; n < 30; n++) {
      final h = Hand(
        players: [for (var i = 0; i < 5; i++) HandSeat(seat: i, id: 'b$i', stack: 300 + i * 100)],
        buttonSeat: n % 5,
        smallBlind: 10,
        bigBlind: 20,
        rng: rng,
      )..start();
      while (!h.complete) {
        final seat = h.toActSeat!;
        h.act(seat, botDecide(h, seat, rng: rng, iterations: 60)!);
      }
      expect(h.result!.stacks.values.fold(0, (a, b) => a + b), 2500);
    }
  });

  test('vinnersjanse: AA mot én tilfeldig hånd er rundt 85 %', () {
    final e = estimateEquity(['Ah', 'Ad'], const [], 1, iterations: 3000, rng: Random(1));
    expect(e, inInclusiveRange(0.80, 0.90));
  });
}
