// Hånd-evaluator: beste 5 av 5–7 kort.
// Gir en numerisk score der høyere alltid slår lavere, pluss kategori og de fem kortene.
//
// Port av poker-core/src/evaluator.js. Scorene er identiske med JS-motoren.

import 'cards.dart';

abstract final class HandCategory {
  static const highCard = 0;
  static const pair = 1;
  static const twoPair = 2;
  static const trips = 3;
  static const straight = 4;
  static const flush = 5;
  static const fullHouse = 6;
  static const quads = 7;
  static const straightFlush = 8;
}

const List<String> categoryNameNo = [
  'Høyt kort',
  'Ett par',
  'To par',
  'Tre like',
  'Straight',
  'Flush',
  'Hus',
  'Fire like',
  'Straight flush',
];

const int _katFaktor = 1048576; // 16^5

int _pack(int category, List<int> kickers) {
  var score = category;
  for (var i = 0; i < 5; i++) {
    score = score * 16 + (i < kickers.length ? kickers[i] : 0);
  }
  return score;
}

/// Vurderer nøyaktig fem kort.
int score5(List<String> cards) {
  if (cards.length != 5) throw ArgumentError('score5 krever nøyaktig 5 kort');
  final r = cards.map(rankValue).toList()..sort((a, b) => b - a);
  final s = cards.map(suitOf).toList();
  final flush = s.every((x) => x == s[0]);

  // Straight (inkl. hjul A-2-3-4-5). r er sortert synkende, så uniq også.
  final uniq = <int>[];
  for (final x in r) {
    if (!uniq.contains(x)) uniq.add(x);
  }
  var straightHigh = 0;
  if (uniq.length == 5) {
    if (uniq[0] - uniq[4] == 4) {
      straightHigh = uniq[0];
    } else if (uniq[0] == 14 && uniq[1] == 5 && uniq[4] == 2) {
      straightHigh = 5;
    }
  }

  if (flush && straightHigh > 0) return _pack(HandCategory.straightFlush, [straightHigh]);

  // Grupper etter antall, deretter rang.
  final counts = <int, int>{};
  for (final x in r) {
    counts[x] = (counts[x] ?? 0) + 1;
  }
  final groups = counts.entries.toList()
    ..sort((a, b) => b.value != a.value ? b.value - a.value : b.key - a.key);
  final shape = groups.map((g) => g.value).join();
  final order = [for (final g in groups) g.key];

  if (shape == '41') return _pack(HandCategory.quads, order);
  if (shape == '32') return _pack(HandCategory.fullHouse, order);
  if (flush) return _pack(HandCategory.flush, r);
  if (straightHigh > 0) return _pack(HandCategory.straight, [straightHigh]);
  if (shape == '311') return _pack(HandCategory.trips, order);
  if (shape == '221') return _pack(HandCategory.twoPair, order);
  if (shape == '2111') return _pack(HandCategory.pair, order);
  return _pack(HandCategory.highCard, r);
}

int categoryOf(int score) => score ~/ _katFaktor;

class Evaluation {
  const Evaluation({required this.score, required this.category, required this.name, required this.cards});
  final int score;
  final int category;

  /// Norsk navn på hånden, f.eks. «To par».
  final String name;

  /// De fem kortene som gir hånden.
  final List<String> cards;
}

/// Beste hånd av 5–7 kort.
Evaluation evaluate(List<String> cards) {
  if (cards.length < 5 || cards.length > 7) throw ArgumentError('evaluate krever 5–7 kort');
  var best = -1;
  List<String> bestCards = const [];
  final n = cards.length;
  for (var a = 0; a < n - 4; a++) {
    for (var b = a + 1; b < n - 3; b++) {
      for (var c = b + 1; c < n - 2; c++) {
        for (var d = c + 1; d < n - 1; d++) {
          for (var e = d + 1; e < n; e++) {
            final five = [cards[a], cards[b], cards[c], cards[d], cards[e]];
            final sc = score5(five);
            if (sc > best) {
              best = sc;
              bestCards = five;
            }
          }
        }
      }
    }
  }
  final category = categoryOf(best);
  return Evaluation(score: best, category: category, name: categoryNameNo[category], cards: bestCards);
}
