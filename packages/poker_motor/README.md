# PokerMotor 0.1 (Dart)

Dart-port av spillmotoren i `packages/poker-core` (JavaScript). Ren Dart uten Flutter, så den kan
brukes både i Spillpakken (nettbrettet er banken) og i en framtidig PokerKloss-app.

Ligger i `D:\Fl\pokerkloss\packages\poker_motor`. Er ikke med i npm-workspacet (det lister
pakkene sine eksplisitt), så `npm install` og `npm test` i `D:\Fl\pokerkloss` er som før.

| Fil | Port av | Gjør |
|---|---|---|
| `cards.dart` | `cards.js` | Kort som `"As"`, `"Td"`; `freshDeck()` |
| `evaluator.dart` | `evaluator.js` | Beste 5 av 5–7 kort. Samme score som JS, norske navn («Hus», «To par») |
| `pots.dart` | `pots.js` | Hovedpot, side-poter, deling og rest-sjetonger |
| `hand.dart` | `hand.js` | Én hånd Texas Hold'em no-limit: blinds, ante, lovlige handlinger, all-in, showdown |
| `bot.dart` | `bot.js` | Monte Carlo-vinnersjanse mot pot odds |

Ikke portert: commit–reveal-stokking (seed/seedHash), turnering over flere bord (`mtt.js`,
`tournament.js`) og blindstrukturene. Stokkingen er Fisher-Yates med `Random.secure()`, eller en
`Random` du sender inn.

## Bruk

```dart
final h = Hand(
  players: [HandSeat(seat: 1, id: 'a', stack: 1000), HandSeat(seat: 2, id: 'b', stack: 1000)],
  buttonSeat: 1, smallBlind: 10, bigBlind: 20,
);
h.start();
h.legalActions(h.toActSeat!);             // toCall, canCheck, canRaise, minRaiseTo, maxRaiseTo
h.act(h.toActSeat!, const PokerAction('raise', 60));   // beløp = «høyn til»
h.viewFor(1);                              // det sete 1 får se (andres kort som '??')
h.result;                                  // når h.complete: potter, utbetaling, stacker
```

## Fasit mot JS

`test/fasit/` er laget av JS-motoren: 400 tilfeldige hender (kortstokk + handlinger, med lovlige
handlinger for hvert steg) og 2 000 vurderinger. `fasit_test.dart` spiller dem i Dart og krever
nøyaktig samme resultat. Endres JS-motoren, lag ny fasit:

```powershell
cd D:\Fl\pokerkloss
node packages\poker_motor\verktoy\lag_fasit.mjs
cd packages\poker_motor
dart test
```
