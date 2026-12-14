import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/maintenance_item.dart';

class MaintenanceStore {
  static const _prefsKey = 'maintenance_items_v1';

  static List<MaintenanceItem> defaults() => [
        const MaintenanceItem(
          id: 'engine_oil',
          name: 'Engine Oil Change',
          intervalKm: 3000,
          lastServiceOdometerKm: 0,
          intervalDays: 180,
        ),
        const MaintenanceItem(
          id: 'brake_pads_front',
          name: 'Front Brake Pads',
          intervalKm: 15000,
          lastServiceOdometerKm: 0,
        ),
        const MaintenanceItem(
          id: 'brake_pads_rear',
          name: 'Rear Brake Pads',
          intervalKm: 20000,
          lastServiceOdometerKm: 0,
        ),
        const MaintenanceItem(
          id: 'chain_lube',
          name: 'Chain Clean & Lube',
          intervalKm: 500,
          lastServiceOdometerKm: 0,
        ),
        const MaintenanceItem(
          id: 'air_filter',
          name: 'Air Filter',
          intervalKm: 8000,
          lastServiceOdometerKm: 0,
        ),
        const MaintenanceItem(
          id: 'coolant',
          name: 'Coolant Change',
          intervalKm: 20000,
          lastServiceOdometerKm: 0,
          intervalDays: 730,
        ),
      ];

  Future<List<MaintenanceItem>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return defaults();

    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => MaintenanceItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> save(List<MaintenanceItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await prefs.setString(_prefsKey, encoded);
  }

  Future<void> markServiced(
    List<MaintenanceItem> items,
    String id,
    double currentOdometerKm,
  ) async {
    final updated = items
        .map((item) => item.id == id
            ? item.copyWith(
                lastServiceOdometerKm: currentOdometerKm,
                lastServiceDate: DateTime.now(),
              )
            : item)
        .toList();
    await save(updated);
  }
}
