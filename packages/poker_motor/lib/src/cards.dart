// Kort representeres som to-tegns strenger: rang + farge, f.eks. "As", "Td", "7h".
// Rang: 2-9, T, J, Q, K, A. Farge: c (kløver), d (ruter), h (hjerter), s (spar).
//
// Port av poker-core/src/cards.js.

const String ranks = '23456789TJQKA';
const String suits = 'cdhs';

/// Ny, sortert kortstokk med 52 kort.
List<String> freshDeck() => [
      for (var s = 0; s < suits.length; s++)
        for (var r = 0; r < ranks.length; r++) '${ranks[r]}${suits[s]}',
    ];

/// Rangverdi 2..14 (ess = 14).
int rankValue(String card) {
  final v = card.isEmpty ? -1 : ranks.indexOf(card[0]);
  if (v < 0) throw ArgumentError('Ugyldig kort: $card');
  return v + 2;
}

String suitOf(String card) {
  if (card.length != 2 || !suits.contains(card[1])) throw ArgumentError('Ugyldig kort: $card');
  return card[1];
}

bool isValidCard(Object? card) =>
    card is String && card.length == 2 && ranks.contains(card[0]) && suits.contains(card[1]);
