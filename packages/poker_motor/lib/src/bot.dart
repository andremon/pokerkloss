// Enkel bot. Strategi: estimert vinnersjanse (Monte Carlo) mot antall motstandere,
// sammenlignet med pot odds.
//
// Port av poker-core/src/bot.js. Bruk Random(frø) i tester så botten oppfører seg likt hver gang.

import 'dart:math';

import 'cards.dart';
import 'evaluator.dart';
import 'hand.dart';

/// Vinnersjanse 0..1 for hullkort + bord mot [opponents] tilfeldige motstandere.
double estimateEquity(List<String> hole, List<String> board, int opponents, {int iterations = 300, Random? rng}) {
  final r = rng ?? Random();
  final known = {...hole, ...board};
  final rest = [for (final c in freshDeck()) if (!known.contains(c)) c];
  var wins = 0.0;
  for (var it = 0; it < iterations; it++) {
    // Delvis Fisher-Yates: trekk bare kortene vi trenger.
    final need = opponents * 2 + (5 - board.length);
    final d = List.of(rest);
    for (var i = 0; i < need; i++) {
      final j = i + r.nextInt(d.length - i);
      final t = d[i];
      d[i] = d[j];
      d[j] = t;
    }
    var pos = 0;
    final fullBoard = List.of(board);
    while (fullBoard.length < 5) {
      fullBoard.add(d[pos++]);
    }
    final mine = evaluate([...hole, ...fullBoard]).score;
    var best = true;
    var tie = 0;
    for (var o = 0; o < opponents; o++) {
      final theirs = evaluate([d[pos++], d[pos++], ...fullBoard]).score;
      if (theirs > mine) {
        best = false;
        break;
      }
      if (theirs == mine) tie++;
    }
    if (best) wins += tie > 0 ? 1 / (tie + 1) : 1;
  }
  return wins / iterations;
}

/// Velger en handling for setet som står for tur, eller null hvis det ikke er setets tur.
/// [loose] gjør botten litt villere.
PokerAction? botDecide(Hand hand, int seat, {bool loose = false, Random? rng, int iterations = 200}) {
  final r = rng ?? Random();
  final legal = hand.legalActions(seat);
  if (legal == null) return null;
  final me = hand.playerBySeat(seat);
  final opponents = hand.players.where((p) => p.seat != seat && !p.folded).length;
  final equity = estimateEquity(me.holeCards, hand.board, max(1, opponents), iterations: iterations, rng: r);
  final pot = hand.potTotal();
  final potOdds = legal.toCall > 0 ? legal.toCall / (pot + legal.toCall) : 0.0;
  final slakk = loose ? 0.05 : 0.0;
  final strong = 1 / (opponents + 1) + 0.25 - slakk; // klart bedre enn snittet
  final noise = (r.nextDouble() - 0.5) * 0.06;
  final e = equity + noise;

  if (legal.canRaise && e > strong) {
    // Høyn omtrent 2/3 pot, innenfor lovlige grenser.
    final target = hand.currentBet + (pot * 2 / 3).round();
    final to = max(legal.minRaiseTo!, min(legal.maxRaiseTo!, target));
    return PokerAction(to == legal.maxRaiseTo ? 'allin' : legal.raiseKind, to);
  }
  if (legal.canCheck) return const PokerAction('check');
  if (e >= potOdds - slakk) return const PokerAction('call');
  return const PokerAction('fold');
}
