import 'dart:typed_data';

/// Turn arrows the cluster understands (`enums.PrimaryTurns` in the stock app).
class TurnArrow {
  static const turnLeft = 73;
  static const turnRight = 74;
  static const slightLeft = 67;
  static const slightRight = 68;
  static const sharpLeft = 69;
  static const sharpRight = 70;
  static const straight = 71;
  static const merge = 86;
  static const keepLeft = 90;
  static const keepRight = 88;
  static const rampLeft = 75;
  static const rampRight = 76;
  static const roundaboutClockwise = 85; // India drives on the left
  static const roundaboutCounterClockwise = 78;
  static const uTurnLeft = 79;
  static const uTurnRight = 80;
  static const forkLeft = 81;
  static const forkRight = 82;
  static const destination = 72;

  // The cluster has a blinking version of most arrows at code + 32; the
  // stock app switches to it inside 100 m of the turn.
  static const _blinkable = {
    turnLeft, turnRight, slightLeft, slightRight, sharpLeft, sharpRight, straight,
    keepLeft, keepRight, rampLeft, rampRight, roundaboutClockwise,
    roundaboutCounterClockwise, uTurnLeft, uTurnRight, forkLeft, forkRight,
  };

  /// The code to send for [arrow] when the turn is [meters] away.
  static int forDistance(int arrow, int meters) {
    if (arrow == destination) {
      // Straight ahead until the last 40 m, as the stock app does.
      return meters > 0 && meters < 40 ? destination : straight;
    }
    // 0 m means Maps gave no distance (e.g. "Head east"), not "turn now".
    if (meters > 0 && meters < 100 && _blinkable.contains(arrow)) return arrow + 32;
    return arrow;
  }

  /// Short word for the bike's text line, e.g. "LEFT".
  static String word(int arrow, int exit) => switch (arrow) {
        turnLeft => 'LEFT',
        turnRight => 'RIGHT',
        slightLeft => 'SLIGHT LEFT',
        slightRight => 'SLIGHT RIGHT',
        sharpLeft => 'SHARP LEFT',
        sharpRight => 'SHARP RIGHT',
        keepLeft => 'KEEP LEFT',
        keepRight => 'KEEP RIGHT',
        forkLeft => 'FORK LEFT',
        forkRight => 'FORK RIGHT',
        rampLeft => 'RAMP LEFT',
        rampRight => 'RAMP RIGHT',
        uTurnLeft || uTurnRight => 'U TURN',
        merge => 'MERGE',
        roundaboutClockwise || roundaboutCounterClockwise =>
          exit > 0 ? 'EXIT $exit' : 'ROUNDABOUT',
        destination => 'ARRIVE',
        _ => 'AHEAD',
      };
}

class NavStep {
  final int arrow;
  final int stepMeters;
  final int remainingMeters;
  final DateTime? eta;
  final String street;
  final int roundaboutExit; // 0 when not a roundabout
  final String instruction; // Maps' own wording, for the phone screen

  const NavStep({
    required this.arrow,
    required this.stepMeters,
    required this.remainingMeters,
    required this.eta,
    required this.street,
    this.roundaboutExit = 0,
    this.instruction = '',
  });

  /// What the bike's 31-character text line shows: the action in capitals,
  /// then the road, e.g. "LEFT Ring Road".
  String get clusterText {
    if (arrow == TurnArrow.destination && stepMeters > 0 && stepMeters < 40) return 'Destination reached';
    final w = TurnArrow.word(arrow, roundaboutExit);
    final road = street.trim();
    if (road.isEmpty || road.toLowerCase() == instruction.trim().toLowerCase()) return w;
    return '$w $road';
  }

  bool sameAs(NavStep o) =>
      arrow == o.arrow &&
      stepMeters == o.stepMeters &&
      remainingMeters == o.remainingMeters &&
      street == o.street &&
      roundaboutExit == o.roundaboutExit &&
      eta?.hour == o.eta?.hour &&
      eta?.minute == o.eta?.minute;

  @override
  String toString() =>
      'arrow $arrow in ${stepMeters}m, ${remainingMeters}m left, "$street"';
}

