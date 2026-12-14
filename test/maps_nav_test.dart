import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/nav/maps_nav.dart';

void main() {
  final now = DateTime(2026, 10, 17, 18, 0);

  group('MapsNavParser', () {
    test('distance title, instruction text, summary line', () {
      final s = MapsNavParser.parse(
        title: '200 m',
        text: 'Turn left onto MG Road',
        sub: '15 min · 5.2 km · 6:45 pm ETA',
        now: now,
      )!;
      expect(s.arrow, TurnArrow.turnLeft);
      expect(s.stepMeters, 200);
      expect(s.remainingMeters, 5200);
      expect(s.street, 'MG Road');
      expect(s.eta, DateTime(2026, 10, 17, 18, 45));
    });

    test('instruction in the title with a leading distance', () {
      final s = MapsNavParser.parse(
        title: '1.2 km · Slight right towards NH 44',
        text: '',
        sub: '1 hr 5 min · 48 km',
        now: now,
      )!;
      expect(s.arrow, TurnArrow.slightRight);
      expect(s.stepMeters, 1200);
      expect(s.remainingMeters, 48000);
      expect(s.street, 'NH 44');
      expect(s.eta, DateTime(2026, 10, 17, 19, 5));
    });

    test('roundabout exit', () {
      final s = MapsNavParser.parse(
        title: '300 m',
        text: 'At the roundabout, take the 2nd exit onto Ring Road',
        sub: '',
        now: now,
      )!;
      expect(s.arrow, TurnArrow.roundaboutClockwise);
      expect(s.roundaboutExit, 2);
    });

    test('arrival and u-turns', () {
      expect(MapsNavParser.arrowFor('You have arrived at your destination'), TurnArrow.destination);
      expect(MapsNavParser.arrowFor('Make a U-turn'), TurnArrow.uTurnRight);
      expect(MapsNavParser.arrowFor('Keep left at the fork'), TurnArrow.forkLeft);
      expect(MapsNavParser.arrowFor('Head north on Park Street'), TurnArrow.straight);
      expect(MapsNavParser.arrowFor('Sharp right'), TurnArrow.sharpRight);
    });

    test('24-hour clock', () {
      final s = MapsNavParser.parse(title: '50 m', text: 'Turn right', sub: '19:10', now: now)!;
      expect(s.eta, DateTime(2026, 10, 17, 19, 10));
    });
  });

  group('TbtFrame (48 B)', () {
    test('layout matches TbtNavFrame.buildNavHelperFrame', () {
      final b = TbtFrame.build(
        active: true,
        arrow: TurnArrow.turnLeft,
        stepMeters: 250,
        remainingMeters: 5230,
        eta: DateTime(2026, 10, 17, 18, 45),
        street: 'MG Road, Sector-5',
        takeMeHomeAck: 3,
      );
      expect(b.length, 48);
      expect(b[0], 1 | (1 << 4) | (1 << 7)); // active, metres, PM
      expect(b[1], 73);
      expect([b[5], b[4]], [0, 250]); // whole metres
      expect([b[3], b[2]], [0, 0]);
      expect(b[6], 45);
      expect(b[7] & 0x0F, 6); // 6 pm
      expect([b[11], b[10]], [0, 5]); // 5.23 km
      expect([b[9], b[8]], [0, 23]);
      expect(b[12] & 1, 0); // km
      expect(b[12] & 4, 4); // GPS active
      expect(b[13], 3);
      expect(String.fromCharCodes(b.sublist(15, 15 + b[14])), 'MG Road Sector 5');
      var sum = 0;
      for (var i = 0; i < 47; i++) {
        sum = (sum + b[i]) & 0xFF;
      }
      expect(b[47], sum);
    });

    test('inactive frame clears navigation', () {
      final b = TbtFrame.inactive();
      expect(b[0] & 1, 0);
      expect(b[1], 0);
    });
  });

  group('newer Maps (one-line title, progress bar)', () {
    final s = MapsNavParser.parse(
      title: '80 m · Turn left to stay on Sample Road',
      text: '',
      sub: 'Arrive 6:30 pm',
      progress: 321,
      progressMax: 12321,
      now: DateTime(2026, 1, 1, 18, 2),
    )!;

    test('reads the step, road, remaining distance and arrival', () {
      expect(s.stepMeters, 80);
      expect(s.arrow, TurnArrow.turnLeft);
      expect(s.street, 'Sample Road');
      expect(s.instruction, 'Turn left to stay on Sample Road');
      expect(s.remainingMeters, 12000);
      expect(s.eta, DateTime(2026, 1, 1, 18, 30));
    });

    test('bike text line leads with the action', () {
      expect(s.clusterText, 'LEFT Sample Road');
    });

    test('arrow blinks inside 100 m', () {
      final f = TbtFrame.fromStep(s);
      expect(f[1], TurnArrow.turnLeft + 32);
      expect(TurnArrow.forDistance(TurnArrow.turnLeft, 150), TurnArrow.turnLeft);
      expect(TurnArrow.forDistance(TurnArrow.destination, 200), TurnArrow.straight);
      expect(TurnArrow.forDistance(TurnArrow.destination, 30), TurnArrow.destination);
      expect(TurnArrow.forDistance(TurnArrow.merge, 50), TurnArrow.merge);
    });

    test('roundabout shows the exit number', () {
      final r = MapsNavParser.parse(
          title: '300 m · At the roundabout, take the 2nd exit onto MG Rd', text: '', sub: '')!;
      expect(r.roundaboutExit, 2);
      expect(r.clusterText, 'EXIT 2 MG Rd');
      expect(TbtFrame.fromStep(r)[7] >> 4, 2);
    });
  });
}
