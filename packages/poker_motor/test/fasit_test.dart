// Sammenligner Dart-porten med JS-motoren (poker-core).
// Fasiten er laget med verktoy/lag_fasit.mjs: 400 tilfeldige hender med kortstokk og handlinger,
// og 2000 vurderinger av 5–7 kort. Dart-motoren skal gi nøyaktig samme resultat.
import 'dart:convert';
import 'dart:io';

import 'package:poker_motor/poker_motor.dart';
import 'package:test/test.dart';

Map<int, int> _tall(Map m) => {for (final e in m.entries) int.parse('${e.key}'): e.value as int};

void main() {
  final haender = jsonDecode(File('test/fasit/haender.json').readAsStringSync()) as List;
  final vurderinger = jsonDecode(File('test/fasit/vurderinger.json').readAsStringSync()) as List;

  test('evaluatoren gir samme score og navn som JS for 2000 hender', () {
    for (final v in vurderinger) {
      final kort = (v['kort'] as List).cast<String>();
      final ev = evaluate(kort);
      expect(ev.score, v['score'], reason: kort.join(' '));
      expect(ev.name, v['navn'], reason: kort.join(' '));
    }
  });

  test('400 hender spilles likt som i JS: lovlige handlinger, potter, utbetaling og stacker', () {
    for (var n = 0; n < haender.length; n++) {
      final f = haender[n] as Map<String, dynamic>;
      final h = Hand(
        players: [
          for (final p in f['players'] as List) HandSeat(seat: p['seat'] as int, id: p['id'] as String, stack: p['stack'] as int),
        ],
        buttonSeat: f['button'] as int,
        smallBlind: 10,
        bigBlind: 20,
        ante: f['ante'] as int,
        deck: (f['deck'] as List).cast<String>(),
      );
      h.start();
      for (final s in f['steg'] as List) {
        final seat = s['seat'] as int;
        expect(h.toActSeat, seat, reason: 'hånd $n: feil spiller for tur');
        expect(h.street, s['street'], reason: 'hånd $n');
        final l = h.legalActions(seat)!;
        final fl = s['legal'] as Map;
        expect(l.toCall, fl['toCall'], reason: 'hånd $n toCall');
        expect(l.canCheck, fl['canCheck'], reason: 'hånd $n canCheck');
        expect(l.canRaise, fl['canRaise'], reason: 'hånd $n canRaise');
        expect(l.minRaiseTo, fl['minRaiseTo'], reason: 'hånd $n minRaiseTo');
        expect(l.maxRaiseTo, fl['maxRaiseTo'], reason: 'hånd $n maxRaiseTo');
        expect(l.raiseKind, fl['raiseKind'], reason: 'hånd $n raiseKind');
        final a = s['action'] as Map;
        h.act(seat, PokerAction(a['type'] as String, a['amount'] as int?));
      }
      expect(h.complete, isTrue, reason: 'hånd $n skulle vært ferdig');
      final fasit = f['fasit'] as Map<String, dynamic>;
      final r = h.result!;
      expect(r.showdown, fasit['showdown'], reason: 'hånd $n showdown');
      expect(r.board, fasit['board'], reason: 'hånd $n bord');
      expect(r.stacks, _tall(fasit['stacks'] as Map), reason: 'hånd $n stacker');
      expect(r.payouts, _tall(fasit['payouts'] as Map), reason: 'hånd $n utbetaling');
      expect([for (final p in r.pots) [p.amount, p.eligible, p.winners]],
          [for (final p in fasit['pots'] as List) [p['amount'], p['eligible'], p['winners']]],
          reason: 'hånd $n potter');
      expect([for (final x in r.hands) [x.seat, x.rank, x.score]],
          [for (final x in fasit['hands'] as List) [x['seat'], x['rank'], x['score']]],
          reason: 'hånd $n showdown-hender');
      expect([for (final x in h.actions) [x['seat'], x['type'], x['amount']]], fasit['actions'], reason: 'hånd $n historikk');
    }
  });
}
