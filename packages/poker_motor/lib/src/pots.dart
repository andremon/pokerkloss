// Pot-beregning: hovedpot og side-poter ut fra hva hver spiller har satset i hånden.
// Sjetonger fra spillere som har foldet teller i potene, men de kan ikke vinne.
//
// Port av poker-core/src/pots.js.

class PotEntry {
  const PotEntry({required this.seat, required this.committed, required this.folded});
  final int seat;
  final int committed;
  final bool folded;
}

class Pot {
  Pot({required this.amount, required this.eligible});
  int amount;
  final List<int> eligible;

  Map<String, dynamic> toJson() => {'amount': amount, 'eligible': eligible};
}

/// Fra hovedpot til siste side-pot.
List<Pot> buildPots(List<PotEntry> players) {
  final levels = {for (final p in players) if (p.committed > 0) p.committed}.toList()..sort();
  final pots = <Pot>[];
  var prev = 0;
  for (final level in levels) {
    var amount = 0;
    for (final p in players) {
      final bidrag = (p.committed < level ? p.committed : level) - prev;
      if (bidrag > 0) amount += bidrag;
    }
    final eligible = [for (final p in players) if (!p.folded && p.committed >= level) p.seat];
    prev = level;
    if (amount == 0) continue;
    final last = pots.isEmpty ? null : pots.last;
    if (eligible.isEmpty) {
      // Kun foldede spillere nådde dette nivået – legges til forrige pot.
      if (last != null) {
        last.amount += amount;
      } else {
        pots.add(Pot(amount: amount, eligible: []));
      }
      continue;
    }
    if (last != null && _sameSet(last.eligible, eligible)) {
      last.amount += amount;
    } else {
      pots.add(Pot(amount: amount, eligible: eligible));
    }
  }
  return pots;
}

bool _sameSet(List<int> a, List<int> b) => a.length == b.length && a.every(b.contains);

class PotResult {
  const PotResult({required this.amount, required this.eligible, required this.winners, required this.share});
  final int amount;
  final List<int> eligible;
  final List<int> winners;
  final int share;

  Map<String, dynamic> toJson() => {'amount': amount, 'eligible': eligible, 'winners': winners, 'share': share};
}

class PotAward {
  const PotAward({required this.payouts, required this.results});

  /// Sete → utbetalt beløp.
  final Map<int, int> payouts;
  final List<PotResult> results;
}

/// Fordeler poter.
/// [scores]: sete → score (høyere er bedre) for spillere som er med til showdown.
/// [seatOrderFromButton]: seter fra første etter knappen – brukes for rest-sjetonger.
PotAward awardPots(List<Pot> pots, Map<int, int> scores, List<int> seatOrderFromButton) {
  final payouts = <int, int>{};
  final results = <PotResult>[];
  for (final pot in pots) {
    final contenders = [for (final s in pot.eligible) if (scores.containsKey(s)) s];
    if (contenders.isEmpty) {
      results.add(PotResult(amount: pot.amount, eligible: pot.eligible, winners: const [], share: 0));
      continue;
    }
    final best = contenders.map((s) => scores[s]!).reduce((a, b) => a > b ? a : b);
    final winners = [for (final s in contenders) if (scores[s] == best) s];
    final ordered = [for (final s in seatOrderFromButton) if (winners.contains(s)) s];
    final share = pot.amount ~/ winners.length;
    var remainder = pot.amount - share * winners.length;
    for (final s in ordered) {
      var won = share;
      if (remainder > 0) {
        won += 1;
        remainder -= 1;
      }
      payouts[s] = (payouts[s] ?? 0) + won;
    }
    results.add(PotResult(amount: pot.amount, eligible: pot.eligible, winners: ordered, share: share));
  }
  return PotAward(payouts: payouts, results: results);
}