/// Reads Google Maps' ongoing navigation notification. Maps doesn't
/// publish a maneuver code there, so the arrow comes from the instruction
/// wording (English UI).
class MapsNavParser {
  static final _dist = RegExp(r'(\d+(?:[.,]\d+)?)\s*(km|m|mi|ft)\b', caseSensitive: false);
  static final _clock = RegExp(r'(\d{1,2}):(\d{2})\s*([ap]\.?\s?m\.?)?', caseSensitive: false);
  static final _hours = RegExp(r'(\d+)\s*(?:hr|hrs|h|hour|hours)\b', caseSensitive: false);
  static final _mins = RegExp(r'(\d+)\s*(?:min|mins|minutes?)\b', caseSensitive: false);
  static final _exit = RegExp(r'(\d)(?:st|nd|rd|th)\s+exit|exit\s+(\d)', caseSensitive: false);

  static int? _meters(RegExpMatch m) {
    final v = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    if (v == null) return null;
    return switch (m.group(2)!.toLowerCase()) {
      'km' => (v * 1000).round(),
      'mi' => (v * 1609.34).round(),
      'ft' => (v * 0.3048).round(),
      _ => v.round(),
    };
  }

  static int arrowFor(String instruction) {
    final s = instruction.toLowerCase();
    bool has(String w) => s.contains(w);
    final left = has('left');
    final right = has('right');
    if (has('arrive') || has('destination') || has('you have reached')) return TurnArrow.destination;
    if (has('u-turn') || has('u turn') || has('make a u')) {
      return left ? TurnArrow.uTurnLeft : TurnArrow.uTurnRight;
    }
    if (has('roundabout') || has('rotary') || _exit.hasMatch(s)) {
      return TurnArrow.roundaboutClockwise;
    }
    if (has('sharp')) return left ? TurnArrow.sharpLeft : TurnArrow.sharpRight;
    if (has('slight')) return left ? TurnArrow.slightLeft : TurnArrow.slightRight;
    if (has('fork')) return left ? TurnArrow.forkLeft : TurnArrow.forkRight;
    if (has('ramp')) return left ? TurnArrow.rampLeft : TurnArrow.rampRight;
    if (has('keep')) {
      if (left) return TurnArrow.keepLeft;
      if (right) return TurnArrow.keepRight;
    }
    if (has('merge')) return TurnArrow.merge;
    if (left && !right) return TurnArrow.turnLeft;
    if (right && !left) return TurnArrow.turnRight;
    return TurnArrow.straight;
  }

  static String streetFrom(String instruction) {
    final lower = instruction.toLowerCase();
    for (final marker in [' onto ', ' on to ', ' towards ', ' toward ', ' on ', ' to ']) {
      final i = lower.indexOf(marker);
      if (i >= 0) return instruction.substring(i + marker.length).trim();
    }
    return instruction.trim();
  }

  /// [title], [text] and [sub] are the notification's title, text and
  /// sub/big text. Returns null if it doesn't look like a guidance update.
  static NavStep? parse({
    required String title,
    required String text,
    required String sub,
    int progress = 0,
    int progressMax = 0,
    DateTime? now,
  }) {
    now ??= DateTime.now();
    // The step distance is in the title (e.g. "200 m") or leads the text.
    final titleDist = _dist.firstMatch(title);
    final textDist = _dist.firstMatch(text);
    int stepMeters;
    String instruction;
    if (titleDist != null) {
      stepMeters = _meters(titleDist) ?? 0;
      final rest = title.replaceFirst(titleDist.group(0)!, '').replaceAll(RegExp(r'^\W+|\W+$'), '');
      instruction = rest.length > 3 ? rest : text;
    } else if (textDist != null && textDist.start < 6) {
      stepMeters = _meters(textDist) ?? 0;
      instruction = title.isNotEmpty ? title : text.replaceFirst(textDist.group(0)!, '');
    } else {
      stepMeters = 0;
      instruction = title.isNotEmpty ? title : text;
    }
    if (instruction.trim().isEmpty && stepMeters == 0) return null;

    // Remaining distance and arrival time live in the summary line,
    // e.g. "15 min · 5.2 km · 6:45 pm ETA".
    final remainingMatch = _dist.allMatches(sub).toList();
    var remaining = remainingMatch.isNotEmpty ? (_meters(remainingMatch.last) ?? 0) : 0;
    // Newer Maps (Android 16 progress-style notification) has no distance
    // in the text; the route progress bar is in metres instead.
    if (remaining == 0 && progressMax > 0) remaining = (progressMax - progress).clamp(0, 1 << 30);
    if (remaining < stepMeters) remaining = stepMeters;

    DateTime? eta;
    final c = _clock.firstMatch(sub);
    if (c != null) {
      var h = int.parse(c.group(1)!);
      final m = int.parse(c.group(2)!);
      final ap = c.group(3)?.toLowerCase().replaceAll(RegExp(r'[^ap]'), '');
      if (ap == 'p' && h < 12) h += 12;
      if (ap == 'a' && h == 12) h = 0;
      eta = DateTime(now.year, now.month, now.day, h % 24, m);
    } else {
      final hr = _hours.firstMatch(sub);
      final mn = _mins.firstMatch(sub);
      if (hr != null || mn != null) {
        eta = now.add(Duration(
          hours: hr != null ? int.parse(hr.group(1)!) : 0,
          minutes: mn != null ? int.parse(mn.group(1)!) : 0,
        ));
      }
    }

    final exitMatch = _exit.firstMatch(instruction);
    final exit = exitMatch == null ? 0 : int.parse(exitMatch.group(1) ?? exitMatch.group(2)!);

    return NavStep(
      arrow: arrowFor(instruction),
      stepMeters: stepMeters,
      remainingMeters: remaining,
      eta: eta,
      street: streetFrom(instruction),
      roundaboutExit: exit.clamp(0, 7),
      instruction: instruction.trim(),
    );
  }
}

