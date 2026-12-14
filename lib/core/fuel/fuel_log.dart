import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class FillUp {
  final DateTime date;
  final double odometerKm;
  final double litres;
  final double? cost; // total paid, ₹
  final bool full; // filled to the brim

  const FillUp({
    required this.date,
    required this.odometerKm,
    required this.litres,
    this.cost,
    this.full = true,
  });

  Map<String, dynamic> toJson() =>
      {'d': date.toIso8601String(), 'o': odometerKm, 'l': litres, 'c': cost, 'f': full};

  static FillUp fromJson(Map<String, dynamic> j) => FillUp(
        date: DateTime.parse(j['d'] as String),
        odometerKm: (j['o'] as num).toDouble(),
        litres: (j['l'] as num).toDouble(),
        cost: (j['c'] as num?)?.toDouble(),
        full: j['f'] as bool? ?? true,
      );
}

/// Fill-ups, fuel economy and a range estimate.
///
/// Economy is measured between two "full tank" fill-ups: distance ridden
/// divided by the litres put in at the second one plus any top-ups between.
class FuelLog {
  static const _key = 'fuel_log_v1';
  static const _tankKey = 'fuel_tank_l';

  /// NS400Z tank. Editable, as the rider may know better.
  static const defaultTankLitres = 12.0;

  /// Used for range until the rider has two full fill-ups.
  static const typicalKmpl = 28.0;

  final List<FillUp> fills = []; // oldest first
  double tankLitres = defaultTankLitres;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    tankLitres = p.getDouble(_tankKey) ?? defaultTankLitres;
    final raw = p.getString(_key);
    fills.clear();
    if (raw == null) return;
    try {
      for (final e in jsonDecode(raw) as List) {
        fills.add(FillUp.fromJson(e as Map<String, dynamic>));
      }
      fills.sort((a, b) => a.odometerKm.compareTo(b.odometerKm));
    } catch (_) {}
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode([for (final f in fills) f.toJson()]));
    await p.setDouble(_tankKey, tankLitres);
  }

  Future<void> add(FillUp f) async {
    fills.add(f);
    fills.sort((a, b) => a.odometerKm.compareTo(b.odometerKm));
    await _save();
  }

  Future<void> remove(FillUp f) async {
    fills.remove(f);
    await _save();
  }

  Future<void> setTank(double litres) async {
    tankLitres = litres;
    await _save();
  }

  /// km per litre for each full-to-full stretch, oldest first.
  List<double> get economyHistory {
    final out = <double>[];
    int? lastFull;
    var litres = 0.0;
    for (var i = 0; i < fills.length; i++) {
      final f = fills[i];
      if (lastFull != null) litres += f.litres;
      if (f.full) {
        if (lastFull != null && litres > 0) {
          final km = f.odometerKm - fills[lastFull].odometerKm;
          if (km > 0) out.add(km / litres);
        }
        lastFull = i;
        litres = 0;
      }
    }
    return out;
  }

  /// Average km/l over the last few full-to-full stretches; null until two
  /// full fill-ups exist.
  double? get kmpl {
    final h = economyHistory;
    if (h.isEmpty) return null;
    final recent = h.length > 3 ? h.sublist(h.length - 3) : h;
    return recent.reduce((a, b) => a + b) / recent.length;
  }

  /// ₹ per km over all logged fuel, if costs were entered.
  double? get costPerKm {
    final priced = fills.where((f) => f.cost != null).toList();
    if (priced.length < 2) return null;
    final km = fills.last.odometerKm - fills.first.odometerKm;
    if (km <= 0) return null;
    // The first fill-up's fuel was burned before the log started.
    final spent = priced.skip(1).fold(0.0, (s, f) => s + f.cost!);
    return spent / km;
  }

  /// Estimated km left, or null without a full fill-up to start from.
  double? rangeKm(double odometerKm) {
    final lastFullIdx = fills.lastIndexWhere((f) => f.full);
    if (lastFullIdx < 0) return null;
    final base = fills[lastFullIdx];
    final topUps = fills.skip(lastFullIdx + 1).fold(0.0, (s, f) => s + f.litres);
    final e = kmpl ?? typicalKmpl;
    final used = (odometerKm - base.odometerKm).clamp(0.0, double.infinity) / e;
    final left = (tankLitres - used + topUps).clamp(0.0, tankLitres);
    return left * e;
  }
}
