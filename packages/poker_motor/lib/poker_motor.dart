/// PokerMotor – Dart-port av PokerKloss sin spillmotor (packages/poker-core, JavaScript).
///
/// Texas Hold'em no-limit for én hånd om gangen: kort, hånd-evaluator, side-poter,
/// tilstandsmaskin og en enkel bot. Ren Dart uten Flutter, så den kan brukes både i
/// Spillpakken (nettbrettet er banken) og i en framtidig PokerKloss-app.
///
/// Ingen penger. Sjetongene lever bare i ett spill.
library;

export 'src/bot.dart';
export 'src/cards.dart';
export 'src/evaluator.dart';
export 'src/hand.dart';
export 'src/pots.dart';