/// 48-byte TBT_INFO (01) frame: `TbtNavFrame.buildNavHelperFrame`.
class TbtFrame {
  /// Distances go out as a unit flag (1 = metres, 0 = km) plus an integer
  /// part and a hundredths part, both big-endian, laid out little-end
  /// first as the stock app does.
  static List<int> _dist(int meters) {
    final unitMeters = meters < 1000;
    final v = unitMeters ? meters.toDouble() : meters / 1000;
    final whole = v.floor();
    final frac = ((v - whole) * 100).floor();
    return [unitMeters ? 1 : 0, (whole >> 8) & 0xFF, whole & 0xFF, (frac >> 8) & 0xFF, frac & 0xFF];
  }

  static String _street(String s) {
    var t = s.replaceAll(RegExp(r'[^0-9a-zA-Z.]'), ' ').replaceAll(RegExp(r' +'), ' ').trim();
    if (t.length > 31) t = '${t.substring(0, 31)}.';
    return t;
  }

  static Uint8List build({
    required bool active,
    int arrow = 0,
    int stepMeters = 0,
    int remainingMeters = 0,
    DateTime? eta,
    int roundaboutExit = 0,
    String street = '',
    int takeMeHomeAck = 0,
    bool gpsActive = true,
  }) {
    final b = Uint8List(48);
    final d1 = _dist(stepMeters);
    final d2 = _dist(remainingMeters);
    final e = eta ?? DateTime.now();
    final pm = e.hour >= 12;
    var h12 = e.hour % 12;
    if (h12 == 0) h12 = 12;

    b[0] = (active ? 1 : 0) | (d1[0] << 4) | ((pm ? 1 : 0) << 7);
    b[1] = arrow & 0xFF;
    b[2] = d1[4];
    b[3] = d1[3];
    b[4] = d1[2];
    b[5] = d1[1];
    b[6] = e.minute;
    b[7] = (h12 & 0x0F) | ((roundaboutExit & 0x0F) << 4);
    b[8] = d2[4];
    b[9] = d2[3];
    b[10] = d2[2];
    b[11] = d2[1];
    b[12] = d2[0] | ((gpsActive ? 1 : 0) << 2);
    b[13] = takeMeHomeAck & 0xFF;
    final st = _street(street);
    if (st.isNotEmpty) {
      b[14] = st.length;
      b.setRange(15, 15 + st.length, st.codeUnits);
    }
    var sum = 0;
    for (var i = 0; i < 47; i++) {
      sum = (sum + b[i]) & 0xFF;
    }
    b[47] = sum;
    return b;
  }

  static Uint8List fromStep(NavStep s, {int takeMeHomeAck = 0}) => build(
        active: true,
        arrow: TurnArrow.forDistance(s.arrow, s.stepMeters),
        stepMeters: s.stepMeters,
        remainingMeters: s.remainingMeters,
        eta: s.eta,
        roundaboutExit: s.roundaboutExit,
        street: s.clusterText,
        takeMeHomeAck: takeMeHomeAck,
      );

  static Uint8List inactive({int takeMeHomeAck = 0}) =>
      build(active: false, takeMeHomeAck: takeMeHomeAck);
}
